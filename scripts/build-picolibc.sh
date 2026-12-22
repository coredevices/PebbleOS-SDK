#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 Core Devices LLC
#
# Build a picolibc toolchain overlay bundled with the SDK (invoked by
# build-bundle.sh; see picolibc_targets in versions.sh).
#
# Builds picolibc at PICOLIBC_COMMIT (plus patches/picolibc/*.patch) for
# every multilib of the --target toolchain, installs into the toolchain
# sysroot layout, packages the result, and smoke-tests it against a
# pristine toolchain tree. The toolchain comes from --toolchain-archive
# (the bundle build passes the one it already has) or is built for the
# host with build-toolchain.sh. With --cache-dir, a finished overlay is
# cached (keyed by picolibc version and commit, patches, and the
# toolchain's version and multilibs) and reused on later runs.
#
# Output: dist/<archive> (see picolibc_targets) — an overlay rooted at the
# toolchain install dir (extract with --strip-components=1), providing
# picolibc.specs next to libgcc (lib/gcc/<target>/<ver>/) so that
# `<target>-gcc -specs=picolibc.specs` works out of the box — which is
# also how the PebbleOS build discovers the pre-built libc
# (`<target>-gcc -print-file-name=picolibc.specs`) — plus the
# headers and libs in the toolchain sysroot, where gcc also finds them
# without the specs, as the toolchain's C library.
#
# Build options match the PebbleOS firmware ABI: C99 formatted I/O with
# long-long support (the firmware printf contract), no thread-local storage
# (libc state is a single global block; the firmware does not program a TLS
# base per task), and upstream's 64-bit time_t.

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
Usage: $(basename "$0") --target <target> [--out <dir>] [--cache-dir <dir>] [--toolchain-archive <file>]

Builds the picolibc overlay for a toolchain into dist/. Requires meson,
ninja, and git on PATH.

Options:
  --target TARGET   One of: $(picolibc_targets | cut -d: -f1 | tr '\n' ' ')
  --out DIR         Output directory (default: ${ROOT_DIR}/dist)
  --cache-dir DIR   Cache the toolchain and the built overlay in DIR (same
                    cache as build-bundle.sh --cache-dir)
  --toolchain-archive FILE
                    Use this host's already-built toolchain archive (see
                    build-toolchain.sh) instead of building one
  -h, --help        Show this help
EOF
}

TARGET=""; OUT_DIR="${ROOT_DIR}/dist"; CACHE_DIR=""; TOOLCHAIN_ARCHIVE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --target)            TARGET="$2"; shift 2 ;;
        --out)               OUT_DIR="$2"; shift 2 ;;
        --cache-dir)         CACHE_DIR="$2"; shift 2 ;;
        --toolchain-archive) TOOLCHAIN_ARCHIVE="$2"; shift 2 ;;
        -h|--help)           usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done
[ -n "${CACHE_DIR}" ] && mkdir -p "${CACHE_DIR}"

toolchain_fn=""; archive_fn=""
while IFS=: read -r t tc_fn arc_fn; do
    [ "${t}" = "${TARGET}" ] || continue
    toolchain_fn="${tc_fn}"; archive_fn="${arc_fn}"
done < <(picolibc_targets)
[ -n "${archive_fn}" ] || die "unknown target: ${TARGET:-<none>} (see --help)"

# Target specifics: meson cpu_family of the default multilib, and the arch
# flags the smoke test links with, one PebbleOS core each.
case "${TARGET}" in
    arm-*)
        CPU_FAMILY="arm"
        LIB_C_ARGS=""
        SMOKE_FLAGS=(
            "-mthumb -mcpu=cortex-m3"
            "-mthumb -mcpu=cortex-m4"
            "-mthumb -mcpu=cortex-m4 -mfloat-abi=softfp -mfpu=fpv4-sp-d16"
            "-mthumb -mcpu=cortex-m4 -mfloat-abi=hard -mfpu=fpv4-sp-d16"
            "-mthumb -mcpu=cortex-m7 -mfloat-abi=hard -mfpu=fpv5-d16"
            "-mthumb -mcpu=cortex-m33+nofp+nodsp"
            "-mthumb -mcpu=cortex-m33 -mfloat-abi=hard -mfpu=fpv5-sp-d16"
            "-mthumb -mcpu=star-mc1 -mfloat-abi=softfp -mfpu=fpv5-sp-d16"
        )
        ;;
    riscv*)
        CPU_FAMILY="riscv64"
        # Data reached relative to the pc, as in the toolchain's libgcc: code
        # linked with the library runs wherever it is loaded.
        LIB_C_ARGS=", '-mcmodel=medany'"
        SMOKE_FLAGS=(
            "-march=rv32emc_zicsr_zifencei -mabi=ilp32e -mcmodel=medany"
            "-march=rv32imac_zicsr_zifencei -mabi=ilp32 -mcmodel=medany"
            "-march=rv32imafc_zicsr_zifencei -mabi=ilp32f -mcmodel=medany"
            ""
        )
        ;;
    *) die "no build settings for target: ${TARGET}" ;;
esac

require_cmd git tar meson ninja
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"

OS="$(detect_os)"; ARCH="$(detect_arch)"
ARCHIVE_NAME="$("${archive_fn}" "${OS}" "${ARCH}")"
TARBALL="${OUT_DIR}/${ARCHIVE_NAME}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT
# Resolve symlinks (macOS mktemp yields /var/..., a symlink to /private/var):
# gcc prints physical paths, so the DESTDIR-staged tree only matches
# ${STAGING}${TOOLCHAIN} if ${TOOLCHAIN} is physical too.
WORK_DIR="$(cd "${WORK_DIR}" && pwd -P)"

# ---- toolchain ----------------------------------------------------------------
# The overlay is coupled to the exact toolchain: the multilib set and the
# specs/sysroot layout come from it. Always build against a pristine
# archive of it, never a toolchain already on PATH.

filename="$("${toolchain_fn}" "${OS}" "${ARCH}")"
if [ -n "${TOOLCHAIN_ARCHIVE}" ]; then
    [ -f "${TOOLCHAIN_ARCHIVE}" ] \
        || die "toolchain archive not found: ${TOOLCHAIN_ARCHIVE}"
    [ "$(basename "${TOOLCHAIN_ARCHIVE}")" = "${filename}" ] \
        || die "toolchain archive $(basename "${TOOLCHAIN_ARCHIVE}") does not match expected ${filename}"
    archive="${TOOLCHAIN_ARCHIVE}"
else
    "${SCRIPT_DIR}/build-toolchain.sh" --target "${TARGET}" --out "${WORK_DIR}" \
        ${CACHE_DIR:+--cache-dir "${CACHE_DIR}"}
    archive="${WORK_DIR}/${filename}"
fi

TOOLCHAIN="${WORK_DIR}/toolchain"
log_info "Extracting toolchain"
extract_archive "${archive}" "${TOOLCHAIN}" 1
export PATH="${TOOLCHAIN}/bin:${PATH}"
[ -x "${TOOLCHAIN}/bin/${TARGET}-gcc" ] || die "toolchain extraction failed"
SYSROOT="$(cd "$("${TARGET}-gcc" -print-sysroot)" && pwd -P)"

# ---- check the overlay cache -------------------------------------------------
# Keyed by the pinned commit, the patches, this script, and the toolchain's
# version and multilibs, so any of them changing invalidates cached overlays
# even without a version bump.

key="$({ cat "${ROOT_DIR}"/patches/picolibc/*.patch "${SCRIPT_DIR}/build-picolibc.sh" 2>/dev/null
         "${TARGET}-gcc" --version | head -n1
         "${TARGET}-gcc" -print-multi-lib; } | sha256_stdin | cut -c1-16)"
overlay_cache_key="${ARCHIVE_NAME%.tar.gz}-${PICOLIBC_COMMIT}-${key}.tar.gz"
if [ -n "${CACHE_DIR}" ] && [ -f "${CACHE_DIR}/${overlay_cache_key}" ]; then
    log_info "Using cached overlay: ${CACHE_DIR}/${overlay_cache_key}"
    cp "${CACHE_DIR}/${overlay_cache_key}" "${TARBALL}"
    write_sha256 "${OUT_DIR}" "${ARCHIVE_NAME}"
    log_ok "Overlay ready: ${TARBALL}"
    exit 0
fi

# ---- fetch + patch picolibc at the pinned commit -----------------------------

SRC_DIR="${WORK_DIR}/picolibc"
log_info "Fetching picolibc ${PICOLIBC_COMMIT}"
git init -q "${SRC_DIR}"
git -C "${SRC_DIR}" remote add origin https://github.com/picolibc/picolibc.git
git -C "${SRC_DIR}" fetch -q --depth 1 origin "${PICOLIBC_COMMIT}"
git -C "${SRC_DIR}" checkout -q FETCH_HEAD

for patch in "${ROOT_DIR}"/patches/picolibc/*.patch; do
    [ -e "${patch}" ] || continue # unexpanded glob: no patches
    log_info "Applying $(basename "${patch}")"
    git -C "${SRC_DIR}" apply "${patch}"
done

# ---- build -------------------------------------------------------------------
# Every toolchain multilib is built so gcc picks the right variant from
# whatever arch flags a firmware build uses. picocrt/semihost stay enabled:
# the firmware supplies its own startup and syscalls (it links with
# -nostartfiles), and crt0 + semihosting make the overlay usable standalone.

CROSS_FILE="${WORK_DIR}/cross.txt"
cat > "${CROSS_FILE}" <<EOF
[binaries]
c = ['${TARGET}-gcc', '-nostdlib'${LIB_C_ARGS}]
ar = '${TARGET}-ar'
as = '${TARGET}-as'
nm = '${TARGET}-nm'
strip = '${TARGET}-strip'

[host_machine]
system = 'none'
cpu_family = '${CPU_FAMILY}'
cpu = '${CPU_FAMILY}'
endian = 'little'

[properties]
skip_sanity_check = true
EOF

BUILD_DIR="${WORK_DIR}/build"
log_info "Configuring picolibc"
meson setup "${BUILD_DIR}" "${SRC_DIR}" \
    --cross-file "${CROSS_FILE}" \
    --buildtype minsize \
    --prefix "${SYSROOT}" \
    -Dincludedir=include \
    -Dlibdir=lib \
    -Dsysroot-install=true \
    -Dtests=false \
    -Dio-long-long=true \
    -Dformat-default=long-long \
    -Dthread-local-storage=false \
    -Dfast-memfuncs=true \
    -Dstdio-locking=true

log_info "Building picolibc for ${TARGET} (all multilibs — this takes a while)"
ninja -C "${BUILD_DIR}"

STAGING="${WORK_DIR}/staging"
# The install log is quieted but must survive a failure: the EXIT trap
# wipes WORK_DIR, so dump the tail before dying.
DESTDIR="${STAGING}" ninja -C "${BUILD_DIR}" install > "${WORK_DIR}/install.log" 2>&1 \
    || { tail -n 40 "${WORK_DIR}/install.log" >&2; die "picolibc install failed"; }

# ---- package -----------------------------------------------------------------
# DESTDIR mirrors absolute install paths; everything lands under the
# toolchain root (specs + headers/libs in the sysroot). Re-root that subtree
# as picolibc-<version>/ so the archive extracts into the toolchain dir with
# --strip-components=1, matching the component manifest entry.

STAGED_ROOT="${STAGING}${TOOLCHAIN}"
[ -d "${STAGED_ROOT}" ] || die "unexpected staging layout (no ${STAGED_ROOT})"
find "${STAGED_ROOT}/lib/gcc" -name picolibc.specs 2>/dev/null | grep -q . \
    || die "picolibc.specs missing from staged install"
case "${TARGET}" in
    riscv*)
        while IFS= read -r lib; do
            if "${TARGET}-readelf" -rW "${lib}" | grep 'R_RISCV_HI20' > /dev/null; then
                die "${lib} has absolute addresses (R_RISCV_HI20)"
            fi
        done < <(find "${STAGED_ROOT}" -name 'lib*.a')
        ;;
esac

PKG_DIR="${WORK_DIR}/pkg"
PKG_NAME="picolibc-${PICOLIBC_VERSION}"
mkdir -p "${PKG_DIR}"
mv "${STAGED_ROOT}" "${PKG_DIR}/${PKG_NAME}"
# meson stages a few empty dirs (e.g. bin/); keep the overlay to real files.
find "${PKG_DIR}" -type d -empty -delete
# Ship the upstream license text alongside the installed headers/libs.
mkdir -p "${PKG_DIR}/${PKG_NAME}/share/doc/picolibc"
cp "${SRC_DIR}/COPYING.picolibc" "${PKG_DIR}/${PKG_NAME}/share/doc/picolibc/"

log_info "Creating ${TARBALL}"
tar --create --gzip --file "${TARBALL}" --directory "${PKG_DIR}" "${PKG_NAME}"
write_sha256 "${OUT_DIR}" "${ARCHIVE_NAME}"

# ---- smoke test ---------------------------------------------------------------
# Overlay the produced archive onto the pristine toolchain tree (exactly
# what install.sh does) and verify the contract PebbleOS relies on: gcc
# finds picolibc.specs, time_t is 64-bit,
# and a program links for every core the firmware targets.

log_info "Smoke-testing overlay"
tar --extract --gzip --file "${TARBALL}" --directory "${TOOLCHAIN}" --strip-components=1

specs="$("${TARGET}-gcc" -print-file-name=picolibc.specs)"
if [ "${specs}" = "picolibc.specs" ] || [ ! -f "${specs}" ]; then
    die "gcc does not find picolibc.specs after overlay"
fi

cat > "${WORK_DIR}/smoke.c" <<'EOF'
#include <stdio.h>
#include <time.h>
_Static_assert(sizeof(time_t) == 8, "time_t must be 64-bit");
int main(void) {
    printf("%lld %lld\n", 1LL << 40, (long long)time(NULL));
    return 0;
}
EOF
# --oslib/--crt0=semihost stand in for the stdout/gettimeofday the firmware
# provides itself; without an oslib picolibc leaves those to the program.
for flags in "${SMOKE_FLAGS[@]}"; do
    # shellcheck disable=SC2086 # flags is a list on purpose
    "${TARGET}-gcc" ${flags} -specs=picolibc.specs \
        --oslib=semihost --crt0=semihost \
        "${WORK_DIR}/smoke.c" -o "${WORK_DIR}/smoke.elf" \
        || die "smoke link failed for: ${flags}"
    # shellcheck disable=SC2086
    log_ok "links with ${flags:-no flags} ($("${TARGET}-gcc" ${flags} -print-multi-directory))"
done

# Cache only a smoke-tested overlay.
if [ -n "${CACHE_DIR}" ]; then
    cp "${TARBALL}" "${CACHE_DIR}/${overlay_cache_key}"
fi

log_ok "Overlay ready: ${TARBALL}"
