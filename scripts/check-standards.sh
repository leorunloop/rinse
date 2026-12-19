#!/usr/bin/env bash
# 规范检查：编译器与 clippy 管不到、但能机检的那部分工程规范。
# 违规逐条列出，最后以退出码 1 结束。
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

# ── 规模：单个源码文件不超过 500 行（规范 §2；含 .swift） ──────────────────
MAX_FILE_LINES=500
while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    lines=$(wc -l <"$file")
    if ((lines > MAX_FILE_LINES)); then
        fail "文件规模" "$file 有 $lines 行，上限 $MAX_FILE_LINES"
    fi
done < <(source_files)

# ── 规模：单个 Swift 函数不超过 100 行代码（规范 §2） ───────────────────────
# clippy 的 `too_many_lines` 只管 Rust；swift-format 没有对应的规则，所以这里自己数。
# 做法：从 `func` 声明起花括号配平到函数结束，统计其中的非空、非注释行；字符串与注释里的
# 花括号先剔掉，避免把 `"{…}"` 或 `// {` 数进配平。
MAX_FUNC_LINES=100
SWIFT_FUNC_AWK='
function is_func_decl(text) {
    return text ~ /^[ \t]*(@[A-Za-z_][A-Za-z0-9_]*([ \t]*\([^)]*\))?[ \t]+)*((package|public|private|internal|fileprivate|open|static|class|final|override|mutating|nonisolated)[ \t]+)*func[ \t]+/
}
function starts_another_decl(text) {
    return text ~ /^[ \t]*(@[A-Za-z_][A-Za-z0-9_]*([ \t]*\([^)]*\))?[ \t]+)*((package|public|private|internal|fileprivate|open|static|class|final|override|mutating|nonisolated)[ \t]+)*(func|init|subscript|deinit|var|let|case|struct|class|enum|protocol|extension|typealias)[ \t]/
}
{
    line = $0
    code = ""
    ordered = line
    ml_touch = ml_open
    i = 1
    n = length(line)
    while (i <= n) {
        if (ml_open) {
            rest = substr(line, i)
            at = index(rest, "\"\"\"")
            if (at == 0) { i = n + 1; break }
            ml_open = 0
            i += at + 2
            continue
        }
        ch = substr(line, i, 1)
        if (ch == "\"") {
            if (substr(line, i, 3) == "\"\"\"") { ml_open = 1; ml_touch = 1; i += 3; continue }
            i++
            while (i <= n) {
                next_ch = substr(line, i, 1)
                if (next_ch == "\\") { i += 2; continue }
                if (next_ch == "\"") { i++; break }
                i++
            }
            code = code " "
            continue
        }
        if (ch == "/" && substr(line, i, 2) == "//" && !(i > 1 && substr(line, i - 1, 1) == ":")) break
        code = code ch
        i++
    }
    bare = code
    gsub(/[ \t]/, "", bare)

    if (!in_func) {
        if (!ml_touch && is_func_decl(ordered)) {
            in_func = 1
            start = FNR
            depth = 0
            seen = 0
            count = 0
        } else {
            next
        }
    } else if (!seen && (bare == "" || starts_another_decl(ordered))) {
        # 没有函数体的声明（protocol 里的要求）：在遇到 `{` 之前就算结束了。
        # 这一行本身可能是下一条 `func` 声明的开始，所以重新判一次，别把它跳过去。
        in_func = 0
        if (!ml_touch && is_func_decl(ordered)) {
            in_func = 1
            start = FNR
            depth = 0
            seen = 0
            count = 0
        } else {
            next
        }
    }

    if (bare != "" || ml_touch) count++
    for (i = 1; i <= length(code); i++) {
        ch = substr(code, i, 1)
        if (ch == "{") { depth++; seen = 1 }
        else if (ch == "}") depth--
    }
    if (seen && depth <= 0) {
        if (count > limit) {
            printf "%s:%d: 从第 %d 行起的函数有 %d 行代码，上限 %d 行\n", FILENAME, start, start, count, limit
        }
        in_func = 0
    }
}
'
while IFS= read -r hit; do
    fail "规模 §2" "$hit"
done < <(
    while IFS= read -r file; do
        awk -v limit="$MAX_FUNC_LINES" "$SWIFT_FUNC_AWK" "$file"
    done < <(list_files '*.swift')
)

# ── 规模：Swift 行宽 120 列，注释行也算（规范 §2） ──────────────────────────
# swift-format 的 LineLength 只管代码行：整行的 `//`、`///` 注释它不查（已实测）。
# 所以这里自己量。列宽按东亚宽度算：CJK 全角字符占 2 列；只数字符数会把中文注释
# 量成一半宽度，120 列的上限就形同虚设。
# 没有 python3 时整条跳过并说明原因——按字符数凑合会静默漏报中文注释，
# 比明确报「没检查」更糟（与下面 cbindgen 缺失时的处理一致）。
MAX_SWIFT_COLUMNS=120
if command -v python3 >/dev/null 2>&1; then
    while IFS= read -r hit; do
        fail "规模 §2" "$hit"
    done < <(
        while IFS= read -r file; do
            python3 - "$file" "$MAX_SWIFT_COLUMNS" <<'PY'
import sys
import unicodedata

path, limit = sys.argv[1], int(sys.argv[2])


def columns(text):
    width = 0
    for char in text:
        if unicodedata.combining(char):
            continue
        width += 2 if unicodedata.east_asian_width(char) in ("W", "F") else 1
    return width


with open(path, encoding="utf-8", errors="replace") as handle:
    for number, raw in enumerate(handle, 1):
        line = raw.rstrip("\n")
        if not line.lstrip().startswith("//"):
            continue
        width = columns(line)
        if width > limit:
            print(f"{path}:{number}: 注释行有 {width} 列，上限 {limit} 列")
PY
        done < <(list_files '*.swift')
    )
else
    echo "· 跳过 Swift 注释行宽检查：未安装 python3（东亚宽度无法计算）"
fi

# ── 注释与文档：契约里的字段必须有文档注释（规范 §6） ───────────────────────
# swift-format 只看「已有的注释写没写好」，不查「该有的注释在不在」（已实测）。
# 契约模块是对外约定，字段就是约定本身：`package` / `public` 的 let、var 都要写 `///`。
while IFS= read -r hit; do
    fail "注释与文档 §6" "${hit}（契约字段上一行补 /// 说明它的口径）"
done < <(
    while IFS= read -r file; do
        awk '
            /^[ \t]*(package|public)[ \t]+([A-Za-z]+[ \t]+)*(let|var)[ \t]/ {
                if (previous !~ /^[ \t]*\/\/\//) printf "%s:%d: %s\n", FILENAME, FNR, $0
            }
            { previous = $0 }
        ' "$file"
    done < <(list_files 'apps/macos/Sources/RinseContract/*.swift')
)

# ── 受控写路径：只有白名单文件可以写盘，其余产品代码严格只读 ──────────────────
#
# M2 引入了真正的写路径，但只允许落在两个文件里：
#   - crates/rinse-macos/src/trash.rs    ← 只经系统废纸篓，绝不 unlink
#   - crates/rinse-macos/src/journal.rs  ← 只写 $HOME/Library/Application Support/Rinse/journals
#   - crates/rinse-macos/src/config_store.rs ← 只原子替换 Rinse 自己的 config.json
#
# 白名单是「文件级」而不是「crate 级」或「模式级」：新增写路径必须同时改这份清单，
# 评审时一眼能看出这次 PR 多开了哪扇门。
WRITE_APIS='fs::write|fs::remove_|fs::rename|fs::copy|fs::create_dir|File::create|OpenOptions|Command::new|set_permissions'
WRITABLE_ALLOWLIST=(
    'crates/rinse-macos/src/trash.rs'
    'crates/rinse-macos/src/journal.rs'
    'crates/rinse-macos/src/config_store.rs'
    'crates/rinse-macos/src/pending_plan_store.rs'
)
# 只读外部命令：快照透视只允许调用 `diskutil ... -plist`，不允许任何写盘 API。
READ_ONLY_COMMAND_ALLOWLIST=(
    'crates/rinse-macos/src/space_snapshots.rs'
)
while IFS= read -r hit; do
    path="${hit%%:*}"
    allowed=0
    for permitted in "${WRITABLE_ALLOWLIST[@]}"; do
        if [[ "$path" == "$permitted" ]]; then
            allowed=1
            break
        fi
    done
    if ((allowed == 0)) && [[ "$hit" == *"Command::new"* ]]; then
        for permitted in "${READ_ONLY_COMMAND_ALLOWLIST[@]}"; do
            if [[ "$path" == "$permitted" ]]; then
                allowed=1
                break
            fi
        done
    fi
    if ((allowed == 0)); then
        fail "受控写路径" "${hit}（只有 ${WRITABLE_ALLOWLIST[*]} 允许写盘）"
    fi
done < <(grep -rnE "$WRITE_APIS" crates/*/src --include='*.rs' | grep -v '^crates/rinse-testkit/')

# 白名单文件里也绝不允许出现永久删除与起子进程：废纸篓语义是唯一出口。
FOREVER_APIS='remove_file|remove_dir_all|remove_dir|unlink|Command::new'
while IFS= read -r hit; do
    fail "永久删除" "${hit}（写路径只能走系统废纸篓，禁止永久删除与起子进程）"
done < <(
    # 只看代码行：文档注释里为了说明「为什么不用 unlink」而提到它，不该被判违规。
    grep -rnE "$FOREVER_APIS" "${WRITABLE_ALLOWLIST[@]}" 2>/dev/null |
        grep -vE ':[0-9]+:[[:space:]]*(//|///|//!)'
)

# ── 分层：协议外壳只经由用例层，不直接依赖平台层与规则层 ───────────────────
for shell_crate in rinse-cli rinse-ffi rinsed; do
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
# 要抓的是「量词 + 测试」的各种写法：`95 个测试`、`95 测试通过`、`95 个新单测`、
# `95 个契约测试`、`**95 通过**`、`共 128 通过`。量词与「新/契约/…」都可以省。
# 左边界排除数字紧贴标识符的情形（`v2 通过`、`4GB 通过`），右边界只在「测试」之后
# 不再要求，因为 `测试通过` 本身就是违规形状。
# 「2 秒内……即通过」「2026-11-20 全部通过」这类是时间与日期，不匹配：数字与「通过」
# 之间隔了别的词。
TEST_COUNT_RE='(^|[^0-9A-Za-z_./#-])[0-9]+[[:space:]]*(个)?[[:space:]]*((新|契约|单元|集成|端到端|回归)[[:space:]]*)?(测试|单测|用例|通过)'
while IFS= read -r hit; do
    fail "文档数字 §6" "${hit}（测试数量会变，写「全部通过」或给出复现命令）"
done < <(list_files '*.md' | grep -v '^docs/归档/' |
    xargs grep -nE "$TEST_COUNT_RE" 2>/dev/null)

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

# ── Swift：只有桥接模块接触 C ABI ───────────────────────────────────────────
while IFS= read -r hit; do
    fail "桥接边界" "${hit}（只有 Sources/RinseBridge 可以 import CRinse）"
done < <(grep -rnE '^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]+CRinse' \
    apps/macos/Sources apps/macos/Tests --include='*.swift' |
    grep -v '^apps/macos/Sources/RinseBridge/')

# ── Swift：禁止直接使用原生 .onHover（规范 design/ui-layout-spec.md §5） ────
while IFS= read -r hit; do
    fail "UI 悬停规范" "${hit}（改用 DesignSystem/ReliableHover.swift 的 .onReliableHover）"
done < <(grep -rnE '\.onHover[[:space:]]*(\(|\{)' apps/macos/Sources/RinseUI --include='*.swift' |
    grep -vE ':[0-9]+:[[:space:]]*(//|///)')

# ── Swift：格式与文档注释 ───────────────────────────────────────────────────
if command -v swift >/dev/null 2>&1 && swift format --version >/dev/null 2>&1; then
    if ! lint_output=$(swift format lint --strict --recursive \
        apps/macos/Package.swift apps/macos/Sources apps/macos/Tests 2>&1); then
        while IFS= read -r line; do
            fail "swift-format" "$line"
        done <<<"$lint_output"
    fi
else
    echo "· 跳过 Swift 格式检查：当前工具链没有 swift format"
fi

if ((violations > 0)); then
    echo
    echo "共 $violations 处违规。"
    exit 1
fi
echo "规范检查通过。"
