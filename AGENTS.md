# AGENTS.md

helios-packages builds the board-specific software Helios devices need as Debian packages and
publishes them to the Helios APT repository (helios-cloud's `AptRepository` stack), next to the
`helios` package that kench/helios publishes. `README.md` lists the packages. Current status is in the Notion page "Helios -
Project Status and Handoff"; the boards are in "Hardware Deployment Information".

## Status (2026-11-21)

- `helios-srtla-send` (irlserver srtla_send 4.1.0, MIT) is packaged and published (`4.1.0-1`).
- `helios-ffmpeg-rk3588` (FFmpeg 9.0.2 + ffmpeg-rockchip, MPP and RGA static, x264, SRT,
  RTMPS): verified on the Orange Pi and released (`9.0.2-1`, component `rk3588`).
- Adaptive bitrate (Notion: "Helios - Adaptive Bitrate Spike"): `helios-gst-rockchip-rk3588`
  (BELABOX gstreamer-rockchip, MPP and RGA static, plugin in `/usr/lib/helios-gst/gstreamer-1.0`),
  `helios-belacoder` and `helios-ceracoder` (with an SRT passphrase patch; ceracoder also sets the
  encoder's `bps` or `bitrate` property). Their builds smoke-test an SRT stream with a
  passphrase and a SIGHUP. **`helios-belacoder/build.sh` and `helios-ceracoder/build.sh` are the
  same file: change both** (`cmp` them).
- Publishing works end to end in local tests: `.github/workflows/release.yml` on tags
  `<package>/<version>`, `.github/scripts/build-apt-repo.sh` for the `trixie` suite, signed with
  this repository's own key (`APT_SIGNING_KEY`, fingerprint
  `328F19E1F0AAA7B143E1017F7135FAE9F8FE4181`). It needs helios-cloud's
  `helios-packages-publisher` role deployed; the repository variables are set.

Next:

1. `helios-ffmpeg-rpi5` isn't needed (2026-11-26): the Pi 5 uses Raspberry Pi OS's FFmpeg. If
   it's ever needed, bring over the build from the archived kench/raspberry-pi-5-tools (FFmpeg
   9.0.2 with the Raspberry Pi patches, x264, SRT, plus GnuTLS for RTMPS like the RK3588 build)
   the same way as `helios-ffmpeg-rk3588`: native arm64 in `debian:trixie`, `/usr/lib/helios-ffmpeg`.
2. BELABOX srtla isn't packaged (owner, 2026-11-21): the boards send with irlserver's
   `srtla_send` (`helios-srtla-send`).

## FFmpeg build flags

Use the per-board flags in the README's "FFmpeg build flags" section (`--cpu=cortex-a76` for the
Pi 5, `--cpu=cortex-a76.cortex-a55` for the RK3588, default `-O3`, Debian's hardening flags).
Never target a newer CPU than the board's, and don't add `+crypto`, `i8mm` or SVE to the C
flags: FFmpeg's assembly picks those at run time. Verify on the board before the first release
(`/proc/cpuinfo`, `checkasm`, a benchmark with and without LTO).

## Adding a package

A folder named after the package with `package.env` (`NAME`, `VERSION`, the pinned upstream tag
and commit, `SUITE`, `COMPONENT`, target; `BUILD_RUNNER`, `BUILD_CONTAINER` (pinned by digest)
and `BUILD_DEPS` for container builds; `BUILD_TOOLS=zigbuild` for host Rust builds) and an
executable `build.sh [OUT_DIR]` that verifies every upstream commit, builds, checks the result
and writes `<package>_<version>_<arch>.deb`, plus `<package>_<version>_source.tar.xz` for GPL
packages (published next to it). Build with `.github/scripts/build-package.sh <package>`. The
release tag is `<package>/<version>`, so a version can't contain `~` (not allowed in git refs): for
an upstream without releases use `0.0+git<date>.<hash>-1`. Never publish a version twice with
different contents.

Then regenerate the SBOM with `.github/scripts/sbom.sh` (below).

## Targets

| Board | OS | glibc | Notes |
| --- | --- | --- | --- |
| Raspberry Pi 5 (relay) | Raspberry Pi OS Trixie, arm64 | 2.41 | Cortex-A76; no hardware H.264 encoder (x264) |
| Orange Pi 5 Plus (transcoder) | Armbian 26.8.2 Trixie, vendor kernel 6.1.115, arm64 | 2.41 | RK3588; MPP hardware encode/decode needs the vendor kernel |

## Rules

- Conventional Commits for commits and PR titles; squash merges; branch first.
- This repository is public: never add keys, tokens, licensed fonts or vendor files.
- FFmpeg with libx264 is GPL and srtla is AGPL-3.0: every release publishes its source (upstream
  refs, patches, build scripts).
- SBOM: `sbom.cdx.json` (CycloneDX) lists every package, the upstream sources it builds from (by
  commit), its patches and its build container, generated from the `package.env` files and
  `patches/`. A PR that changes them regenerates it with `.github/scripts/sbom.sh` (needs `jq`);
  the SBOM workflow fails otherwise.
- Packages never restart services on upgrade; Helios's video module decides when streams start.
