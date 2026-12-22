# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 Core Devices LLC
# shellcheck shell=bash
#
# PebbleOS SDK — single source of truth for component versions and URLs.
#
# Bump versions here and the bundle build, release workflow, and installer
# pick them up automatically. Each tool exposes a `<tool>_url <os> <arch>`
# function returning the download URL for the requested host platform.
#
# Supported (os, arch) tuples: linux/x86_64, linux/aarch64, darwin/aarch64.

# ---- SDK -------------------------------------------------------------------

SDK_VERSION="${SDK_VERSION:-0.1.21}"

# GitHub repo where bundles + installer are published.
SDK_REPO="${SDK_REPO:-coredevices/PebbleOS-SDK}"

# ---- GNU toolchains (crosstool-ng) -----------------------------------------
# https://github.com/crosstool-ng/crosstool-ng/releases
# Not downloaded: scripts/build-toolchain.sh builds each toolchain on its
# host with crosstool-ng, from toolchains/<target>.defconfig plus the
# versions and multilibs below.

CROSSTOOL_NG_VERSION="1.29.0"
# shellcheck disable=SC2034 # consumed by scripts/build-toolchain.sh
CROSSTOOL_NG_SHA512="04cd24c8ec60d250f4d73bf41e04131a142169cd89a26d49c9725419e248834d455fb9fb5c38c132f314dd5e34687eefb63f7a104f22764bd44ec2b06982acee"

crosstool_ng_url() {
    # (os, arch) args accepted for check-urls.sh symmetry; host-independent.
    printf 'https://github.com/crosstool-ng/crosstool-ng/releases/download/crosstool-ng-%s/crosstool-ng-%s.tar.xz\n' \
        "${CROSSTOOL_NG_VERSION}" "${CROSSTOOL_NG_VERSION}"
}

GCC_VERSION="15.3.0"
# shellcheck disable=SC2034 # consumed by scripts/build-toolchain.sh
BINUTILS_VERSION="2.45"
# shellcheck disable=SC2034 # consumed by scripts/build-toolchain.sh
GDB_VERSION="17.2"

# <gcc version>-pebble<n>; bump the -pebble suffix when the crosstool-ng
# version, a defconfig, the multilibs, patches/gcc/ or GDB's Python change.
TOOLCHAIN_VERSION="${GCC_VERSION}-pebble3"

# GDB's Python: a relocatable CPython build shipped inside each toolchain.
# https://github.com/astral-sh/python-build-standalone/releases
GDB_PYTHON_VERSION="3.13.18"
GDB_PYTHON_RELEASE="20261124"

gdb_python_url() {
    local os="$1" arch="$2" triple
    case "${os}/${arch}" in
        linux/x86_64)   triple="x86_64-unknown-linux-gnu" ;;
        linux/aarch64)  triple="aarch64-unknown-linux-gnu" ;;
        darwin/aarch64) triple="aarch64-apple-darwin" ;;
        *) return 1 ;;
    esac
    printf 'https://github.com/astral-sh/python-build-standalone/releases/download/%s/cpython-%s%%2B%s-%s-install_only_stripped.tar.gz\n' \
        "${GDB_PYTHON_RELEASE}" "${GDB_PYTHON_VERSION}" "${GDB_PYTHON_RELEASE}" "${triple}"
}

gdb_python_sha256() {
    case "$1/$2" in
        linux/x86_64)   echo b56ceb4fc1d8f0c49b7bd4dc91cd176bad7b86a88b9fc509bae6b10b3ee36692 ;;
        linux/aarch64)  echo 300d388cef58ff23f101e1a41512dc51db9adae136b138c61af9ae1b1d9703a7 ;;
        darwin/aarch64) echo 296f0903cccda15a5c9d3d8393cd2204718aeffd9b095a00f812d75c7b1c0967 ;;
        *) return 1 ;;
    esac
}

ARM_TARGET="arm-pebbleos-eabi"
RISCV_TARGET="riscv64-pebbleos-elf"

# Arm multilibs, as GCC MULTILIB_REQUIRED entries, for the cores PebbleOS
# builds for: Cortex-M4 (no FPU, FPv4-SP), Cortex-M7 (FPv5-SP, FPv5-D16),
# Cortex-M33 and STAR-MC1 (no FPU, FPv5-SP), each FPU in softfp and hard.
# Cortex-M7 FPv5-SP maps to armv7e-m+fp and DSP variants to the plain arch.
# armv7-m is the Cortex-M3 that PebbleOS apps are compiled for, whatever
# the core of the watch: without it they link the Arm-mode default.
# shellcheck disable=SC2034 # consumed by scripts/build-toolchain.sh
ARM_MULTILIBS="
mthumb/march=armv7-m/mfloat-abi=soft
mthumb/march=armv7e-m/mfloat-abi=soft
mthumb/march=armv7e-m+fp/mfloat-abi=softfp
mthumb/march=armv7e-m+fp/mfloat-abi=hard
mthumb/march=armv7e-m+fp.dp/mfloat-abi=softfp
mthumb/march=armv7e-m+fp.dp/mfloat-abi=hard
mthumb/march=armv8-m.main/mfloat-abi=soft
mthumb/march=armv8-m.main+fp/mfloat-abi=softfp
mthumb/march=armv8-m.main+fp/mfloat-abi=hard
"

# RISC-V multilibs, as <arch>-<abi>-- entries for GCC's
# --with-multilib-generator. One toolchain targets both RV32 and RV64: the
# default multilib is rv64imac/lp64, so plain invocations work.
#   rv32emc: Nordic nRF54L FLPR/PPR
#   rv32imc: Espressif ESP32-C2/C3
#   rv32imac: Espressif ESP32-C5/C6/C61/H2/H21 and LP cores
#   rv32imafc: Espressif ESP32-P4 before v3
#   rv32imafc_zba_zbb_zbs: Espressif ESP32-P4 v3, ESP32-H4
#   rv32i: anything else RV32I
# shellcheck disable=SC2034 # consumed by scripts/build-toolchain.sh
RISCV_MULTILIBS="
rv32emc_zicsr_zifencei-ilp32e--
rv32imc_zicsr_zifencei-ilp32--
rv32imac_zicsr_zifencei-ilp32--
rv32imafc_zicsr_zifencei-ilp32f--
rv32imafc_zicsr_zifencei_zba_zbb_zbs-ilp32f--
rv32i_zicsr_zifencei-ilp32--
"

arm_toolchain_archive() {
    printf '%s-%s-%s-%s.tar.xz\n' "${ARM_TARGET}" "${TOOLCHAIN_VERSION}" "$1" "$2"
}

riscv_toolchain_archive() {
    printf '%s-%s-%s-%s.tar.xz\n' "${RISCV_TARGET}" "${TOOLCHAIN_VERSION}" "$1" "$2"
}

# Toolchains build-toolchain.sh builds.
# Each entry: <target>:<archive-fn>:<multilib-var>
toolchain_targets() {
    cat <<EOF
${ARM_TARGET}:arm_toolchain_archive:ARM_MULTILIBS
${RISCV_TARGET}:riscv_toolchain_archive:RISCV_MULTILIBS
EOF
}

# ---- picolibc --------------------------------------------------------------
# Not downloaded: scripts/build-picolibc.sh compiles picolibc from upstream
# source at PICOLIBC_COMMIT (plus patches/picolibc/) once per toolchain, for
# all of its multilibs, and each result is packed into the SDK bundle like
# any other component. Target code only, so every host platform bundles
# the same archives; their names embed the toolchain they were built for.

# <upstream release>-pebble<n>; bump the -pebble suffix when the pinned
# commit, patches, or build options change.
PICOLIBC_VERSION="1.8.11-pebble5"
# Upstream commit the build pins (1.8.11 plus upstream fixes; the revision
# PebbleOS builds against).
# shellcheck disable=SC2034 # consumed by scripts/build-picolibc.sh
PICOLIBC_COMMIT="2cb62b35aaf461e730860cb7ecc31c51b9848d78"

picolibc_arm_archive() {
    # (os, arch) args accepted for manifest-loop symmetry; host-independent.
    printf 'picolibc-%s-%s-%s.tar.gz\n' "${PICOLIBC_VERSION}" "${ARM_TARGET}" "${TOOLCHAIN_VERSION}"
}

picolibc_riscv_archive() {
    printf 'picolibc-%s-%s-%s.tar.gz\n' "${PICOLIBC_VERSION}" "${RISCV_TARGET}" "${TOOLCHAIN_VERSION}"
}

# Toolchains picolibc is built for.
# Each entry: <target>:<toolchain-archive-fn>:<archive-fn>
picolibc_targets() {
    cat <<EOF
${ARM_TARGET}:arm_toolchain_archive:picolibc_arm_archive
${RISCV_TARGET}:riscv_toolchain_archive:picolibc_riscv_archive
EOF
}

# ---- Pebble QEMU -----------------------------------------------------------
# https://github.com/coredevices/qemu/releases
# Asset naming: qemu-pebble-<os>-<arch>.tar.gz where os ∈ {linux, macos}
# and arch ∈ {x86_64, arm64}. Version is in the tag, not the asset name.

QEMU_VERSION="10.1.5-pebble24"
QEMU_TAG="v${QEMU_VERSION}"

qemu_url() {
    local os="$1" arch="$2"
    local base="https://github.com/coredevices/qemu/releases/download/${QEMU_TAG}"
    local os_label arch_label
    case "${os}" in
        linux)   os_label="linux" ;;
        darwin)  os_label="macos" ;;
        *) return 1 ;;
    esac
    case "${arch}" in
        x86_64)  arch_label="x86_64" ;;
        aarch64) arch_label="arm64" ;;
        *) return 1 ;;
    esac
    printf '%s/qemu-pebble-%s-%s.tar.gz\n' "${base}" "${os_label}" "${arch_label}"
}

# ---- sftool ----------------------------------------------------------------
# https://github.com/OpenSiFli/sftool/releases
# Tag is the bare version (no leading "v"). Assets are .tar.xz, named
# sftool-<version>-<rust-triple>.tar.xz. Archive contains a single bare
# `sftool` binary at the root (no top-level directory).

SFTOOL_VERSION="0.2.5"
SFTOOL_TAG="${SFTOOL_VERSION}"

sftool_url() {
    local os="$1" arch="$2"
    local base="https://github.com/OpenSiFli/sftool/releases/download/${SFTOOL_TAG}"
    local triple
    case "${os}/${arch}" in
        linux/x86_64)   triple="x86_64-unknown-linux-gnu" ;;
        linux/aarch64)  triple="aarch64-unknown-linux-gnu" ;;
        darwin/aarch64) triple="aarch64-apple-darwin" ;;
        *) return 1 ;;
    esac
    printf '%s/sftool-%s-%s.tar.xz\n' "${base}" "${SFTOOL_VERSION}" "${triple}"
}

# ---- Component manifest ----------------------------------------------------
#
# Each entry: <name>:<url-fn>:<dest-subdir>:<strip-components>[:<mode>]
# - name:             component identifier
# - url-fn:           shell function returning the download URL given (os, arch);
#                     compiled components (toolchains, picolibc) return the
#                     bare archive name instead (the installer only needs
#                     the basename)
# - dest-subdir:      install path under the SDK prefix
# - strip-components: argument passed to `tar --strip-components` (per-archive
#                     layout: toolchains wrap everything in a versioned
#                     directory, QEMU has `./bin/...`, sftool is a bare binary)
# - mode:             empty for a fresh install into dest-subdir; `overlay` to
#                     extract on top of an already-installed component (order
#                     matters: an overlay must follow the entry it extends)
#
# picolibc overlays each toolchain: picolibc.specs installs next to libgcc
# (lib/gcc/<target>/<ver>/) and the headers/libs in the toolchain sysroot,
# so that `<target>-gcc -specs=picolibc.specs` works out of the box.

sdk_components() {
    cat <<'EOF'
arm-pebbleos-eabi:arm_toolchain_archive:arm-pebbleos-eabi:1
picolibc-arm:picolibc_arm_archive:arm-pebbleos-eabi:1:overlay
riscv64-pebbleos-elf:riscv_toolchain_archive:riscv64-pebbleos-elf:1
picolibc-riscv:picolibc_riscv_archive:riscv64-pebbleos-elf:1:overlay
qemu:qemu_url:qemu:1
sftool:sftool_url:sftool:0
EOF
}
