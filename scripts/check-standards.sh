#!/usr/bin/env bash
# 规范检查：编译器与 clippy 管不到、但能机检的那部分工程规范。
# 每条检查对应 docs/工程规范/001-工程规范.md 里的一条规则；违规逐条列出，最后以退出码 1 结束。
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

# 列出匹配给定 pathspec 的文件：git 已跟踪 + 未跟踪但未被忽略的，且仍存在于工作区。
# 关掉 quotepath：否则中文路径会被输出成带引号的八进制转义，后面的检查全都对不上。
list_files() {
    git -c core.quotepath=false ls-files --cached --others --exclude-standard -- "$@" |
        while IFS= read -r file; do
            [[ -f "$file" ]] && printf '%s\n' "$file"
        done
}

# 受检的源码文件。
source_files() {
    list_files '*.rs' '*.swift' '*.sh' '*.py' '*.c' '*.h'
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
done < <(list_files '*.md' | grep -v '^docs/归档/' |
    xargs grep -nE '[0-9]+ (个测试|通过)|\*\*[0-9]+ 通过\*\*' 2>/dev/null)

# ── 文档：docs/ 下按「中文分类目录/三位序号-中文标题.md」组织 ───────────────
while IFS= read -r file; do
    if [[ ! "$file" =~ ^docs/[^/]+/[0-9]{3}-[^/]+\.md$ ]]; then
        fail "文档命名" "$file 应为 docs/<分类目录>/<三位序号>-<标题>.md"
        continue
    fi
    stem="${file#docs/}"
    stem="${stem%.md}"
    if printf '%s' "$stem" | LC_ALL=C grep -q '[A-Za-z]'; then
        fail "文档命名" "$file 的目录名与文件名应使用中文，不夹英文字母"
    fi
done < <(list_files 'docs/*')

while IFS= read -r duplicate; do
    fail "文档命名" "docs/${duplicate} 这个序号在同一目录里出现了不止一次"
done < <(list_files 'docs/*' | sed -nE 's|^docs/([^/]+/[0-9]{3})-.*|\1|p' | sort | uniq -d)

# ── 文档：Markdown 里的相对链接必须指向存在的文件 ───────────────────────────
while IFS= read -r file; do
    directory=$(dirname "$file")
    while IFS= read -r target; do
        path="${target%%#*}"
        [[ -z "$path" || "$path" =~ ^[a-z]+: ]] && continue
        if [[ ! -e "$directory/$path" ]]; then
            fail "文档链接" "$file 里的链接 $target 指向不存在的文件"
        fi
    done < <(grep -oE '\]\([^)[:space:]]+\)' "$file" | sed -E 's/^\]\((.*)\)$/\1/')
done < <(list_files '*.md' | grep -v '^docs/归档/')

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
    echo "共 $violations 处违规，规则见 docs/工程规范/001-工程规范.md。"
    exit 1
fi
echo "规范检查通过。"
