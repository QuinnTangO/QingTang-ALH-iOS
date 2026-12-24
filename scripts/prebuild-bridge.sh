#!/usr/bin/env bash
# 预编译 CAlhBridge 为独立静态库（供并行模块单测脚本链接，避免整包并发编译互相影响）。
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS="$REPO/ios"
SRC="$IOS/Sources/CAlhBridge"
V="$IOS/Vendor"
build_one() {
  local sdk="$1" plat="$2" minver="$3"
  local build="$IOS/Vendor/obj-$plat"
  rm -rf "$build" && mkdir -p "$build"
  local sysroot
  sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  local flags=(-isysroot "$sysroot" -arch arm64 -O2 -fPIC "-D${minver%%=*}=${minver#*=}")
  local cflags=(-std=c11 "${flags[@]}" "-D$minver")
  local cxxflags=(-std=c++17 -fno-rtti "${flags[@]}" "-D$minver" -DALH_EMBEDDED=1 -I"$SRC/include" -I"$SRC" -I"$V/include" -I"$V/include/ncnn" -w)
  ( cd "$build"
    xcrun clang "${cflags[@]}" -c "$SRC/rife_warp_core.c" -o rife_warp_core.o
    for f in "$SRC"/*.cpp; do
      base="$(basename "$f" .cpp)"
      xcrun clang++ "${cxxflags[@]}" -c "$f" -o "$base.o"
    done
    libtool -static -o "libCAlhBridge.a" *.o
  )
  cp "$build/libCAlhBridge.a" "$V/lib/$plat/libCAlhBridge.a"
}
build_one iphoneos ios IPHONEOS_DEPLOYMENT_TARGET=18.0
build_one macosx mac MACOSX_DEPLOYMENT_TARGET=14.0
echo "prebuilt libCAlhBridge.a for ios & mac"
