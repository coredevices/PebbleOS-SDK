<!--
SPDX-License-Identifier: Apache-2.0
SPDX-FileCopyrightText: 2026 Core Devices LLC
-->

# PebbleOS SDK

Self-contained firmware SDK for PebbleOS. Bundles the toolchains you need to
build, run, and flash PebbleOS targets:

| Component        | Purpose                                       | Source                                                        |
| ---------------- | --------------------------------------------- | ------------------------------------------------------------- |
| Arm toolchain    | `arm-pebbleos-eabi-*` GCC, binutils, GDB      | built with https://github.com/crosstool-ng/crosstool-ng       |
| RISC-V toolchain | `riscv64-pebbleos-elf-*` GCC, binutils, GDB   | built with https://github.com/crosstool-ng/crosstool-ng       |
| picolibc         | Embedded libc, overlaid on each toolchain     | built from https://github.com/picolibc/picolibc               |
| Pebble QEMU      | Emulator for PebbleOS targets                 | https://github.com/coredevices/qemu/releases                  |
| sftool           | SiFli flashing utility                        | https://github.com/OpenSiFli/sftool/releases                  |

Supported hosts: Linux (x86_64, aarch64) and macOS (aarch64).

## Install

One-liner (downloads the bundle for your platform from the latest release):

```sh
curl -LsSf https://github.com/coredevices/PebbleOS-SDK/releases/latest/download/pebbleos-sdk-installer.sh | sh
```

Non-interactive install:

```sh
curl -LsSf https://github.com/coredevices/PebbleOS-SDK/releases/latest/download/pebbleos-sdk-installer.sh \
  | sh -s -- --defaults
```

Pin a specific version or change the install path:

```sh
curl -LsSf https://github.com/coredevices/PebbleOS-SDK/releases/latest/download/pebbleos-sdk-installer.sh \
  | sh -s -- --version 0.1.0 --prefix /opt/pebbleos-sdk --defaults
```

By default the SDK installs at `~/pebbleos-sdk-<version>`.

### Runtime dependencies (Linux)

The bundles are self-contained except for Pebble QEMU on Linux, which
uses the system's shared libraries. Install them via your package
manager, e.g. on Debian/Ubuntu:

```sh
sudo apt install libsdl2-2.0-0 libpixman-1-0 libglib2.0-0 libpng16-16 \
                 zlib1g libasound2 libpulse0
```

On macOS these libraries ship inside the SDK.

After install, activate the SDK in your shell:

```sh
. ~/pebbleos-sdk-<version>/env.sh
arm-pebbleos-eabi-gcc --version
```

### Offline / pre-downloaded bundle

Each release also publishes a self-contained tarball per platform:

```sh
tar -xzf pebbleos-sdk-<version>-<os>-<arch>.tar.gz
cd pebbleos-sdk-<version>-<os>-<arch>
./install.sh --defaults                      # default prefix
./install.sh --prefix /opt/pebbleos-sdk      # custom prefix
./install.sh --force                         # overwrite existing
```

## Layout after install

```
~/pebbleos-sdk-<version>/
├── arm-pebbleos-eabi/     # Arm toolchain + picolibc overlay
├── riscv64-pebbleos-elf/  # RISC-V toolchain + picolibc overlay
├── qemu/                  # Pebble QEMU (qemu-pebble, qemu-pebble-riscv32)
├── sftool/                # sftool binary
├── env.sh                 # source this to put tools on PATH
└── .sdk-info              # versions + install metadata
```

picolibc is not a separate directory: it overlays each toolchain (specs
file next to libgcc, headers/libs in the sysroot), so
`<target>-gcc -specs=picolibc.specs` works out of the box. The PebbleOS
build probes for it with `<target>-gcc -print-file-name=picolibc.specs`.

## Updating tool versions

`versions.sh` is the single source of truth. Edit the version variables
and, if a release uses different asset naming, adjust the `*_url` function.

### Toolchains

The GNU toolchains are not downloaded either: `scripts/build-toolchain.sh`
builds each one on its host with crosstool-ng (`CROSSTOOL_NG_VERSION`)
from `toolchains/<target>.defconfig`, with the GCC, binutils and GDB
versions and the multilibs from `versions.sh`, and GCC patches from
`patches/gcc/<version>/`. They carry no C library: picolibc is overlaid
on them. GDB is built with Python, linked against a relocatable CPython
(`GDB_PYTHON_VERSION`) shipped in each toolchain's `python/` directory,
so it does not depend on the host's Python.

- `arm-pebbleos-eabi`: `ARM_MULTILIBS`, the Cortex-M cores PebbleOS
  builds for (GCC's `rmprofile` matching, trimmed to those multilibs),
  and the Cortex-M3 its apps are compiled for.
- `riscv64-pebbleos-elf`: one toolchain for RV32 and RV64, defaulting to
  rv64imac/lp64, with the RV32 multilibs in `RISCV_MULTILIBS`. Its
  libraries, libgcc and picolibc, are built with `-mcmodel=medany`: they
  reach their data relative to the pc, so code linked with them runs
  wherever it is loaded, as a PebbleOS app is.

To update: change the versions, a defconfig or a multilib list, and bump
the `-pebble<n>` suffix of `TOOLCHAIN_VERSION`. A toolchain takes long to
build; CI caches each one per host, keyed by its whole configuration, and
only rebuilds it when that changes. On macOS, building needs a
case-sensitive volume for `--work-dir` and the GNU tools from Homebrew
listed in the script's `--help`.
Tag a new release (`vX.Y.Z`) and the GitHub Actions workflow rebuilds and
publishes bundles for every supported platform plus a fresh `installer.sh`.

### picolibc

Unlike the other components, picolibc is not downloaded — it is compiled
during the bundle build by `scripts/build-picolibc.sh` from upstream
source at `PICOLIBC_COMMIT` (the revision PebbleOS builds against),
patched with `patches/picolibc/`, once per toolchain and for all of its
multilibs, with the PebbleOS firmware ABI (C99 + long-long formatted I/O,
no TLS, 64-bit `time_t`), optimized for size except for `memcpy`,
`memmove` and `memset`, and packed into the SDK bundle like any other
component. Being target-only code, the same archives are embedded in every
platform bundle.

To update: bump `PICOLIBC_COMMIT` and/or the patches, and bump the
`-pebble<n>` suffix of `PICOLIBC_VERSION` in `versions.sh`. That's it —
CI and the release workflow compile each overlay in a dedicated job
(cached across runs) and the bundle matrix reuses them.

## Building locally

```sh
./scripts/build-bundle.sh                          # host platform
./scripts/build-bundle.sh --os linux --arch aarch64
./scripts/build-bundle.sh --os darwin --arch aarch64 --out /tmp/dist
```

Output lands in `dist/pebbleos-sdk-<version>-<os>-<arch>.tar.gz` along with a
`.sha256`.

The bundle build downloads the downloadable components, builds the
toolchains for the host (crosstool-ng; this takes long), then the picolibc
overlays against them (needs `meson` and `ninja`), and finally packs
everything. A bundle for another host needs that host's toolchains
supplied with `--prebuilt FILE`, which also takes pre-built picolibc
overlays. Pass `--cache-dir` so later builds reuse what was built. Each
piece can also be (re)built on its own:

```sh
./scripts/build-toolchain.sh --target arm-pebbleos-eabi --cache-dir ~/.cache/pebbleos-sdk-build
./scripts/build-picolibc.sh --target arm-pebbleos-eabi --cache-dir ~/.cache/pebbleos-sdk-build
```

## CI

`.github/workflows/build.yml` builds the toolchains (natively on each
host: Linux in an AlmaLinux 8 container so the binaries need only glibc
2.28, macOS on a case-sensitive volume), the picolibc overlays and the
bundles; two workflows use it:

- **`.github/workflows/ci.yml`** — runs on every PR and push to `main`:
  - shellcheck + bash/sh syntax across all scripts
  - HEAD-checks every download URL declared in `versions.sh` (catches
    drift when upstream renames or rotates assets)
  - the build above (artifacts kept 7 days for inspection)
  - real install smoke test on linux/x86_64, linux/aarch64 and
    darwin/aarch64: installs the bundle, sources `env.sh`, and exercises
    every shipped tool (picolibc itself is smoke-tested where it is built,
    in `build-picolibc.sh`)
- **`.github/workflows/release.yml`** — runs on `v*` tags: the build
  above, then uploads the bundles plus `pebbleos-sdk-installer.sh` to the
  GitHub Release.

You can run the same checks locally:

```sh
./scripts/check-urls.sh                                           # URL reachability
./scripts/build-bundle.sh --cache-dir ~/.cache/pebbleos-sdk-build # cached build
shellcheck scripts/*.sh scripts/lib/*.sh versions.sh
```

## Repository layout

```
versions.sh               # tool versions + URL functions (single source of truth)
installer.sh              # public curl|sh entry point (POSIX sh)
toolchains/               # crosstool-ng configuration per toolchain
patches/
├── gcc/                  # GCC patches the toolchain builds apply
└── picolibc/             # patches applied on top of the pinned picolibc commit
scripts/
├── build-bundle.sh       # builds a per-platform bundle (--cache-dir aware)
├── build-toolchain.sh    # builds a toolchain with crosstool-ng
├── build-picolibc.sh     # builds a picolibc toolchain overlay from source
├── install.sh            # bundled installer (gets copied into each bundle)
├── check-urls.sh         # HEAD-checks every configured download URL
└── lib/
    ├── platform.sh       # uname-based OS/arch detection
    └── common.sh         # logging, download, extract helpers
.github/workflows/
├── build.yml             # toolchains, picolibc and bundles (reusable)
├── ci.yml                # PR + main: lint, URL check, build, smoke
└── release.yml           # tag push: build, upload release assets
```

## License

Copyright 2026 Core Devices LLC.

This project's source is licensed under the [Apache License, Version 2.0](LICENSE)
(`SPDX-License-Identifier: Apache-2.0`). The third-party tools the SDK
builds or downloads and bundles (GCC, binutils, GDB, CPython, picolibc,
Pebble QEMU, sftool) remain under their respective upstream licenses; their
license texts ship inside each component's archive.
