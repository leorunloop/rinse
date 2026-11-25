#!/usr/bin/env bash
# 规范检查：编译器与 clippy 管不到、但能机检的那部分工程规范。
# 每条检查对应 docs/engineering-standards.md 里的一条规则；违规逐条列出，最后以退出码 1 结束。
#
# 用法：scripts/check-standards.sh
set -uo pipefail

cd "$(dirname "$0")/.."

violations=0

# 报告一条违规：规则名 + 说明。
fail() {
    printf '✗ [%s] %s\n' "$1" "$2"
    violations=$((violations + 1))
}

# 受检的源码文件：git 已跟踪 + 未跟踪但未被忽略的。
source_files() {
    git ls-files --cached --others --exclude-standard -- \
        '*.rs' '*.swift' '*.sh' '*.py' '*.c' '*.h'
}

# ── 规模：单个源码文件不超过 500 行 ─────────────────────────────────────────
MAX_FILE_LINES=500
while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    lines=$(wc -l <"$file")
    if ((lines > MAX_FILE_LINES)); then
        fail "文件规模" "$file 有 $lines 行，上限 $MAX_FILE_LINES"
    fi
done < <(source_files)

# ── 只读：产品代码里不得出现写盘、删除、起子进程的 API ─────────────────────
# rinse-testkit 是测试夹具，它的职责就是在临时目录里造文件，不在此列。
WRITE_APIS='fs::write|fs::remove_|fs::rename|fs::copy|fs::create_dir|File::create|OpenOptions|Command::new|set_permissions'
while IFS= read -r hit; do
    fail "只读" "$hit"
done < <(grep -rnE "$WRITE_APIS" crates/*/src --include='*.rs' | grep -v '^crates/rinse-testkit/')

# ── 分层：协议外壳只经由用例层，不直接依赖平台层与规则层 ───────────────────
for shell_crate in rinse-cli rinse-ffi; do
    if grep -nE '^rinse-(macos|ai)\b' "crates/$shell_crate/Cargo.toml"; then
        fail "分层" "$shell_crate 直接依赖了 rinse-macos / rinse-ai，应经由 rinse-engine"
    fi
done
if grep -nE '^rinse-(macos|ai|engine|ffi|cli)\b' crates/rinse-core/Cargo.toml; then
    fail "分层" "rinse-core 不得依赖其他 rinse-* crate"
fi

# ── 注释：待办必须带负责人，不留裸 TODO / FIXME ─────────────────────────────
while IFS= read -r hit; do
    fail "待办格式" "${hit}（写成 TODO(负责人): 原因）"
done < <(source_files | grep -v '^scripts/check-standards.sh$' |
    xargs grep -nE '\b(TODO|FIXME|XXX|HACK)\b' 2>/dev/null | grep -vE 'TODO\([^)]+\):')

# ── 文档：不手写会过期的测试数量 ────────────────────────────────────────────
while IFS= read -r hit; do
    fail "文档数字" "${hit}（测试数量会变，写「全部通过」或给出复现命令）"
done < <(git ls-files --cached --others --exclude-standard -- '*.md' |
    grep -v '^docs/session-' |
    xargs grep -nE '[0-9]+ (个测试|通过)|\*\*[0-9]+ 通过\*\*' 2>/dev/null)

# ── C 头文件：必须与 Rust 源码里的声明一致 ──────────────────────────────────
if command -v cbindgen >/dev/null 2>&1; then
    if ! scripts/gen-ffi-header.sh --check >/dev/null 2>&1; then
        fail "头文件" "crates/rinse-ffi/include/rinse.h 已过期：运行 scripts/gen-ffi-header.sh"
    fi
else
    echo "· 跳过头文件一致性检查：未安装 cbindgen（cargo install cbindgen --locked）"
fi

# ── Swift：格式与文档注释 ───────────────────────────────────────────────────
if command -v swift >/dev/null 2>&1 && swift format --version >/dev/null 2>&1; then
    if ! lint_output=$(swift format lint --strict --recursive apps/macos/Sources 2>&1); then
        while IFS= read -r line; do
            fail "swift-format" "$line"
        done <<<"$lint_output"
    fi
else
    echo "· 跳过 Swift 格式检查：当前工具链没有 swift format"
fi

if ((violations > 0)); then
    echo
    echo "共 $violations 处违规，规则见 docs/engineering-standards.md。"
    exit 1
fi
echo "规范检查通过。"
