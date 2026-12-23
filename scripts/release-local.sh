#!/usr/bin/env bash
# 本地构建未签名 IPA → 校验 → 直接发布到 GitHub Release。
# 用法：
#   scripts/release-local.sh 0.2.1
#   scripts/release-local.sh 0.2.1 --notes-file /tmp/notes.md
#   scripts/release-local.sh 0.2.1 --no-tag      # tag 已存在，只重打包上传
#
# 本机无签名证书（security find-identity 为 0），产物固定为未签名 IPA，
# 安装需自行重签（Sideloadly / AltStore / 开发者证书）。
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

VERSION=""
NOTES_FILE=""
CREATE_TAG=1
while [ $# -gt 0 ]; do
  case "$1" in
    --notes-file) NOTES_FILE="${2:-}"; shift 2 ;;
    --no-tag) CREATE_TAG=0; shift ;;
    -h|--help) sed -n '2,10p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) VERSION="$1"; shift ;;
  esac
done

if [ -z "$VERSION" ]; then
  echo "用法：scripts/release-local.sh <版本号，如 0.2.1> [--notes-file 路径] [--no-tag]" >&2
  exit 1
fi
VERSION="${VERSION#v}"
TAG="v${VERSION}"
APP_NAME="QingTang-ALH-iOS"
SCHEME="QingTangALH"
PROJECT="QingTang-ALH-iOS.xcodeproj"
IPA_NAME="${APP_NAME}-unsigned.ipa"

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

step "0/6 环境检查"
command -v xcodegen >/dev/null || { echo "缺 xcodegen：brew install xcodegen" >&2; exit 1; }
command -v gh >/dev/null || { echo "缺 gh：brew install gh" >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh 未登录：gh auth login" >&2; exit 1; }
if [ -n "$(git status --porcelain)" ]; then
  echo "工作区有未提交改动，先提交或 stash 再发版：" >&2
  git status --short >&2
  exit 1
fi

step "1/6 模型二进制"
if [ ! -f "models/realesr-general-x4v3/realesr_general_x4v3_dni05_256_fp16.mlpackage/Manifest.json" ]; then
  echo "模型缺失，按 SHA256SUMS 下载校验…"
  ( cd models && sh download-model.sh )
else
  echo "模型已存在，跳过下载"
fi

step "2/6 生成工程并构建 Release"
cd ios
rm -rf "$PROJECT"
xcodegen generate
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath build \
  MARKETING_VERSION="$VERSION" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
APP_PATH="build/Build/Products/Release-iphoneos/${APP_NAME}.app"
[ -d "$APP_PATH" ] || { echo "构建产物不存在：$APP_PATH" >&2; exit 1; }

step "3/6 打包未签名 IPA"
rm -rf build/ipa-staging
mkdir -p build/ipa-staging/Payload
cp -R "$APP_PATH" build/ipa-staging/Payload/
( cd build/ipa-staging && zip -qry "../${IPA_NAME}" Payload )
IPA_PATH="$(pwd)/build/${IPA_NAME}"
unzip -tq "$IPA_PATH" >/dev/null || { echo "IPA 完整性校验失败" >&2; exit 1; }
SHA="$(shasum -a 256 "$IPA_PATH" | awk '{print $1}')"
SIZE="$(stat -f%z "$IPA_PATH")"
echo "IPA: $IPA_PATH"
echo "大小: $SIZE 字节"
echo "SHA256: $SHA"
plutil -p "$APP_PATH/Info.plist" | grep -E 'CFBundleShortVersionString|CFBundleVersion|CFBundleIdentifier|CFBundleDisplayName'

step "4/6 准备 tag $TAG"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "tag 已存在（$(git rev-parse --short "refs/tags/$TAG")），跳过创建"
elif [ "$CREATE_TAG" = "1" ]; then
  git tag -a "$TAG" -m "青棠 ALH iOS $TAG"
  git push origin "$TAG"
else
  echo "指定了 --no-tag 但 tag $TAG 不存在" >&2
  exit 1
fi

step "5/6 上传到 GitHub Release"
TITLE="青棠 ALH iOS $TAG"
if [ -n "$NOTES_FILE" ]; then
  NOTES_ARGS=(--notes-file "$NOTES_FILE")
else
  NOTES_ARGS=(--notes "本地构建的未签名 IPA。commit $(git rev-parse --short HEAD)"$'\n\n'"SHA256: \`$SHA\`")
fi
if gh release view "$TAG" >/dev/null 2>&1; then
  echo "Release 已存在，覆盖同名附件"
  gh release upload "$TAG" "$IPA_PATH" --clobber
else
  gh release create "$TAG" "$IPA_PATH" --title "$TITLE" --verify-tag "${NOTES_ARGS[@]}"
fi

step "6/6 回验发布产物"
TMP_DIR="$(mktemp -d)"
gh release download "$TAG" --pattern '*.ipa' --dir "$TMP_DIR" --clobber
REMOTE_SHA="$(shasum -a 256 "$TMP_DIR/${IPA_NAME}" | awk '{print $1}')"
rm -rf "$TMP_DIR"
if [ "$REMOTE_SHA" != "$SHA" ]; then
  echo "线上 SHA256 不一致！本地 $SHA / 线上 $REMOTE_SHA" >&2
  exit 1
fi
echo "线上校验一致：$REMOTE_SHA"
echo
echo "发布完成：$(gh release view "$TAG" --json url -q .url)"
