#!/usr/bin/env bash
# 计时跑一次 scan，打印墙钟耗时、文件/目录数、字节数、findings/selected/可回收、
# walker、partial 与预算判定。
#
# 用法：
#   scripts/measure-scan.sh [panel] [walker]
#     panel   quick | standard | heavy | delicate（默认 standard；CLI 本身默认 auto）
#     walker  fast | portable（默认 fast）
#
# 环境变量：
#   RINSE_BIN          已构建的二进制路径（默认 target/release/rinse）
#   RINSE_MAX_SECONDS  整次扫描的总时间预算，传给 --max-seconds（默认 60）
#   RINSE_BUDGET_S     目标耗时，用于判定（默认 25）
#
# 性能预算：目标 ≤25 s，硬上限 60 s。
# 超过硬上限时脚本以退出码 1 结束；只是超过目标则退出码 0 但仍给出提示。
# 若本次扫描因时间预算提前收尾（partial=true 且 warning 含「时间预算」），
# 耗时会停在预算附近，脚本不把它当作全量扫描耗时参与预算判定。
#
# 注意：先构建 release 二进制、再对二进制计时，避免把 cargo 编译时间算进扫描耗时。
set -euo pipefail

cd "$(dirname "$0")/.."

panel="${1:-standard}"
walker="${2:-fast}"
max_seconds="${RINSE_MAX_SECONDS:-60}"
budget_s="${RINSE_BUDGET_S:-25}"
bin="${RINSE_BIN:-target/release/rinse}"

case "$panel" in
  quick | standard | heavy | delicate) ;;
  *)
    echo "非法面板：$panel（可用：quick / standard / heavy / delicate）" >&2
    exit 2
    ;;
esac
case "$walker" in
  fast | portable) ;;
  *)
    echo "非法 walker：$walker（可用：fast / portable）" >&2
    exit 2
    ;;
esac

if [[ ! -x "$bin" ]]; then
  echo "未找到 $bin，先构建 release 二进制……"
  cargo build --release -p rinse-cli
fi
[[ -x "$bin" ]] || {
  echo "构建后仍找不到可执行文件：$bin" >&2
  exit 1
}

if ! command -v python3 >/dev/null 2>&1; then
  echo "需要 python3 解析 JSON（macOS 的命令行工具自带）" >&2
  exit 1
fi

out="$(mktemp -t rinse-scan-out)"
err="$(mktemp -t rinse-scan-err)"
trap 'rm -f "$out" "$err"' EXIT

echo "== $bin scan --panel $panel --walker $walker --max-seconds $max_seconds =="

start_ns="$(python3 -c 'import time; print(time.time_ns())')"
"$bin" scan --panel "$panel" --walker "$walker" --max-seconds "$max_seconds" \
  --progress --json >"$out" 2>"$err"
end_ns="$(python3 -c 'import time; print(time.time_ns())')"

# --progress 的 stderr 只留最后 3 行，避免把进度刷屏；真正的错误由 JSON 与退出码体现。
if [[ -s "$err" ]]; then
  echo "-- scan stderr（最后 3 行）--"
  tail -n 3 "$err"
fi

python3 - "$out" "$start_ns" "$end_ns" "$budget_s" "$max_seconds" <<'PY'
import json
import sys

path, start_ns, end_ns, budget_s, hard_s = sys.argv[1:6]
wall_s = (int(end_ns) - int(start_ns)) / 1e9

with open(path, encoding="utf-8") as fh:
    data = json.load(fh)

if not isinstance(data, dict):
    print("JSON 顶层不是对象，无法解析扫描统计", file=sys.stderr)
    sys.exit(1)

# `scan --json` 与 `plan --json` 输出同一份 Plan，统计在 data.scan。
stats = None
if isinstance(data.get("scan"), dict):
    stats = data["scan"]
if not isinstance(stats, dict):
    print("JSON 里找不到扫描统计（顶层没有 scan 对象）", file=sys.stderr)
    sys.exit(1)


def num(key):
    value = stats.get(key, 0)
    return int(value) if isinstance(value, (int, float)) else 0


def plan_num(key):
    value = data.get(key, 0)
    return int(value) if isinstance(value, (int, float)) else 0


total_bytes = num("bytes")


# 十进制单位：1 KB = 10^3 B，与 README、apps/macos/README.md 的口径一致。
# 界面与人类输出不许混用 GiB。
# 进位点与 crates/rinse-core/src/text.rs 的 `format_bytes` 一致：按一位小数会写成
# `1000.0 KB` 时改用下一个单位，否则同一份数据在这里与 `rinse status` 的写法对不上。
BYTES_PER_UNIT = (1, 1_000, 1_000_000, 1_000_000_000)
UNITS = ("B", "KB", "MB", "GB")


def human(n):
    value = float(n)
    if value < BYTES_PER_UNIT[1]:
        return f"{int(value)} B"
    for index in range(1, len(UNITS)):
        unit_end = BYTES_PER_UNIT[index] * 999.95
        if value < unit_end or index == len(UNITS) - 1:
            return f"{value / BYTES_PER_UNIT[index]:.1f} {UNITS[index]}"
    return f"{value / BYTES_PER_UNIT[-1]:.1f} {UNITS[-1]}"


print(f"墙钟耗时   : {wall_s:.2f} s")
print(f"内部耗时   : {num('elapsed_ms') / 1000:.2f} s（scan.elapsed_ms，各目标累加）")
print(f"目标数     : {num('targets_scanned')}")
print(f"文件 / 目录: {num('files')} / {num('dirs')}")
print(f"字节       : {total_bytes} B（{human(total_bytes)}）")
print(f"候选 / 入选: {plan_num('findings')} / {plan_num('selected')}")
print(f"可回收     : {plan_num('reclaimable_bytes')} B（{human(plan_num('reclaimable_bytes'))}）")
print(f"walker     : {stats.get('walker', 'unknown')}")
print(f"partial    : {stats.get('partial')}（true 表示时间预算用尽、结果不完整）")
print(f"不可读目录 : {num('unreadable_dirs')}")

warnings = stats.get("warnings") or []
print(f"warnings   : {len(warnings)} 条")
for warning in warnings[:5]:
    print(f"  - {warning}")
if len(warnings) > 5:
    print(f"  … 其余 {len(warnings) - 5} 条略")

truncated = bool(stats.get("partial")) and any(
    "时间预算" in str(warning) for warning in warnings
)
if truncated:
    print(f"判定       : 本次被时间预算截断（预算 {hard_s} s），耗时不代表全量扫描；跳过预算判定")
    sys.exit(0)
if wall_s > float(hard_s):
    print(f"判定       : 超过硬上限 {hard_s} s（目标 {budget_s} s）——按性能缺陷处理")
    sys.exit(1)
if wall_s > float(budget_s):
    print(f"判定       : 超出目标 {budget_s} s，但未到硬上限 {hard_s} s")
else:
    print(f"判定       : 在预算内（目标 {budget_s} s / 硬上限 {hard_s} s）")
PY
