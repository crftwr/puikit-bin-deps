#!/bin/sh
# puikit-resvg for macOS: resvg's C API as one universal (arm64 + x86_64)
# dylib, for macOS 14.0 and later, checked, then zipped with its licenses (resvg's
# and every crate linked into it) and a manifest.
#
#   sh macos/build_resvg.sh      # -> macos/build/puikit-resvg-<ver>-macos-universal.zip
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CACHE="$ROOT/.cache"
OUT="$ROOT/macos/build"
PY=${PYTHON:-python3}
MIN_MACOS=14.0

eval "$("$PY" "$ROOT/fetch_sources.py" "$CACHE" puikit-resvg)"
VERSION="$RESVG_VERSION-$RELEASE"
NAME="puikit-resvg-$VERSION-macos-universal"
LIB=libpuikit-resvg.dylib

# The pinned Rust toolchain, installed by rustup into the cache (nothing
# outside this repository is touched: no PATH or profile edits).
export RUSTUP_HOME="$CACHE/rustup" CARGO_HOME="$CACHE/cargo"
if [ ! -x "$CARGO_HOME/bin/rustup" ]; then
    curl -sSf https://sh.rustup.rs -o "$CACHE/rustup-init.sh"
    sh "$CACHE/rustup-init.sh" -y --no-modify-path --profile minimal --default-toolchain none
fi
export PATH="$CARGO_HOME/bin:$PATH"
rustup toolchain install "$RUST" --profile minimal \
    --target aarch64-apple-darwin --target x86_64-apple-darwin
export RUSTUP_TOOLCHAIN="$RUST"

# resvg's production profile (LTO, one codegen unit, stripped), its default
# C API features, its own Cargo.lock.
"$PY" "$ROOT/resvg/apply_shim.py" "$RESVG_DIR"
export MACOSX_DEPLOYMENT_TARGET=$MIN_MACOS
export CARGO_TARGET_DIR="$OUT/resvg-target"
for target in aarch64-apple-darwin x86_64-apple-darwin; do
    (cd "$RESVG_DIR" && cargo build --locked --profile production -p resvg-capi --target "$target")
done

STAGE="$OUT/$NAME"
rm -rf "$STAGE" && mkdir -p "$STAGE/licenses"
lipo -create -output "$STAGE/$LIB" \
    "$CARGO_TARGET_DIR/aarch64-apple-darwin/production/libresvg.dylib" \
    "$CARGO_TARGET_DIR/x86_64-apple-darwin/production/libresvg.dylib"
install_name_tool -id "@rpath/$LIB" "$STAGE/$LIB"
strip -x "$STAGE/$LIB"
codesign --force --sign - "$STAGE/$LIB"
"$PY" "$ROOT/resvg/licenses.py" "$RESVG_DIR" "$STAGE/licenses"

# Both architectures, nothing but the system linked, the floor stamped.
[ "$(lipo -archs "$STAGE/$LIB")" = "x86_64 arm64" ] || {
    echo "not universal: $(lipo -archs "$STAGE/$LIB")" >&2; exit 1; }
if otool -L "$STAGE/$LIB" | grep '^[[:space:]]' | grep -v -e /usr/lib/ -e "@rpath/$LIB"; then
    echo "links something outside /usr/lib" >&2; exit 1
fi
# resvg's C API and the shim's pkr_ functions, nothing else.
if nm -gU -arch arm64 "$STAGE/$LIB" | awk '{print $3}' | grep -v -e '^_resvg_' -e '^_pkr_'; then
    echo "exports beyond resvg_ and pkr_" >&2; exit 1
fi
vtool -show-build "$STAGE/$LIB" | grep -q "minos $MIN_MACOS" || {
    echo "not stamped for macOS $MIN_MACOS" >&2; exit 1; }

"$PY" "$ROOT/resvg/check.py" "$STAGE/$LIB" "$RESVG_VERSION" "$RUST" > "$STAGE/manifest.json"
(cd "$OUT" && rm -f "$NAME.zip" && zip -qr "$NAME.zip" "$NAME" && shasum -a 256 "$NAME.zip" > "$NAME.zip.sha256")
ls -l "$STAGE/$LIB"
cat "$OUT/$NAME.zip.sha256"
