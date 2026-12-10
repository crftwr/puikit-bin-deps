#!/bin/sh
# puikit-shaderc for macOS: one universal (arm64 + x86_64) dylib, for macOS
# 14.0 and later, checked, then zipped with its licenses and a manifest.
#
#   sh macos/build.sh            # -> macos/build/puikit-shaderc-<ver>-macos-universal.zip
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CACHE="$ROOT/.cache"
OUT="$ROOT/macos/build"
PY=${PYTHON:-python3}
MIN_MACOS=14.0

eval "$("$PY" "$ROOT/fetch_sources.py" "$CACHE")"
VERSION="$GLSLANG_VERSION-$RELEASE"
NAME="puikit-shaderc-$VERSION-macos-universal"

# CMake and Ninja from PyPI, in a venv of their own (no Homebrew needed).
if [ ! -x "$CACHE/venv/bin/cmake" ]; then
    "$PY" -m venv "$CACHE/venv"
    "$CACHE/venv/bin/pip" install -q cmake ninja
fi
export PATH="$CACHE/venv/bin:$PATH"

BUILD="$OUT/tree"
cmake -S "$ROOT" -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS \
    -DGLSLANG_DIR="$GLSLANG_DIR" -DSPIRV_CROSS_DIR="$SPIRV_CROSS_DIR" \
    -DSPIRV_CROSS_VERSION="$SPIRV_CROSS_VERSION"
cmake --build "$BUILD" --target puikit-shaderc

STAGE="$OUT/$NAME"
rm -rf "$STAGE" && mkdir -p "$STAGE/licenses"
cp "$BUILD/libpuikit-shaderc.dylib" "$STAGE/"
strip -x "$STAGE/libpuikit-shaderc.dylib"
cp "$GLSLANG_DIR/LICENSE.txt" "$STAGE/licenses/glslang-LICENSE.txt"
cp "$SPIRV_CROSS_DIR/LICENSE" "$STAGE/licenses/SPIRV-Cross-LICENSE.txt"

# Both architectures, nothing but the system linked, the floor stamped.
[ "$(lipo -archs "$STAGE/libpuikit-shaderc.dylib")" = "x86_64 arm64" ] || {
    echo "not universal: $(lipo -archs "$STAGE/libpuikit-shaderc.dylib")" >&2; exit 1; }
if otool -L "$STAGE/libpuikit-shaderc.dylib" | grep '^[[:space:]]' | grep -v -e /usr/lib/ -e @rpath/libpuikit-shaderc; then
    echo "links something outside /usr/lib" >&2; exit 1
fi
vtool -show-build "$STAGE/libpuikit-shaderc.dylib" | grep -q "minos $MIN_MACOS" || {
    echo "not stamped for macOS $MIN_MACOS" >&2; exit 1; }

"$PY" "$ROOT/check/check.py" "$STAGE/libpuikit-shaderc.dylib" > "$STAGE/manifest.json"
(cd "$OUT" && rm -f "$NAME.zip" && zip -qr "$NAME.zip" "$NAME" && shasum -a 256 "$NAME.zip" > "$NAME.zip.sha256")
cat "$OUT/$NAME.zip.sha256"
