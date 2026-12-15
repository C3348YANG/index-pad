#!/usr/bin/env bash
# 在 macOS 上构建未签名 IPA（产物可用于爱思助手 / Sideloadly 自签安装）
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：iOS 应用只能在 macOS 上编译（需要 Xcode 的 iOS SDK）。" >&2
  echo "      没有 Mac 的话，请用仓库里的 .github/workflows/build-ios.yml 走 GitHub Actions 云构建。" >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "错误：未找到 xcodebuild，请先安装 Xcode。" >&2
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "未找到 XcodeGen，正在尝试通过 Homebrew 安装……"
  brew install xcodegen
fi

echo "==> 生成 Xcode 工程"
xcodegen generate

echo "==> 编译（Release / 未签名）"
xcodebuild \
  -project IndexPad.xcodeproj \
  -scheme IndexPad \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP="build/Build/Products/Release-iphoneos/Index.app"
if [[ ! -d "$APP" ]]; then
  echo "错误：未找到编译产物 $APP" >&2
  exit 1
fi

echo "==> 打包 IPA"
rm -rf Payload IndexPad-unsigned.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry IndexPad-unsigned.ipa Payload
rm -rf Payload

echo
echo "完成：$(pwd)/IndexPad-unsigned.ipa"
echo "下一步：用爱思助手「IPA 签名」或 Sideloadly 自签后安装到 iPad。"
