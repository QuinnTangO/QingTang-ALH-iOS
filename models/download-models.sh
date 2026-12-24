#!/bin/sh
# 下载与 Android 1.1.0 完全同源的 ncnn 超分 / RIFE 模型权重，并按 SHA256SUMS 校验。
# 权重来自上游开源仓库 AlLHHH/ALH-Pro-Mobile（固定 commit），不入本仓库 git。
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
COMMIT="87ffb29b283654d75426374f5ff3ccbe9f964ae0"
BASE="https://raw.githubusercontent.com/AlLHHH/ALH-Pro-Mobile/${COMMIT}/ALHProMobile/Assets/models"

cd "$SCRIPT_DIR"
shasum -a 256 -c SHA256SUMS >/dev/null 2>&1 && {
    echo "模型已全部就绪且 SHA256 校验通过"
    exit 0
}

mkdir -p ncnn/upx ncnn/video

# 逐行读取 SHA256SUMS（路径形如 ncnn/upx/xxx.param）
while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    expected="${line%% *}"
    rel="${line#*  }"
    rel_in_upx="${rel#ncnn/}"
    dest="$rel"
    if [ -f "$dest" ]; then
        actual="$(shasum -a 256 "$dest" | awk '{print $1}')"
        if [ "$actual" = "$expected" ]; then
            continue
        fi
    fi
    echo "下载 $rel_in_upx ..."
    tmp="${dest}.part"
    rm -f "$tmp"
    if ! curl -fL --retry 3 --connect-timeout 20 -o "$tmp" "$BASE/$rel_in_upx"; then
        echo "raw 下载失败，尝试备用地址…" >&2
        curl -fL --retry 3 --connect-timeout 20 -o "$tmp" "https://github.com/AlLHHH/ALH-Pro-Mobile/raw/${COMMIT}/ALHProMobile/Assets/models/$rel_in_upx"
    fi
    actual="$(shasum -a 256 "$tmp" | awk '{print $1}')"
    if [ "$actual" != "$expected" ]; then
        echo "SHA256 不匹配：$rel 期望 $expected 实得 $actual" >&2
        rm -f "$tmp"
        exit 1
    fi
    mv "$tmp" "$dest"
done < SHA256SUMS

shasum -a 256 -c SHA256SUMS
echo "全部模型下载并校验完成"
