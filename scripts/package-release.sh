#!/usr/bin/env bash
# 本地与 CI 共用的开源发版打包脚本：构建 Rinse.app（含内嵌 rinsed），
# 写入版本号、重新 ad-hoc 签名并产出 .zip、.dmg 与 checksums.txt。
#
# 用法：scripts/package-release.sh <version> [build_number]
#   例如：scripts/package-release.sh 0.1.13
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/apps/macos/build/Rinse.app"
OUT_DIR="$ROOT/dist"

TAG="${1:-}"
if [[ -z "$TAG" ]]; then
    echo "用法：scripts/package-release.sh <tag> [build_number]" >&2
    exit 1
fi
VERSION="${TAG#v}"
BUILD_NUMBER="${2:-1}"
ARCH="$(uname -m)"

echo "== 1/4 构建 Rinse.app 与内嵌 rinsed =="
scripts/build-macos-app.sh

echo "== 2/4 写入版本号 (${VERSION} / ${BUILD_NUMBER}) 并重新签名 =="
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP/Contents/MacOS/rinsed"
codesign --force --sign - "$APP"

echo "== 3/4 校验应用包完整性 =="
codesign --verify --deep --strict --verbose=2 "$APP"
test -x "$APP/Contents/MacOS/rinsed"
lipo -archs "$APP/Contents/MacOS/Rinse"
lipo -archs "$APP/Contents/MacOS/rinsed"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"

echo "== 4/4 生成 .zip、.dmg 与 checksums.txt =="
mkdir -p "$OUT_DIR"
ZIP_NAME="Rinse-${TAG}-macos-${ARCH}.zip"
DMG_NAME="Rinse-${TAG}-macos-${ARCH}.dmg"
rm -f "$OUT_DIR/$ZIP_NAME" "$OUT_DIR/$DMG_NAME" "$OUT_DIR/checksums.txt"

ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT_DIR/$ZIP_NAME"

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$APP" "$STAGING/Rinse.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create \
    -volname "Rinse ${TAG}" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    "$OUT_DIR/$DMG_NAME" >/dev/null

(
    cd "$OUT_DIR"
    shasum --algorithm 256 "$ZIP_NAME" "$DMG_NAME" > checksums.txt
)

echo
echo "打包完成："
ls -lh "$OUT_DIR/$ZIP_NAME" "$OUT_DIR/$DMG_NAME" "$OUT_DIR/checksums.txt"
cat "$OUT_DIR/checksums.txt"
