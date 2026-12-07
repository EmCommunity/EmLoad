#!/usr/bin/env bash
#
# Compile the headless EmLoad pairing helper for the Macs EmLoad runs on and
# write a single universal binary. The helper is the remote-pairing subset of
# jkcoxson/idevice_pair; it creates an RPPairing file over USB so the Mac app
# can export pairing records that work on current iOS versions.
#
#   ./gui-macos/scripts/build-pair.sh -o /path/to/emload-pair
#   ARCHS="x86_64" ./gui-macos/scripts/build-pair.sh -o emload-pair
#
# The host architecture is required. Any other requested architecture that
# cannot be compiled is skipped with a warning.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/.." && pwd)"
SRC="$REPO/tools/emload-pair"
CACHE="$PKG/.build/pair-deps"
DEST=""
HOST="$(uname -m)"
MIN_OS="11.0"

usage() {
    echo "usage: build-pair.sh -o /path/to/emload-pair" >&2
    exit 2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o)
            DEST="${2:-}"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "unknown argument: $1" >&2
            usage
            ;;
    esac
done

[[ -n "$DEST" ]] || usage
command -v cargo >/dev/null 2>&1 || {
    echo "error: cargo is required to build the pairing helper." >&2
    exit 1
}

if [[ -z "${ARCHS:-}" ]]; then
    ARCHS="x86_64 arm64"
fi
# shellcheck disable=SC2206
ARCH_LIST=($ARCHS)

SLICES=()
BUILT=()
for arch in "${ARCH_LIST[@]}"; do
    case "$arch" in
        x86_64) target="x86_64-apple-darwin" ;;
        arm64) target="aarch64-apple-darwin" ;;
        *)
            echo "warning: unsupported architecture $arch; skipping." >&2
            continue
            ;;
    esac
    slice="$CACHE/emload-pair-$arch"
    echo "==> Compiling emload-pair ($arch)"
    if ! MACOSX_DEPLOYMENT_TARGET="$MIN_OS" \
        cargo build --release --manifest-path "$SRC/Cargo.toml" \
        --target "$target" --target-dir "$CACHE/cargo-$arch" >&2; then
        if [[ "$arch" == "$HOST" ]]; then
            echo "error: emload-pair failed to build for the host architecture ($HOST)." >&2
            exit 1
        fi
        echo "warning: skipping emload-pair $arch; $HOST will still be included." >&2
        continue
    fi
    cp "$CACHE/cargo-$arch/$target/release/emload-pair" "$slice"
    if ! lipo "$slice" -verify_arch "$arch" >/dev/null 2>&1; then
        echo "error: emload-pair was not built for $arch" >&2
        exit 1
    fi
    SLICES+=("$slice")
    BUILT+=("$arch")
done

if [[ ${#SLICES[@]} -eq 0 ]]; then
    echo "error: no emload-pair architectures were built." >&2
    exit 1
fi

mkdir -p "$(dirname "$DEST")"
if [[ ${#SLICES[@]} -eq 1 ]]; then
    cp "${SLICES[0]}" "$DEST"
else
    lipo -create "${SLICES[@]}" -output "$DEST"
fi
chmod 755 "$DEST"
if command -v codesign >/dev/null 2>&1; then
    codesign --force --sign - "$DEST" >/dev/null 2>&1 || \
        echo "warning: ad-hoc signing emload-pair failed" >&2
fi

echo "==> emload-pair ($(printf '%s ' "${BUILT[@]}")) -> $DEST"
