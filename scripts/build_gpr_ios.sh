#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor/GPR"
SRC_DIR="$VENDOR_DIR/src"
BUILD_DIR="$VENDOR_DIR/build-ios"
LIB_DIR="$VENDOR_DIR/lib"
INC_DIR="$VENDOR_DIR/include"

echo "[Velox] Preparing GoPro GPR SDK for iOS arm64..."

mkdir -p "$VENDOR_DIR" "$LIB_DIR" "$INC_DIR"

if [ ! -d "$SRC_DIR/.git" ]; then
  rm -rf "$SRC_DIR"
  git clone --depth 1 https://github.com/gopro/gpr.git "$SRC_DIR"
fi

# Patch 1: Xcode removed libstdc++; switch xmp_core to libc++
XMP_CMAKE="$SRC_DIR/source/lib/xmp_core/CMakeLists.txt"
if [ -f "$XMP_CMAKE" ]; then
  sed -i.bak 's/libstdc++/libc++/g' "$XMP_CMAKE"
fi

# Patch 2: Avoid float_t redefinition against Apple SDK <math.h>
GPR_PLATFORM="$SRC_DIR/source/lib/common/public/gpr_platform.h"
if [ -f "$GPR_PLATFORM" ] && ! grep -q "VELOX_APPLE_FLOAT_T_PATCH" "$GPR_PLATFORM"; then
  python3 - "$GPR_PLATFORM" << 'PY'
import sys
path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    text = f.read()
target = "typedef float float_t;"
replacement = """/* VELOX_APPLE_FLOAT_T_PATCH */
#if defined(__APPLE__)
#include <math.h>
#else
typedef float float_t;
#endif"""
if target in text:
    text = text.replace(target, replacement, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
PY
fi

IOS_SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "[Velox] Using iOS SDK: $IOS_SDK_PATH"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

cmake -S "$SRC_DIR" -B "$BUILD_DIR" \
  -G "Unix Makefiles" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="$IOS_SDK_PATH" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
  -DCMAKE_CXX_STANDARD=14 \
  -DCMAKE_C_FLAGS="-std=c99 -Wno-everything" \
  -DCMAKE_CXX_FLAGS="-std=c++14 -stdlib=libc++ -Wno-everything"

# gpr_sdk is compiled with GPR_WRITING=1 and GPR_JPEG_AVAILABLE=1, so gpr.cpp
# references vc5_encoder and tiny_jpeg even though Velox only decodes.
TARGETS=(
  gpr_sdk
  common
  vc5_common
  vc5_decoder
  vc5_encoder
  tiny_jpeg
  dng_sdk
  xmp_core
  expat_lib
  md5_lib
)

cmake --build "$BUILD_DIR" --target "${TARGETS[@]}" -j "$(sysctl -n hw.ncpu || echo 4)"

ARCHIVES=()
for t in "${TARGETS[@]}"; do
  FOUND="$(find "$BUILD_DIR" -name "lib${t}.a" | head -n 1 || true)"
  if [ -z "$FOUND" ]; then
    echo "[Velox] ERROR: Missing static library lib${t}.a"
    exit 1
  fi
  ARCHIVES+=("$FOUND")
done

libtool -static -o "$LIB_DIR/libgpr_ios.a" "${ARCHIVES[@]}"

cp -R "$SRC_DIR/source/lib/gpr_sdk/public/"* "$INC_DIR/"
cp -R "$SRC_DIR/source/lib/common/public/"* "$INC_DIR/"

cat > "$VENDOR_DIR/gpr.xcconfig" << 'EOF'
HEADER_SEARCH_PATHS = $(inherited) $(SRCROOT)/Vendor/GPR/include
LIBRARY_SEARCH_PATHS = $(inherited) $(SRCROOT)/Vendor/GPR/lib
OTHER_LDFLAGS = $(inherited) -lc++ -lz -lgpr_ios
EOF

echo "[Velox] Built $LIB_DIR/libgpr_ios.a successfully."
