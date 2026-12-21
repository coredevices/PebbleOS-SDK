#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 Core Devices LLC
#
# Build a GNU toolchain bundled with the SDK (binutils, GCC with libgcc,
# GDB with Python; no C library, picolibc is built on top by
# build-picolibc.sh) with crosstool-ng, for the host it runs on.
#
# GDB links against a relocatable CPython installed in the toolchain's
# python/ directory, found through a relative rpath, so it does not depend
# on the host's Python.
#
# The crosstool-ng configuration is toolchains/<target>.defconfig plus the
# versions and multilibs in versions.sh. Local GCC patches come from
# patches/gcc/<version>/. With --cache-dir, crosstool-ng's source downloads
# and the finished toolchain are cached, the latter keyed by its full
# configuration, so a rebuild only happens when that changes.
#
# Output: dist/<target>-<toolchain-version>-<os>-<arch>.tar.xz, with a
# single top-level directory (extract with --strip-components=1).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=lib/platform.sh
. "${SCRIPT_DIR}/lib/platform.sh"
# shellcheck source=../versions.sh
. "${ROOT_DIR}/versions.sh"

usage() {
    cat <<EOF
Usage: $(basename "$0") --target <target> [--out <dir>] [--cache-dir <dir>] [--work-dir <dir>]

Builds the toolchain for <target> on this host with crosstool-ng.

Options:
  --target TARGET   One of: $(toolchain_targets | cut -d: -f1 | tr '\n' ' ')
  --out DIR         Output directory (default: ${ROOT_DIR}/dist)
  --cache-dir DIR   Cache source downloads and the built toolchain in DIR
  --work-dir DIR    Build directory, on a case-sensitive file system
                    (default: a temporary directory)
  -h, --help        Show this help

Requires the crosstool-ng host tools (on macOS, GNU make, sed, awk, grep,
coreutils, tar, findutils, patch, libtool, binutils and help2man from
Homebrew, which are put on PATH automatically).
EOF
}

TARGET=""; OUT_DIR="${ROOT_DIR}/dist"; CACHE_DIR=""; WORK_DIR=""
while [ $# -gt 0 ]; do
    case "$1" in
        --target)    TARGET="$2"; shift 2 ;;
        --out)       OUT_DIR="$2"; shift 2 ;;
        --cache-dir) CACHE_DIR="$2"; shift 2 ;;
        --work-dir)  WORK_DIR="$2"; shift 2 ;;
        -h|--help)   usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

archive_fn=""; multilib_var=""
while IFS=: read -r t arc_fn ml_var; do
    [ "${t}" = "${TARGET}" ] || continue
    archive_fn="${arc_fn}"; multilib_var="${ml_var}"
done < <(toolchain_targets)
[ -n "${archive_fn}" ] || die "unknown target: ${TARGET:-<none>} (see --help)"

OS="$(detect_os)"; ARCH="$(detect_arch)"
ARCHIVE_NAME="$("${archive_fn}" "${OS}" "${ARCH}")"
PKG_NAME="${ARCHIVE_NAME%.tar.xz}"
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
if [ -n "${CACHE_DIR}" ]; then
    mkdir -p "${CACHE_DIR}"
    CACHE_DIR="$(cd "${CACHE_DIR}" && pwd)"
fi

# Keep the toolchain runnable on older macOS releases than the build host.
[ "${OS}" = darwin ] && export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
if [ "${OS}" = darwin ] && command -v brew >/dev/null 2>&1; then
    brew_prefix="$(brew --prefix)"
    for pkg in make gawk gnu-sed grep coreutils gnu-tar findutils gpatch libtool; do
        [ -d "${brew_prefix}/opt/${pkg}/libexec/gnubin" ] \
            && PATH="${brew_prefix}/opt/${pkg}/libexec/gnubin:${PATH}"
    done
    export PATH
fi
require_cmd tar xz make

# ---- configuration -----------------------------------------------------------

config_fragment() {
    cat "${ROOT_DIR}/toolchains/${TARGET}.defconfig"
    printf 'CT_GCC_V_%s=y\n' "${GCC_VERSION%%.*}"
    printf 'CT_BINUTILS_V_%s=y\n' "$(printf '%s' "${BINUTILS_VERSION}" | cut -d. -f1-2 | tr . _)"
    printf 'CT_GDB_V_%s=y\n' "${GDB_VERSION%%.*}"
    case "${TARGET}" in
        riscv*)
            printf 'CT_CC_GCC_MULTILIB_GENERATOR="%s"\n' \
                "$(printf '%s' "${!multilib_var}" | awk 'NF' | paste -sd ';' -)" ;;
    esac
    cat <<'EOF'
CT_STRIP_HOST_TOOLCHAIN_EXECUTABLES=y
# CT_LOG_PROGRESS_BAR is not set
EOF
}

# t-multilib-required for the Arm multilib patch in patches/gcc/.
arm_multilib_patch() {
    local lines
    lines="$(printf '%s' "${!multilib_var}" | awk 'NF { print "MULTILIB_REQUIRED_ONLY += " $0 }')"
    printf -- '--- /dev/null\n+++ b/gcc/config/arm/t-multilib-required\n'
    printf '@@ -0,0 +1,%d @@\n' "$(printf '%s\n' "${lines}" | wc -l | tr -d ' ')"
    printf '%s\n' "${lines}" | sed 's/^/+/'
}

key_inputs() {
    printf 'crosstool-ng %s\n' "${CROSSTOOL_NG_VERSION}"
    gdb_python_url "${OS}" "${ARCH}"
    config_fragment
    [ "${TARGET#arm-}" != "${TARGET}" ] && arm_multilib_patch
    cat "${ROOT_DIR}"/patches/gcc/"${GCC_VERSION}"/*.patch 2>/dev/null || true
    cat "${SCRIPT_DIR}/build-toolchain.sh"
}
cache_key="${PKG_NAME}-$(key_inputs | sha256_stdin | cut -c1-16).tar.xz"
if [ -n "${CACHE_DIR}" ] && [ -f "${CACHE_DIR}/${cache_key}" ]; then
    log_info "Using cached toolchain: ${CACHE_DIR}/${cache_key}"
    cp "${CACHE_DIR}/${cache_key}" "${OUT_DIR}/${ARCHIVE_NAME}"
    write_sha256 "${OUT_DIR}" "${ARCHIVE_NAME}"
    log_ok "Toolchain ready: ${OUT_DIR}/${ARCHIVE_NAME}"
    exit 0
fi

if [ -z "${WORK_DIR}" ]; then
    WORK_DIR="$(mktemp -d)"
    trap 'rm -rf "${WORK_DIR}"' EXIT
fi
mkdir -p "${WORK_DIR}"
WORK_DIR="$(cd "${WORK_DIR}" && pwd -P)"
touch "${WORK_DIR}/.case" "${WORK_DIR}/.CASE"
if [ "$(find "${WORK_DIR}" -maxdepth 1 -iname .case | wc -l)" -ne 2 ]; then
    die "${WORK_DIR} is not case-sensitive; pass --work-dir on a case-sensitive volume"
fi
rm -f "${WORK_DIR}/.case" "${WORK_DIR}/.CASE"

# crosstool-ng wants GNU objcopy, objdump and readelf; only those, since
# GNU ar writes archives the macOS linker rejects.
if [ "${OS}" = darwin ] && command -v brew >/dev/null 2>&1 \
    && [ -d "$(brew --prefix)/opt/binutils/bin" ]; then
    mkdir -p "${WORK_DIR}/host-bin"
    for tool in objcopy objdump readelf; do
        ln -sf "$(brew --prefix)/opt/binutils/bin/${tool}" "${WORK_DIR}/host-bin/g${tool}"
    done
    export PATH="${WORK_DIR}/host-bin:${PATH}"
fi

# ---- crosstool-ng ------------------------------------------------------------

CTNG_DIR="${WORK_DIR}/crosstool-ng"
ctng_archive="${WORK_DIR}/crosstool-ng-${CROSSTOOL_NG_VERSION}.tar.xz"
download_cached "$(crosstool_ng_url "${OS}" "${ARCH}")" "${ctng_archive}" "${CACHE_DIR}"
[ "$(sha512_file "${ctng_archive}")" = "${CROSSTOOL_NG_SHA512}" ] \
    || die "crosstool-ng archive checksum mismatch"
rm -rf "${CTNG_DIR}"
extract_archive "${ctng_archive}" "${CTNG_DIR}" 1
log_info "Building crosstool-ng ${CROSSTOOL_NG_VERSION}"
(cd "${CTNG_DIR}" && ./configure --enable-local > configure.log 2>&1 && make > make.log 2>&1) \
    || { tail -n 40 "${CTNG_DIR}"/*.log >&2; die "crosstool-ng build failed"; }

# ---- toolchain ---------------------------------------------------------------

BUILD_DIR="${WORK_DIR}/build-${TARGET}"
PREFIX="${WORK_DIR}/${PKG_NAME}"
PATCH_DIR="${WORK_DIR}/patches"
SRC_CACHE="${CACHE_DIR:+${CACHE_DIR}/crosstool-ng-sources}"
SRC_CACHE="${SRC_CACHE:-${WORK_DIR}/sources}"
rm -rf "${BUILD_DIR}" "${PREFIX}" "${PATCH_DIR}"
mkdir -p "${BUILD_DIR}" "${SRC_CACHE}" "${PATCH_DIR}/gcc/${GCC_VERSION}"
cp "${ROOT_DIR}"/patches/gcc/"${GCC_VERSION}"/*.patch "${PATCH_DIR}/gcc/${GCC_VERSION}/" 2>/dev/null || true
if [ "${TARGET#arm-}" != "${TARGET}" ]; then
    arm_multilib_patch > "${PATCH_DIR}/gcc/${GCC_VERSION}/9000-arm-multilib-required.patch"
fi

# GDB's Python, trimmed of what GDB does not use (Tk, IDLE, pip).
python_archive="${WORK_DIR}/$(basename "$(gdb_python_url "${OS}" "${ARCH}")")"
download_cached "$(gdb_python_url "${OS}" "${ARCH}")" "${python_archive}" "${CACHE_DIR}"
[ "$(sha256_stdin < "${python_archive}")" = "$(gdb_python_sha256 "${OS}" "${ARCH}")" ] \
    || die "Python archive checksum mismatch"
PYTHON_DIR="${PREFIX}/python"
extract_archive "${python_archive}" "${PYTHON_DIR}" 1
rm -rf "${PYTHON_DIR}"/bin/idle* "${PYTHON_DIR}"/bin/pip* \
    "${PYTHON_DIR}"/lib/itcl* "${PYTHON_DIR}"/lib/libtcl* "${PYTHON_DIR}"/lib/tcl* \
    "${PYTHON_DIR}"/lib/thread* "${PYTHON_DIR}"/lib/tk* \
    "${PYTHON_DIR}"/lib/python3.*/{tkinter,idlelib,turtledemo,ensurepip} \
    "${PYTHON_DIR}"/lib/python3.*/lib-dynload/_tkinter* \
    "${PYTHON_DIR}"/lib/python3.*/site-packages/pip*

{
    config_fragment
    printf 'CT_PREFIX_DIR="%s"\n' "${PREFIX}"
    printf '# CT_RM_RF_PREFIX_DIR is not set\n'
    printf 'CT_GDB_CROSS_PYTHON=y\nCT_GDB_CROSS_PYTHON_BINARY="%s"\n' "${PYTHON_DIR}/bin/python3"
    printf 'CT_EXTRA_LDFLAGS_FOR_HOST="-L%s"\n' "${PYTHON_DIR}/lib"
    printf 'CT_LOCAL_TARBALLS_DIR="%s"\n' "${SRC_CACHE}"
    printf 'CT_SAVE_TARBALLS=y\n'
    # GNU mirrors first: some upstream sites serve CI runners an error
    # page, which fails the digest check without trying other mirrors.
    printf 'CT_USE_MIRROR=y\nCT_MIRROR_BASE_URL="https://ftpmirror.gnu.org/gnu"\n'
    printf 'CT_LOCAL_PATCH_DIR="%s"\n' "${PATCH_DIR}"
    printf 'CT_PATCH_BUNDLED_LOCAL=y\n'
    # A sysroot in the toolchain, where picolibc installs.
    printf 'CT_CC_GCC_EXTRA_CONFIG_ARRAY="--with-sysroot=%s/%s"\n' "${PREFIX}" "${TARGET}"
    # Containerized CI builds run as root.
    if [ "$(id -u)" = 0 ]; then
        printf 'CT_EXPERIMENTAL=y\nCT_ALLOW_BUILD_AS_ROOT=y\nCT_ALLOW_BUILD_AS_ROOT_SURE=y\n'
    fi
} > "${BUILD_DIR}/defconfig"

CTNG=("${CTNG_DIR}/ct-ng")
(cd "${BUILD_DIR}" && "${CTNG[@]}" defconfig DEFCONFIG=defconfig > /dev/null)

for v in "GCC_VERSION:${GCC_VERSION}" "BINUTILS_VERSION:${BINUTILS_VERSION}" "GDB_VERSION:${GDB_VERSION}"; do
    grep -qx "CT_${v%%:*}=\"${v#*:}\"" "${BUILD_DIR}/.config" \
        || die "crosstool-ng ${CROSSTOOL_NG_VERSION} does not offer ${v%%:*}=${v#*:}"
done
tuple="$(cd "${BUILD_DIR}" && "${CTNG[@]}" show-tuple 2>/dev/null | tail -n1)"
[ "${tuple}" = "${TARGET}" ] || die "configuration builds ${tuple}, not ${TARGET}"

log_info "Building ${TARGET} toolchain (this takes a while)"
start="$(date +%s)"
(cd "${BUILD_DIR}" && "${CTNG[@]}" "build.$(nproc_portable)" > /dev/null 2>&1) \
    || { tail -n 60 "${BUILD_DIR}/build.log" >&2; die "toolchain build failed"; }
log_ok "built in $(( ($(date +%s) - start) / 60 )) min"

# ---- package -----------------------------------------------------------------

chmod -R u+w "${PREFIX}"
rm -f "${PREFIX}/build.log.bz2"
cp "${BUILD_DIR}/.config" "${PREFIX}/crosstool-ng.config"

"${PREFIX}/bin/${TARGET}-gcc" --version > /dev/null || die "built gcc does not run"
# libgcc reaches its data relative to the pc (toolchains/<target>.defconfig),
# so that code linked with it runs wherever it is loaded.
case "${TARGET}" in
    riscv*)
        while IFS= read -r lib; do
            if "${PREFIX}/bin/${TARGET}-readelf" -rW "${lib}" | grep 'R_RISCV_HI20' > /dev/null; then
                die "${lib} has absolute addresses (R_RISCV_HI20)"
            fi
        done < <(find "${PREFIX}/lib/gcc" -name libgcc.a)
        ;;
esac
[ -d "$("${PREFIX}/bin/${TARGET}-gcc" -print-sysroot)" ] || die "built gcc has no sysroot"

# GDB finds the bundled libpython relative to itself.
gdb_bin="${PREFIX}/bin/${TARGET}-gdb"
case "${OS}" in
    darwin)
        install_name_tool -add_rpath @loader_path/../python/lib "${gdb_bin}"
        codesign --force --sign - "${gdb_bin}"
        otool -L "${gdb_bin}" | grep -q '@rpath/libpython' \
            || die "gdb does not link libpython through its rpath"
        ;;
    linux)
        require_cmd patchelf
        # shellcheck disable=SC2016 # $ORIGIN is for the dynamic loader
        patchelf --set-rpath '$ORIGIN/../python/lib' "${gdb_bin}"
        ;;
esac
gdb_python="$(env -i PATH=/usr/bin:/bin HOME=/nonexistent "${gdb_bin}" -nx -batch \
    -ex 'python import sys; print(sys.version.split()[0])' 2>&1)" || true
[ "${gdb_python}" = "${GDB_PYTHON_VERSION}" ] \
    || die "gdb's Python does not work: ${gdb_python}"

log_info "Creating ${OUT_DIR}/${ARCHIVE_NAME}"
tar --create --xz --file "${OUT_DIR}/${ARCHIVE_NAME}" --directory "${WORK_DIR}" "${PKG_NAME}"
write_sha256 "${OUT_DIR}" "${ARCHIVE_NAME}"
if [ -n "${CACHE_DIR}" ]; then
    rm -f "${CACHE_DIR}/${TARGET}"-*-"${OS}-${ARCH}"-????????????????.tar.xz
    cp "${OUT_DIR}/${ARCHIVE_NAME}" "${CACHE_DIR}/${cache_key}"
fi
log_ok "Toolchain ready: ${OUT_DIR}/${ARCHIVE_NAME}"
