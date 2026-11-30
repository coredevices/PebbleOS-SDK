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

SDK_VERSION="${SDK_VERSION:-0.1.17}"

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
# version, a defconfig, the multilibs, or patches/gcc/ change.
TOOLCHAIN_VERSION="${GCC_VERSION}-pebble1"

ARM_TARGET="arm-pebbleos-eabi"
RISCV_TARGET="riscv64-pebbleos-elf"

# Arm multilibs, as GCC MULTILIB_REQUIRED entries, for the cores PebbleOS
# builds for: Cortex-M4 (no FPU, FPv4-SP), Cortex-M7 (FPv5-SP, FPv5-D16),
# Cortex-M33 and STAR-MC1 (no FPU, FPv5-SP), each FPU in softfp and hard.
# Cortex-M7 FPv5-SP maps to armv7e-m+fp and DSP variants to the plain arch.
# shellcheck disable=SC2034 # consumed by scripts/build-toolchain.sh
ARM_MULTILIBS="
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

# ---- ARM GNU Toolchain (arm-none-eabi) -------------------------------------
# https://developer.arm.com/downloads/-/arm-gnu-toolchain-downloads

ARM_GNU_TOOLCHAIN_VERSION="15.2.rel1"

arm_gnu_toolchain_url() {
    local os="$1" arch="$2"
    local v="${ARM_GNU_TOOLCHAIN_VERSION}"
    local base="https://developer.arm.com/-/media/Files/downloads/gnu/${v}/binrel"
    local host
    case "${os}/${arch}" in
        linux/x86_64)   host="x86_64" ;;
        linux/aarch64)  host="aarch64" ;;
        darwin/aarch64) host="darwin-arm64" ;;
        *) return 1 ;;
    esac
    printf '%s/arm-gnu-toolchain-%s-%s-arm-none-eabi.tar.xz\n' "${base}" "${v}" "${host}"
}

# ---- picolibc --------------------------------------------------------------
# Not downloaded: scripts/build-picolibc.sh compiles picolibc from upstream
# source at PICOLIBC_COMMIT (plus patches/picolibc/) during the bundle
# build, and the result is packed into the SDK bundle like any other
# component. Target (arm-none-eabi) code only, so every host platform
# bundles the same archive; its name embeds the ARM toolchain version it
# was built against.

# <upstream release>-pebble<n>; bump the -pebble suffix when the pinned
# commit, patches, or build options change.
PICOLIBC_VERSION="1.8.11-pebble4"
# Upstream commit the build pins (1.8.11 plus upstream fixes; the revision
# PebbleOS builds against).
# shellcheck disable=SC2034 # consumed by scripts/build-picolibc.sh
PICOLIBC_COMMIT="2cb62b35aaf461e730860cb7ecc31c51b9848d78"

picolibc_archive() {
    # (os, arch) args accepted for manifest-loop symmetry; host-independent.
    printf 'picolibc-%s-%s.tar.gz\n' "${PICOLIBC_VERSION}" "${ARM_GNU_TOOLCHAIN_VERSION}"
}

# ---- Pebble QEMU -----------------------------------------------------------
# https://github.com/coredevices/qemu/releases
# Asset naming: qemu-pebble-<os>-<arch>.tar.gz where os ∈ {linux, macos}
# and arch ∈ {x86_64, arm64}. Version is in the tag, not the asset name.

QEMU_VERSION="10.1.5-pebble22"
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
#                     picolibc is compiled rather than downloaded, so its
#                     function returns the bare archive name (the installer
#                     only needs the basename)
# - dest-subdir:      install path under the SDK prefix
# - strip-components: argument passed to `tar --strip-components` (per-archive
#                     layout: ARM toolchain wraps everything in a versioned
#                     directory, QEMU has `./bin/...`, sftool is a bare binary)
# - mode:             empty for a fresh install into dest-subdir; `overlay` to
#                     extract on top of an already-installed component (order
#                     matters: an overlay must follow the entry it extends)
#
# picolibc overlays the ARM toolchain: picolibc.specs installs next to libgcc
# (lib/gcc/arm-none-eabi/<ver>/) and the headers/libs under the
# arm-none-eabi/picolibc/ sysroot subtree, so that
# `arm-none-eabi-gcc -specs=picolibc.specs` works out of the box.

sdk_components() {
    cat <<'EOF'
arm-none-eabi:arm_gnu_toolchain_url:arm-none-eabi:1
picolibc:picolibc_archive:arm-none-eabi:1:overlay
qemu:qemu_url:qemu:1
sftool:sftool_url:sftool:0
EOF
}
