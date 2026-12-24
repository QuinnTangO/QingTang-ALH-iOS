#!/usr/bin/env bash
# 拉取 ncnn 20261020（Vulkan/Metal 加速）与 MoltenVK 静态库，以及 C++ 第三方许可证文本。
# 产物放 ios/Vendor/（不入 git），布局与 Package.swift 中的链接路径一一对应。
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR="$REPO_ROOT/ios/Vendor"
TMP="${TMPDIR:-/tmp}/alh-vendor-cache"
mkdir -p "$TMP"

NCNN_ZIP="$TMP/ncnn-20261020-apple-vulkan.zip"
MVK_TAR="$TMP/MoltenVK-all.tar"

NCNN_SHA="90a0d963d352404942b92e079b830031e688bdf0f8065f61ca3502e75e9d0392"
MVK_SHA="562a15a29bc358446a56a4091c5f7e08f604184187c1d34f712148b61ef17276"

download_verified() {
  local url="$1" out="$2" sha="$3"
  if [ -f "$out" ]; then
    local have
    have="$(shasum -a 256 "$out" | awk '{print $1}')"
    [ "$have" = "$sha" ] && return 0
  fi
  echo "下载 $(basename "$out") ..."
  curl -fL --retry 3 -o "$out.part" "$url"
  local got
  got="$(shasum -a 256 "$out.part" | awk '{print $1}')"
  if [ "$got" != "$sha" ]; then
    echo "下载包 SHA256 不匹配：期望 $sha 实得 $got" >&2
    exit 1
  fi
  mv "$out.part" "$out"
}

if [ ! -f "$VENDOR/lib/ios/libncnn.a" ] || [ ! -f "$VENDOR/lib/mac/libncnn.a" ] || [ ! -f "$VENDOR/lib/ios/libMoltenVK.a" ] || [ ! -f "$VENDOR/lib/mac/libMoltenVK.a" ]; then
  download_verified "https://github.com/Tencent/ncnn/releases/download/20261020/ncnn-20261020-apple-vulkan.zip" "$NCNN_ZIP" "$NCNN_SHA"
  download_verified "https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-all.tar" "$MVK_TAR" "$MVK_SHA"

  EX="$TMP/extracted"
  rm -rf "$EX" && mkdir -p "$EX/ncnn" "$EX/mvk"
  unzip -q "$NCNN_ZIP" -d "$EX/ncnn"
  tar -xf "$MVK_TAR" -C "$EX/mvk"

  NCF="$EX/ncnn/ncnn.xcframework"
  MVKF="$EX/mvk/MoltenVK/MoltenVK/static/MoltenVK.xcframework"
  OPENMP_F="$EX/ncnn/openmp.xcframework"
  GLSL_F="$EX/ncnn/glslang.xcframework"

  mkdir -p "$VENDOR/lib/ios" "$VENDOR/lib/mac" "$VENDOR/include"
  # iOS device (arm64)
  cp "$NCF/ios-arm64/ncnn.framework/ncnn" "$VENDOR/lib/ios/libncnn.a"
  cp "$OPENMP_F/ios-arm64/openmp.framework/openmp" "$VENDOR/lib/ios/libopenmp.a"
  cp "$GLSL_F/ios-arm64/glslang.framework/glslang" "$VENDOR/lib/ios/libglslang.a"
  cp "$MVKF/ios-arm64/libMoltenVK.a" "$VENDOR/lib/ios/libMoltenVK.a"

  # macOS (arm64 + x86_64 universal static archives)
  cp "$NCF/macos-arm64_x86_64/ncnn.framework/ncnn" "$VENDOR/lib/mac/libncnn.a"
  cp "$OPENMP_F/macos-arm64_x86_64/openmp.framework/openmp" "$VENDOR/lib/mac/libopenmp.a"
  cp "$GLSL_F/macos-arm64_x86_64/glslang.framework/glslang" "$VENDOR/lib/mac/libglslang.a"
  cp "$MVKF/macos-arm64_x86_64/libMoltenVK.a" "$VENDOR/lib/mac/libMoltenVK.a"

  # headers
  cp -R "$NCF/ios-arm64/ncnn.framework/Headers/"* "$VENDOR/include/"
  cp -R "$OPENMP_F/ios-arm64/openmp.framework/Headers/"* "$VENDOR/include/"
  cp -R "$EX/mvk/MoltenVK/MoltenVK/include/"* "$VENDOR/include/"

fi

# 许可证文本（不依赖解压包内是否附带 LICENSE 文件，直接放仓库 LICENSES 中入库维护）
echo "原生依赖就绪：$VENDOR"
ls -lh "$VENDOR/lib/ios" "$VENDOR/lib/mac"
