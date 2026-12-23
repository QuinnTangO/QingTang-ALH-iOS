#!/bin/sh
# 下载 general-x4v3 (dn=0.5 默认预设) mlpackage 并按 SHA256SUMS 校验
set -e
BASE="https://huggingface.co/BitesBytesLab/RealESRGAN-General-x4v3-CoreML/resolve/160fa0ade56631568e0e13511d98e0053e8ab8a9"
PKG="realesr-general-x4v3/realesr_general_x4v3_dni05_256_fp16.mlpackage"
mkdir -p "$PKG/Data/com.apple.CoreML/weights"
curl -L -o "$PKG/Manifest.json" "$BASE/mlpackage/realesr_general_x4v3_dni05_256_fp16.mlpackage/Manifest.json"
curl -L -o "$PKG/Data/com.apple.CoreML/model.mlmodel" "$BASE/mlpackage/realesr_general_x4v3_dni05_256_fp16.mlpackage/Data/com.apple.CoreML/model.mlmodel"
curl -L -o "$PKG/Data/com.apple.CoreML/weights/weight.bin" "$BASE/mlpackage/realesr_general_x4v3_dni05_256_fp16.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
echo "4391bfe9a533849ac5d558633a25210d94b630c0d2dae5552b35f1ba47feca5e  $PKG/Data/com.apple.CoreML/weights/weight.bin" | shasum -a 256 -c -
echo "974358c4c054d6a16707d55364054604a34261daad0cdf2c8240559900a24024  $PKG/Data/com.apple.CoreML/model.mlmodel" | shasum -a 256 -c -
