#!/usr/bin/env bash
#
# Build the EmLoad macOS installer package (.pkg).
#
#   ./gui-macos/scripts/build-pkg.sh
#   VERSION=1.2.3 CHANNEL='RC 2' ./gui-macos/scripts/build-pkg.sh
#   CHANNEL='' ./gui-macos/scripts/build-pkg.sh   # stable build
#   SKIP_APP_BUILD=1 ./gui-macos/scripts/build-pkg.sh
#
# Defaults describe the current release, v27.3.0 Canary Beta 2. Output goes to
# dist/EmLoad-<output-tag>-macos.pkg.
#
# The installed layout matches the release pkg:
#   /Applications/EmLoad.app
#   /Library/Frameworks/Python.framework/Versions/3.12
#   /Library/Application Support/EmLoad/venv
#
# Optional inputs:
#   VERSION                   Release version (default 27.3.0)
#   CHANNEL                   "Canary Beta 2" by default; empty means Stable
#   BUILD_NUMBER              CFBundleVersion (default 10)
#   OUTPUT_TAG                File name tag (default <version>[-<slug>])
#   SKIP_APP_BUILD=1          Reuse dist/EmLoad.app instead of rebuilding it
#   PYTHON_MAJOR_MINOR        Framework version directory (default 3.12)
#   PYTHON_BIN                Interpreter used to create a fresh venv
#   PYTHON_FRAMEWORK_SOURCE   Extracted .../Versions/3.12 directory to bundle
#   VENV_SOURCE               Ready-made venv to copy (skips pip install)
#   EMLOAD_SKIP_ZSIGN_INSTALL Forwarded to build-app.sh (default 1)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/.." && pwd)"
DIST="$PKG/dist"

VERSION="${VERSION:-27.3.0}"
CHANNEL="${CHANNEL:-Canary Beta 2}"
BUILD_NUMBER="${BUILD_NUMBER:-10}"
PYTHON_MAJOR_MINOR="${PYTHON_MAJOR_MINOR:-3.12}"
PYTHON_FRAMEWORK_SOURCE="${PYTHON_FRAMEWORK_SOURCE:-}"
VENV_SOURCE="${VENV_SOURCE:-}"
SKIP_APP_BUILD="${SKIP_APP_BUILD:-0}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: VERSION must look like 27.3.0 (got '$VERSION')." >&2
    exit 1
fi

# Channel slug is used for the file name and the EmLoadRelease stamp.
if [[ -n "$CHANNEL" ]]; then
    SLUG="$(printf '%s' "$CHANNEL" | tr -cd '0-9A-Za-z' | tr '[:upper:]' '[:lower:]')"
    OUTPUT_TAG="${OUTPUT_TAG:-$VERSION-$SLUG}"
    RELEASE_STAMP="$VERSION-$SLUG"
else
    OUTPUT_TAG="${OUTPUT_TAG:-$VERSION}"
    RELEASE_STAMP="$VERSION"
fi

FINAL_VENV="/Library/Application Support/EmLoad/venv"
FINAL_FRAMEWORK="/Library/Frameworks/Python.framework/Versions/$PYTHON_MAJOR_MINOR"
PYTHON_EXE="python$PYTHON_MAJOR_MINOR"   # e.g. python3.12

echo "==> EmLoad macOS PKG $VERSION ${CHANNEL:-Stable} ($OUTPUT_TAG)"

mkdir -p "$DIST"
APP="$DIST/EmLoad.app"
INFO="$APP/Contents/Info.plist"

# ------------------------------------------------------------------ app
if [[ "$SKIP_APP_BUILD" != "1" ]]; then
    echo "==> Building EmLoad.app"
    EMLOAD_RELEASE="$RELEASE_STAMP" \
    EMLOAD_SKIP_ZSIGN_INSTALL="${EMLOAD_SKIP_ZSIGN_INSTALL:-1}" \
        "$HERE/build-app.sh"
elif [[ ! -d "$APP" ]]; then
    echo "error: SKIP_APP_BUILD=1 but $APP is missing." >&2
    exit 1
else
    echo "==> Reusing $APP"
fi

# Always restamp: a reused app may carry a different release tag.
set_plist() {
    /usr/libexec/PlistBuddy -c "Set :$1 $2" "$INFO" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$INFO"
}
set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$BUILD_NUMBER"
/usr/libexec/PlistBuddy -c "Delete :EmLoadRelease" "$INFO" 2>/dev/null || true
set_plist EmLoadRelease "$RELEASE_STAMP"
if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || \
        echo "warning: re-signing $APP failed." >&2
fi

# ------------------------------------------------------------------ staging
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/emload-pkg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/Applications" \
         "$STAGE/Library/Application Support" \
         "$STAGE/Library/Frameworks/Python.framework/Versions"

echo "==> Staging application"
ditto "$APP" "$STAGE/Applications/EmLoad.app"

echo "==> Staging Python $PYTHON_MAJOR_MINOR framework"
if [[ -n "$PYTHON_FRAMEWORK_SOURCE" ]]; then
    SRC="$PYTHON_FRAMEWORK_SOURCE"
    if [[ -d "$SRC/Versions/$PYTHON_MAJOR_MINOR" ]]; then
        SRC="$SRC/Versions/$PYTHON_MAJOR_MINOR"
    fi
    [[ -d "$SRC" ]] || { echo "error: PYTHON_FRAMEWORK_SOURCE '$SRC' is not a directory." >&2; exit 1; }
    ditto "$SRC" "$STAGE/Library/Frameworks/Python.framework/Versions/$PYTHON_MAJOR_MINOR"
elif [[ -d "$FINAL_FRAMEWORK" ]]; then
    ditto "$FINAL_FRAMEWORK" "$STAGE/Library/Frameworks/Python.framework/Versions/$PYTHON_MAJOR_MINOR"
else
    echo "error: no Python framework found. Set PYTHON_FRAMEWORK_SOURCE to an extracted Versions/$PYTHON_MAJOR_MINOR directory." >&2
    exit 1
fi

echo "==> Preparing runtime venv"
VENV="$STAGE/Library/Application Support/EmLoad/venv"
mkdir -p "$(dirname "$VENV")"
if [[ -n "$VENV_SOURCE" ]]; then
    [[ -d "$VENV_SOURCE" ]] || { echo "error: VENV_SOURCE '$VENV_SOURCE' is not a directory." >&2; exit 1; }
    ditto "$VENV_SOURCE" "$VENV"
else
    PYTHON_BIN="${PYTHON_BIN:-}"
    if [[ -z "$PYTHON_BIN" ]]; then
        for candidate in \
            "$FINAL_FRAMEWORK/bin/$PYTHON_EXE" \
            "$(command -v "$PYTHON_EXE" 2>/dev/null || true)" \
            "$(command -v python3 2>/dev/null || true)"; do
            if [[ -n "$candidate" && -x "$candidate" ]]; then
                PYTHON_BIN="$candidate"
                break
            fi
        done
    fi
    [[ -n "$PYTHON_BIN" && -x "$PYTHON_BIN" ]] || {
        echo "error: no Python $PYTHON_MAJOR_MINOR interpreter; set PYTHON_BIN." >&2
        exit 1
    }
    echo "    using $PYTHON_BIN"
    "$PYTHON_BIN" -m venv --copies "$VENV"
    # Prebuilt wheels only: a source build of cryptography needs a Rust/OpenSSL
    # toolchain that a clean Mac (and the bundled framework) does not provide.
    "$VENV/bin/python" -m pip install --disable-pip-version-check --only-binary :all: -r "$REPO/requirements.txt"
fi

# A venv embeds absolute paths (pyvenv.cfg, console-script shims, .pth files).
# Rebase them to where the pkg installs them so the copy is not tied to staging.
HOME_DIR="$(awk -F' = ' '/^home = / {print $2; exit}' "$VENV/pyvenv.cfg" 2>/dev/null || true)"
/usr/bin/python3 - "$VENV" "$FINAL_VENV" "$FINAL_FRAMEWORK/bin" "${HOME_DIR:-}" <<'PY'
import os, sys

venv, final_venv, final_home, old_home = sys.argv[1:5]
pairs = [(venv, final_venv)]
if old_home:
    pairs.append((old_home, final_home))

for root, dirs, files in os.walk(venv):
    dirs[:] = [d for d in dirs if d != "__pycache__"]
    for name in files:
        path = os.path.join(root, name)
        is_text = name == "pyvenv.cfg" or name.endswith((".pth", ".sh")) or root.endswith("/bin")
        if not is_text:
            continue
        try:
            with open(path, "rb") as handle:
                data = handle.read()
        except OSError:
            continue
        if b"\0" in data:  # skip Mach-O / compiled helpers
            continue
        text = data.decode("utf-8", "replace")
        updated = text
        for old, new in pairs:
            updated = updated.replace(old, new)
        if updated != text:
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(updated)
PY

# ------------------------------------------------------------------- package
OUTPUT="$DIST/EmLoad-$OUTPUT_TAG-macos.pkg"
rm -f "$OUTPUT"
echo "==> Building $OUTPUT"
pkgbuild --root "$STAGE" \
         --identifier "com.emload.mac.installer" \
         --version "$VERSION" \
         --install-location "/" \
         "$OUTPUT"

shasum -a 256 "$OUTPUT" | awk '{print $1}' > "$OUTPUT.sha256"
echo "==> Done"
ls -lh "$OUTPUT"
echo "SHA-256: $(cat "$OUTPUT.sha256")"
