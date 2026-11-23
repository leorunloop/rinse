#!/usr/bin/env bash
# 构建 macOS 桌面端：Rust 静态库 + SwiftUI 壳 → Rinse.app（ad-hoc 签名，可直接跑）。
#
# 用法：scripts/build-macos-app.sh [--run]
#   --run  构建完立刻用 open 启动
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/apps/macos/build/Rinse.app"
SOURCES="$ROOT/apps/macos/Sources"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macos14.0"

# 所有构建中间产物都留在仓库内（.gitignore 已覆盖），不写 ~/Library/Caches。
BUILD_ROOT="$ROOT/.build"
mkdir -p "$BUILD_ROOT/clang-modules" "$BUILD_ROOT/tmp"
export TMPDIR="$BUILD_ROOT/tmp"

echo "== 1/4 构建 Rust FFI 静态库（release）=="
cargo build --release -p rinse-ffi

echo "== 2/4 编译 SwiftUI 壳（${TARGET}）=="
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# 直接链接静态库 .a，不用 `-L ... -lrinse_ffi`：target/release 下同时有 cdylib 产物，
# `-l` 会优先选 .dylib——它的 install_name 是构建目录绝对路径（不自包含），
# 而且本机 ld-27106 解析该 dylib 时报 "mis-aligned LINKEDIT string pool"。
# .app 按设计静态链接，见 apps/macos/README.md。
# `-disable-sandbox`：Swift 宏（`@State` / `@Environment` 等）在编译期要拉起
# swift-plugin-server，而本机构建已经在 DSH 的沙箱里，插件服务器再套一层
# sandbox-exec 会直接失败（"sandbox_apply: Operation not permitted"），
# 表现为 "SwiftUIMacros.StateMacro could not be found / malformed response"。
# 关掉编译器自己的插件沙箱即可；构建输入都是仓库内源码，风险可控。
# shellcheck disable=SC2046
swiftc -O -parse-as-library -disable-sandbox \
    -target "$TARGET" \
    -import-objc-header "$ROOT/apps/macos/Bridging.h" \
    -Xcc -fmodules-cache-path="$BUILD_ROOT/clang-modules" \
    $(find "$SOURCES" -name '*.swift' | sort) \
    "$ROOT/target/release/librinse_ffi.a" \
    -o "$APP/Contents/MacOS/Rinse"

echo "== 3/4 组装 bundle =="
cp "$ROOT/apps/macos/Resources/Info.plist" "$APP/Contents/Info.plist"

echo "== 4/4 ad-hoc 签名 =="
# 没有 Developer ID 证书时用 ad-hoc 签名，本机运行足够（分发需要 M4 的正式签名与公证）。
codesign --force --sign - "$APP" 2>&1 | tail -2

echo
echo "完成：$APP"
echo "启动：open \"$APP\""

if [[ "${1:-}" == "--run" ]]; then
    open "$APP"
fi
