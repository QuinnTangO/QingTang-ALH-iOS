#!/usr/bin/env bash
# 对指定的 Swift UI 文件做 iOS SDK typecheck（使用预构建的 .swiftmodule，避免并行改 .xcodeproj 冲突）。
# 用法：scripts/uicheck.sh file1.swift [file2.swift ...]
set -euo pipefail
IOS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../ios" && pwd)"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
SM_DIR="/tmp/alh-uibase/Build/Products/Release-iphoneos"
if [ ! -d "$SM_DIR" ]; then
  SM_DIR="$(dirname "$(find /tmp/alh-uibase -name 'ALHCore.swiftmodule' | head -1)")"
fi
echo "Using modules from $SM_DIR"
xcrun swiftc -typecheck -swift-version 5 -target arm64-apple-ios18.0 -sdk "$SDK" \
  -I "$SM_DIR" -I /tmp/alh-clangmod \
  "$@"
echo "iOS UI typecheck passed for $# file(s)"
