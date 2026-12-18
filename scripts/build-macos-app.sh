#!/usr/bin/env bash
# 构建 macOS 桌面端：Rust 静态库 + SwiftPM 包 → Rinse.app（ad-hoc 签名，可直接跑）。
#
# 用法：scripts/build-macos-app.sh [--run]
#   --run  构建完立刻用 open 启动
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
PACKAGE="$ROOT/apps/macos"
APP="$PACKAGE/build/Rinse.app"

# 确认 App 里的 Rust 代码来自 release 的静态库，依据是链接器写出的 link map。
#
# debug 与 release 两份静态库可以同时存在于 target/ 下；链接命令引用了哪一份都不会报错，
# 引用错了只会得到一个内核没有优化的 App。所以这一项不能只看「构建成功」。
ensure_release_rust_library() {
    local link_map="$1" rust_objects
    # link map 里夹着符号名，不保证是合法的 UTF-8：按字节、当文本处理。
    rust_objects="$(LC_ALL=C grep -a -F 'librinse_ffi.a(' "$link_map" || true)"
    if [[ -z "$rust_objects" ]]; then
        echo "link map 里没有来自 librinse_ffi.a 的目标文件：$link_map" >&2
        return 1
    fi
    if LC_ALL=C grep -q -v -F '/release/librinse_ffi.a(' <<<"$rust_objects"; then
        echo "App 链接到了不是 release 的 Rust 静态库，见 $link_map" >&2
        return 1
    fi
}

# 优先取环境变量 RINSE_VERSION，其次取最新 Git tag，兜底 Info.plist 里的版本。
resolve_app_version() {
    if [[ -n "${RINSE_VERSION:-}" ]]; then
        printf '%s\n' "${RINSE_VERSION#v}"
        return
    fi
    local tag
    tag="$(git describe --tags --abbrev=0 2>/dev/null || true)"
    if [[ -n "$tag" ]]; then
        printf '%s\n' "${tag#v}"
        return
    fi
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PACKAGE/Resources/Info.plist"
}

echo "== 1/4 构建 Rust FFI 静态库（release）=="
# Package.swift 的 release 配置链接的就是这份产物，所以必须先于 swift build。
cargo build --release -p rinse-ffi
cargo build --release -p rinsed

echo "== 2/4 构建 SwiftPM 包（release）=="
BIN_DIR="$(swift build --package-path "$PACKAGE" --configuration release --show-bin-path)"
LINK_MAP="$BIN_DIR/Rinse.linkmap"
swift build --package-path "$PACKAGE" --configuration release --product Rinse \
    -Xlinker -map -Xlinker "$LINK_MAP"
ensure_release_rust_library "$LINK_MAP"

echo "== 3/4 组装 bundle =="
# 每次从头组装：上一次构建留下的文件不会混进这一次的产物。
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Rinse" "$APP/Contents/MacOS/Rinse"
cp "target/release/rinsed" "$APP/Contents/MacOS/rinsed"
chmod +x "$APP/Contents/MacOS/rinsed"
cp "$PACKAGE/Resources/Info.plist" "$APP/Contents/Info.plist"
APP_VERSION="$(resolve_app_version)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "$APP/Contents/Info.plist"
cp "$PACKAGE/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "== 4/4 ad-hoc 签名 =="
# 没有 Developer ID 证书时用 ad-hoc 签名，本机运行足够（分发需要 M4 的正式签名与公证）。
codesign --force --sign - "$APP/Contents/MacOS/rinsed"
codesign --force --sign - "$APP"

echo
echo "完成：$APP"
echo "启动：open \"$APP\""

if [[ "${1:-}" == "--run" ]]; then
    open "$APP"
fi
