#!/usr/bin/env bash
# 本地检查：与 .github/workflows/ci.yml 的 `check` job 是同一组命令、同一顺序。
# 依次是：格式、clippy、测试、依赖准入、规范检查、桌面端测试、桌面端包构建。
#
# 最后一步（build-macos-app.sh）不是在重复上一步：测试跑的是 debug 配置，
# 这一步确认 release 配置也能编译、链接并组装成 .app。
#
# 需要 cargo-deny 与 cbindgen：cargo install cargo-deny cbindgen --locked
# 用法：scripts/dev.sh
set -euo pipefail

cd "$(dirname "$0")/.."

run() {
    echo "== $* =="
    "$@"
}

# 顺序与 ci.yml 的 steps 一致，加步骤时两边一起改。
run cargo fmt --all -- --check
run cargo clippy --workspace --all-targets -- -D warnings
run cargo test --workspace
run cargo deny check
run scripts/check-standards.sh
run scripts/test-macos-app.sh
run scripts/build-macos-app.sh

echo "全部通过。"
