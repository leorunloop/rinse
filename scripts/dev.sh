#!/usr/bin/env bash
# 本地检查：格式、clippy、测试、依赖准入、规范检查。与 .github/workflows/ci.yml 是同一组命令。
# 需要 cargo-deny 与 cbindgen：cargo install cargo-deny cbindgen --locked
# 用法：scripts/dev.sh
set -euo pipefail

cd "$(dirname "$0")/.."

run() {
    echo "== $* =="
    "$@"
}

run cargo fmt --all -- --check
run cargo clippy --workspace --all-targets -- -D warnings
run cargo test --workspace
run cargo deny check
run scripts/check-standards.sh

echo "全部通过。"
