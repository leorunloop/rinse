#!/usr/bin/env bash
# 跑桌面端的测试：契约解码、界面状态、给人看的写法，以及经由真实 C ABI 的桥接。
#
# 用法：scripts/test-macos-app.sh [传给 swift test 的参数…]
#   例：scripts/test-macos-app.sh --filter AppModelScanTests
set -euo pipefail

cd "$(dirname "$0")/.."

echo "== 1/2 构建 Rust FFI 静态库（debug）=="
# Package.swift 的 debug 配置链接的就是这份产物，所以必须先于 swift test。
cargo build -p rinse-ffi

echo "== 2/2 swift test =="
swift test --package-path apps/macos "$@"
