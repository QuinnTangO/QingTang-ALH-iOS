#!/usr/bin/env bash
# 独立编译并运行某模块的单测 driver（只编译 ALHCore/ALHPixel 依赖 + 被测模块目录 + 测试目录）。
# 用法：scripts/module-test.sh <ModuleName> <ModuleSourceDir> <TestDirWithMainSwift>
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS="$REPO/ios"
MOD="$1"; DIR="$2"; TDIR="$3"
B="/tmp/alh-mod-$MOD-build"
rm -rf "$B" && mkdir -p "$B/mod" "$B/include"

SWIFT_FLAGS=(-swift-version 5 -target arm64-apple-macosx14.0 -O -D DEBUG)
# 1) ALHCore
xcrun swiftc "${SWIFT_FLAGS[@]}" -parse-as-library -module-name ALHCore -emit-module -emit-library -static \
  "$IOS/Packages/Core/"*.swift -emit-module-path "$B/mod/ALHCore.swiftmodule" -o "$B/libALHCore.a"
# 2) ALHPixel (depends ALHCore)
xcrun swiftc "${SWIFT_FLAGS[@]}" -parse-as-library -module-name ALHPixel -I "$B/mod" -emit-module -emit-library -static \
  "$IOS/Packages/Pixel/"*.swift -emit-module-path "$B/mod/ALHPixel.swiftmodule" -o "$B/libALHPixel.a"
# 3) CAlhBridge module map（仅引用时用）
USE_BRIDGE=0
if grep -q 'import CAlhBridge' "$DIR"/*.swift "$TDIR"/*.swift 2>/dev/null; then USE_BRIDGE=1; fi
CARGS=()
if [ "$USE_BRIDGE" = "1" ]; then
  cp "$IOS/Vendor/cmodule/"* "$B/include/"
  CARGS+=(-I "$B/include" -I "$IOS/Vendor/include" -I "$IOS/Vendor/include/ncnn")
fi
# 4) Module under test
MOD_LIB_NAME="lib$MOD.a"
xcrun swiftc "${SWIFT_FLAGS[@]}" "${CARGS[@]}" -parse-as-library -module-name "$MOD" -I "$B/mod" -emit-module -emit-library -static \
  "$DIR"/*.swift -emit-module-path "$B/mod/$MOD.swiftmodule" -o "$B/$MOD_LIB_NAME"
# 5) Driver main.swift (top-level test code)
LINK=(-L "$B" -l"$MOD" -lALHPixel -lALHCore)
if [ "$USE_BRIDGE" = "1" ]; then
  LINK+=("$IOS/Vendor/lib/mac/libCAlhBridge.a" "$IOS/Vendor/lib/mac/libncnn.a" "$IOS/Vendor/lib/mac/libglslang.a" "$IOS/Vendor/lib/mac/libopenmp.a" "$IOS/Vendor/lib/mac/libMoltenVK.a" -framework Metal -framework IOSurface -lc++ -L"$IOS/Vendor/mac-dylib" -lvulkan.1 -Xlinker -rpath -Xlinker "$IOS/Vendor/mac-dylib" -framework AppKit -framework QuartzCore -framework IOSurface)
fi
LINK+=(-framework Foundation -framework CoreGraphics -framework Accelerate -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework QuartzCore -framework ImageIO -framework UniformTypeIdentifiers -framework UserNotifications)
xcrun swiftc "${SWIFT_FLAGS[@]}" "${CARGS[@]}" -I "$B/mod" -module-name "${MOD}Driver" "$TDIR/"*.swift -o "$B/run" "${LINK[@]}"
DYLD_LIBRARY_PATH="$IOS/Vendor/mac-dylib${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" "$B/run"
