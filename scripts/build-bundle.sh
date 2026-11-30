#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 Core Devices LLC
#
# Build a self-contained PebbleOS SDK bundle for a target (os, arch).
#
# Output: dist/pebbleos-sdk-<version>-<os>-<arch>.tar.gz containing all
# component archives plus an install.sh and pinned versions.sh.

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
Usage: $(basename "$0") [--os <linux|darwin>] [--arch <x86_64|aarch64>] [--out <dir>] [--cache-dir <dir>] [--prebuilt <file>]...

Builds dist/pebbleos-sdk-<version>-<os>-<arch>.tar.gz.

Options:
  --os ARG          Target OS (default: host OS)
  --arch ARG        Target architecture (default: host arch)
  --out DIR         Output directory (default: ${ROOT_DIR}/dist)
  --cache-dir DIR   Cache downloaded and built component archives in DIR
                    (reuse on rebuild)
  --prebuilt FILE   Use a pre-built toolchain (scripts/build-toolchain.sh)
                    or picolibc overlay (scripts/build-picolibc.sh) archive
                    instead of building it; repeatable
  -h, --help        Show this help
EOF
}

OS=""; ARCH=""; OUT_DIR="${ROOT_DIR}/dist"; CACHE_DIR=""; PREBUILT=()
while [ $# -gt 0 ]; do
    case "$1" in
        --os)        OS="$2"; shift 2 ;;
        --arch)      ARCH="$2"; shift 2 ;;
        --out)       OUT_DIR="$2"; shift 2 ;;
        --cache-dir) CACHE_DIR="$2"; shift 2 ;;
        --prebuilt)  PREBUILT+=("$2"); shift 2 ;;
        -h|--help)   usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done
[ -n "${CACHE_DIR}" ] && mkdir -p "${CACHE_DIR}"

OS="${OS:-$(detect_os)}"
ARCH="${ARCH:-$(detect_arch)}"
case "${OS}" in linux|darwin) ;; *) die "unsupported os: ${OS}" ;; esac
case "${ARCH}" in x86_64|aarch64) ;; *) die "unsupported arch: ${ARCH}" ;; esac
[ "${OS}/${ARCH}" = darwin/x86_64 ] && die "unsupported platform: darwin/x86_64"

require_cmd tar
mkdir -p "${OUT_DIR}"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

BUNDLE_NAME="pebbleos-sdk-${SDK_VERSION}-${OS}-${ARCH}"
BUNDLE_ROOT="${STAGE_DIR}/${BUNDLE_NAME}"
mkdir -p "${BUNDLE_ROOT}/components"

log_info "Building bundle: ${BUNDLE_NAME}"

# ---- 1. Fetch components -------------------------------------------------------
# A component whose function returns a URL is downloaded (reusing the cache
# when available, see download_cached). The others are compiled: a toolchain
# by build-toolchain.sh, only for this host since it runs the result, and a
# picolibc overlay by build-picolibc.sh against the toolchain fetched just
# before it. --prebuilt supplies them instead (CI builds them once in
# dedicated jobs). Only `name` and `url_fn` are needed here; `dest_subdir`
# and `strip` are used by install.sh.

host_matches() { [ "${OS}" = "$(detect_os)" ] && [ "${ARCH}" = "$(detect_arch)" ]; }

used_prebuilt=()
while IFS=: read -r name url_fn _ _; do
    [ -n "${name}" ] || continue
    url="$("${url_fn}" "${OS}" "${ARCH}")" \
        || die "no URL configured for ${name} on ${OS}/${ARCH}"
    filename="$(basename "${url}")"
    out="${BUNDLE_ROOT}/components/${filename}"
    prebuilt=""
    for f in ${PREBUILT[@]+"${PREBUILT[@]}"}; do
        [ "$(basename "${f}")" = "${filename}" ] && prebuilt="${f}"
    done
    if [ "${url}" != "${url#*://}" ]; then
        download_cached "${url}" "${out}" "${CACHE_DIR}"
    elif [ -n "${prebuilt}" ]; then
        [ -f "${prebuilt}" ] || die "prebuilt archive not found: ${prebuilt}"
        cp "${prebuilt}" "${out}"
        used_prebuilt+=("${filename}")
    elif toolchain_targets | grep -q ":${url_fn}:"; then
        host_matches || die "no --prebuilt ${filename}: toolchains are built on their own host"
        "${SCRIPT_DIR}/build-toolchain.sh" --target "$(toolchain_targets | grep ":${url_fn}:" | cut -d: -f1)" \
            --out "${STAGE_DIR}/built" ${CACHE_DIR:+--cache-dir "${CACHE_DIR}"} < /dev/null
        cp "${STAGE_DIR}/built/${filename}" "${out}"
    elif picolibc_targets | grep -q ":${url_fn}\$"; then
        entry="$(picolibc_targets | grep ":${url_fn}\$")"
        toolchain_archive=""
        if host_matches; then
            toolchain_archive="${BUNDLE_ROOT}/components/$("$(echo "${entry}" | cut -d: -f2)" "${OS}" "${ARCH}")"
        fi
        "${SCRIPT_DIR}/build-picolibc.sh" --target "${entry%%:*}" --out "${STAGE_DIR}/built" \
            ${toolchain_archive:+--toolchain-archive "${toolchain_archive}"} \
            ${CACHE_DIR:+--cache-dir "${CACHE_DIR}"} < /dev/null
        cp "${STAGE_DIR}/built/${filename}" "${out}"
    else
        die "don't know how to fetch ${name} (${filename})"
    fi
    log_ok "ready ${filename} ($(wc -c < "${out}" | awk '{print $1}') bytes)"
done < <(sdk_components)

# A supplied archive the bundle does not use is a stale build.
for f in ${PREBUILT[@]+"${PREBUILT[@]}"}; do
    case " ${used_prebuilt[*]+${used_prebuilt[*]}} " in
        *" $(basename "${f}") "*) ;;
        *) die "prebuilt archive $(basename "${f}") is not part of this bundle (stale build?)" ;;
    esac
done

# ---- 3. Pack ------------------------------------------------------------------
# Embed manifest, install script, and pinned versions.
cp "${ROOT_DIR}/versions.sh" "${BUNDLE_ROOT}/versions.sh"
cp "${ROOT_DIR}/scripts/install.sh" "${BUNDLE_ROOT}/install.sh"
cp "${ROOT_DIR}/scripts/lib/common.sh" "${BUNDLE_ROOT}/common.sh"
cp "${ROOT_DIR}/scripts/lib/platform.sh" "${BUNDLE_ROOT}/platform.sh"
chmod +x "${BUNDLE_ROOT}/install.sh"

# Persist target metadata for the embedded installer.
cat > "${BUNDLE_ROOT}/manifest.sh" <<EOF
# Auto-generated by build-bundle.sh — do not edit by hand.
BUNDLE_OS="${OS}"
BUNDLE_ARCH="${ARCH}"
BUNDLE_SDK_VERSION="${SDK_VERSION}"
EOF

# Pack.
TARBALL="${OUT_DIR}/${BUNDLE_NAME}.tar.gz"
log_info "Creating ${TARBALL}"
tar --create --gzip --file "${TARBALL}" --directory "${STAGE_DIR}" "${BUNDLE_NAME}"

# Generate sha256.
if command -v shasum >/dev/null 2>&1; then
    (cd "${OUT_DIR}" && shasum -a 256 "${BUNDLE_NAME}.tar.gz" > "${BUNDLE_NAME}.tar.gz.sha256")
elif command -v sha256sum >/dev/null 2>&1; then
    (cd "${OUT_DIR}" && sha256sum "${BUNDLE_NAME}.tar.gz" > "${BUNDLE_NAME}.tar.gz.sha256")
fi

log_ok "Bundle ready: ${TARBALL}"
