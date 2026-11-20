#!/usr/bin/env bash
# 本地检查：格式化、clippy、测试。与 .github/workflows/ci.yml 是同一组命令。
# 用法：scripts/dev.sh
set -euo pipefail

cd "$(dirname "$0")/.."

echo "== cargo fmt --all -- --check =="
cargo fmt --all -- --check

echo "== cargo clippy --workspace --all-targets -- -D warnings =="
cargo clippy --workspace --all-targets -- -D warnings

echo "== cargo test --workspace =="
cargo test --workspace

echo "全部通过。"
