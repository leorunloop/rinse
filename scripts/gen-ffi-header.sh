#!/usr/bin/env bash
# 从 crates/rinse-ffi/src/lib.rs 生成 C 头文件 include/rinse.h。
#
# 用法：
#   scripts/gen-ffi-header.sh          重新生成
#   scripts/gen-ffi-header.sh --check  只检查头文件是否与源码一致（CI 用），不一致退出码 1
#
# 需要 cbindgen：cargo install cbindgen --locked
set -euo pipefail

cd "$(dirname "$0")/../crates/rinse-ffi"

if ! command -v cbindgen >/dev/null 2>&1; then
    echo "未找到 cbindgen：cargo install cbindgen --locked" >&2
    exit 1
fi

if [[ "${1:-}" == "--check" ]]; then
    if ! cbindgen --quiet --config cbindgen.toml --verify --output include/rinse.h; then
        echo "include/rinse.h 与 src/lib.rs 不一致：请运行 scripts/gen-ffi-header.sh 并提交结果" >&2
        exit 1
    fi
else
    cbindgen --quiet --config cbindgen.toml --output include/rinse.h
fi
