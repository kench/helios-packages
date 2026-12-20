#!/bin/sh
# Writes sbom.cdx.json: the CycloneDX SBOM of the Debian packages built here. For each package
# folder it reads package.env: the package (NAME, VERSION, ARCH), every upstream source it builds
# from (each X_REPO with X_COMMIT, and X_TAG or X_BRANCH when set), its patches/ (as the
# package's pedigree), and the build container (BUILD_CONTAINER, by digest; scope "excluded",
# with the Debian build packages, which aren't pinned, as a property). Dependencies an upstream
# source pins itself (srtla_send's Cargo.lock, for one) are in that source at its commit.
# Run it from the repository's root after changing a package.env or patches/, and commit the
# result; the SBOM workflow checks it is current. Needs jq. The output is reproducible.
set -eu

for env in */package.env; do
    dir=${env%/package.env}
    (
        NAME=
        VERSION=
        ARCH=
        BUILD_CONTAINER=
        BUILD_DEPS=
        BUILD_TOOLS=
        # shellcheck source=/dev/null
        . "./$env"
        prefixes=$(sed -n 's/^\([A-Z0-9_]*\)_REPO=.*/\1/p' "$env")
        sources=$(for p in $prefixes; do
            repo=
            commit=
            tag=
            branch=
            eval "repo=\${${p}_REPO} commit=\${${p}_COMMIT:-} tag=\${${p}_TAG:-} branch=\${${p}_BRANCH:-}"
            jq -n --arg prefix "$p" --arg repo "$repo" --arg commit "$commit" --arg tag "$tag" \
                --arg branch "$branch" '{$prefix, $repo, $commit, $tag, $branch}'
        done | jq -s .)
        patches=$(find "$dir/patches" -name '*.patch' 2>/dev/null | LC_ALL=C sort | jq -R . | jq -s .)
        jq -n --arg dir "$dir" --arg name "$NAME" --arg version "$VERSION" --arg arch "$ARCH" \
            --arg container "$BUILD_CONTAINER" --arg deps "$BUILD_DEPS" --arg tools "$BUILD_TOOLS" \
            --argjson sources "$sources" --argjson patches "$patches" \
            '{$dir, $name, $version, $arch, $container, $deps, $tools, $sources, $patches}'
    )
done | jq -s '
    def github($s): $s.repo | capture("^https://github.com/(?<owner>[^/]+)/(?<repo>[^/]+?)(\\.git)?$");
    def source($s): github($s) as $g | {
        type: "library",
        "bom-ref": "pkg:github/\($g.owner)/\($g.repo)@\($s.commit)",
        name: $g.repo,
        version: (if $s.tag != "" then $s.tag else $s.commit end),
        purl: "pkg:github/\($g.owner)/\($g.repo)@\($s.commit)",
        externalReferences: [{type: "vcs", url: ($s.repo | sub("\\.git$"; ""))}],
        properties: ([{name: "helios:commit", value: $s.commit}]
            + if $s.branch != "" then [{name: "helios:branch", value: $s.branch}] else [] end)
    };
    def container($p): ($p.container | capture("^(?<image>[^:@]+):(?<tag>[^@]+)@(?<digest>.+)$")) as $c | {
        type: "container",
        "bom-ref": "pkg:docker/library/\($c.image)@\($c.digest | sub(":"; "%3A"))?tag=\($c.tag)",
        name: $c.image,
        version: $c.digest,
        purl: "pkg:docker/library/\($c.image)@\($c.digest | sub(":"; "%3A"))?tag=\($c.tag)",
        scope: "excluded",
        properties: [{name: "helios:tag", value: $c.tag}]
    };
    def package($p): {
        type: "application",
        "bom-ref": "pkg:deb/helios/\($p.name)@\($p.version)?arch=\($p.arch)",
        name: $p.name,
        version: $p.version,
        purl: "pkg:deb/helios/\($p.name)@\($p.version)?arch=\($p.arch)",
        properties: ([{name: "helios:folder", value: $p.dir}]
            + (if $p.deps != "" then [{name: "helios:build-packages",
                value: ($p.deps | [splits("\\s+")] | map(select(. != "")) | join(" "))}] else [] end)
            + (if $p.tools != "" then [{name: "helios:build-tools", value: $p.tools}] else [] end))
    } + (if ($p.patches | length) > 0 then
            {pedigree: {patches: [$p.patches[] | {type: "unofficial", diff: {url: .}}]}}
        else {} end);
    . as $packages
    | ([$packages[] | package(.)]
       + ([$packages[] | .sources[] | source(.)] | unique_by(."bom-ref"))
       + ([$packages[] | select(.container != "") | container(.)] | unique_by(."bom-ref"))) as $components
    | {
        bomFormat: "CycloneDX",
        specVersion: "1.6",
        version: 1,
        metadata: {
            component: {
                type: "application",
                "bom-ref": "helios-packages",
                name: "helios-packages",
                description: "Board-specific Debian packages for Helios (APT suite trixie)",
                externalReferences: [{type: "vcs", url: "https://github.com/kench/helios-packages"}]
            }
        },
        components: ($components | sort_by(.type, ."bom-ref")),
        dependencies: ([{ref: "helios-packages",
                         dependsOn: ([$packages[] | package(.)["bom-ref"]] | sort)}]
            + [$packages[] | {ref: package(.)["bom-ref"],
                dependsOn: ([.sources[] | source(.)["bom-ref"]]
                    + if .container != "" then [container(.)["bom-ref"]] else [] end | unique)}]
            | sort_by(.ref))
    }' >sbom.cdx.json
