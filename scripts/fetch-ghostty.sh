#!/bin/bash
# 下载终端内核 libghostty-vt 的官方 XCFramework（Ghostty，MIT 许可），放到 Vendor/，校验哈希。
# 和 T3 Code 用的是同一个版本。二进制十几 MB，不进仓库，CI 编译前现下。
set -euo pipefail

VERSION=1.0.2
SHA256=15477209ce86ad1c944f217e925c84acf796ecc51aba7a935aaa1a7769890bd6
DEST="Vendor/ghostty-vt.xcframework"

if [ -f "$DEST/.version" ] && [ "$(cat "$DEST/.version")" = "$VERSION" ]; then
  echo "libghostty-vt $VERSION 已就位"
  exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/ghostty.zip" \
  "https://release.files.ghostty.org/libghostty-vt/${VERSION}/ghostty-vt-${VERSION}.xcframework.zip"
echo "$SHA256  $tmp/ghostty.zip" | shasum -a 256 -c -
unzip -q "$tmp/ghostty.zip" 'ghostty-vt.xcframework/*' -d "$tmp"
rm -rf "$DEST"
mkdir -p Vendor
mv "$tmp/ghostty-vt.xcframework" "$DEST"
echo "$VERSION" > "$DEST/.version"
echo "已下载 libghostty-vt $VERSION"
