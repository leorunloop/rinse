#!/usr/bin/env python3
"""系统读数对账：把平台层（Rust）采到的数字，与 macOS 自带工具逐项对照。

用法：
    python3 scripts/verify-system-stats.py            # debug 构建
    python3 scripts/verify-system-stats.py --release  # release 构建

两段输出：

1. **对账看板**：用十进制 GB（1 GB = 10^9 B）打印磁盘 / 内存 / swap / CPU，
   与 Finder、活动监视器、RunCat 同口径，方便肉眼比；
2. **逐项对账表**：与 `vm_stat` / `df` / `diskutil` 比对，超差标 FAIL 并让退出码非 0。

为什么用「区间」而不是单点比对：内存页每时每刻都在变（本机实测 wired 一秒能差 165 MB），
两侧采样必然错开 1–2 秒。所以先拍一份系统快照，再跑 Rust，再拍一份；只要我们的数字落在
「前后快照区间 ± 容差」内就算一致——这比拿两个不同瞬间硬减更诚实。

口径依据见 docs/phase1-system-scan-analysis.md，对账记录见 docs/phase1-stats-verification.md。
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

# 内存页在两次采样之间会变，容差给 128 MiB（约为 32 GiB 的 0.4%）。
MEMORY_TOLERANCE = 128 * 1024 * 1024
# swap 是动态的，容差放宽到 256 MiB。
SWAP_TOLERANCE = 256 * 1024 * 1024
# 磁盘总量在采样期间不变，1 MiB 足够。
TOTAL_TOLERANCE = 1024 * 1024
# 可用量会随写入/删除实时变化，给 32 MiB；仍能抓住单位/量级错误（GiB 与 GB 差 7% ≈ 70 GB）。
DISK_TOLERANCE = 32 * 1024 * 1024

GB = 1e9


def run(cmd: list[str]) -> str:
    return subprocess.run(cmd, capture_output=True, text=True, check=True).stdout


def collect_rust(release: bool) -> dict[str, str]:
    cmd = ["cargo", "run", "-q", "-p", "rinse-macos", "--example", "system-stats"]
    if release:
        cmd.insert(3, "--release")
    text = run(cmd)
    values: dict[str, str] = {}
    for key, raw in re.findall(r"^(\w+\.\w+)=(\S+)$", text, re.MULTILINE):
        values[key] = raw
    required = {
        "memory.total_bytes",
        "memory.app_bytes",
        "memory.wired_bytes",
        "memory.compressed_bytes",
        "memory.file_cache_bytes",
        "memory.swap_used_bytes",
        "memory.swap_total_bytes",
        "disk.total_bytes",
        "disk.available_bytes",
        "disk.important_available_bytes",
        "disk.purgeable_bytes",
        "disk.used_bytes",
        "memory.used_bytes",
        "memory.pressure",
    }
    missing = required - values.keys()
    if missing:
        sys.exit(f"平台层输出缺少字段：{sorted(missing)}")
    return values


def snapshot() -> dict[str, int]:
    """拍一份系统侧读数（vm_stat / swapusage / df / diskutil）。"""
    vm_stat = run(["vm_stat"])
    page_size = int(re.search(r"page size of (\d+) bytes", vm_stat).group(1))

    def pages(label: str) -> int:
        match = re.search(re.escape(label) + r":\s+(\d+)", vm_stat)
        if not match:
            sys.exit(f"vm_stat 缺少「{label}」：{vm_stat}")
        return int(match.group(1))

    swap = run(["sysctl", "-n", "vm.swapusage"])
    swap_match = re.search(r"used = ([\d.]+)M", swap)
    df = run(["df", "-k", "/"])
    df_match = re.search(r"/dev/\S+\s+\d+\s+\d+\s+(\d+)", df)
    diskutil = run(["diskutil", "info", "/"])
    total_match = re.search(r"Container Total Space:\s+[\d.]+ GB \((\d+) Bytes", diskutil)
    free_match = re.search(r"Container Free Space:\s+[\d.]+ GB \((\d+) Bytes", diskutil)
    if not (swap_match and df_match and total_match and free_match):
        sys.exit("系统工具输出格式意外变化，无法对账")
    purgeable = pages("Pages purgeable")
    return {
        "app_bytes": (pages("Anonymous pages") - purgeable) * page_size,
        "wired_bytes": pages("Pages wired down") * page_size,
        "compressed_bytes": pages("Pages occupied by compressor") * page_size,
        "file_cache_bytes": pages("File-backed pages") * page_size,
        "swap_used_bytes": round(float(swap_match.group(1)) * 1024 * 1024),
        "disk_total_bytes": int(total_match.group(1)),
        "disk_available_bytes": int(df_match.group(1)) * 1024,
        "disk_container_free_bytes": int(free_match.group(1)),
    }


def gb(raw: str | int) -> float:
    return int(raw) / GB


def print_dashboard(rust: dict[str, str], system: dict[str, int]) -> None:
    total = int(rust["disk.total_bytes"])
    important = int(rust["disk.important_available_bytes"])
    used = int(rust["disk.used_bytes"])
    purgeable = int(rust["disk.purgeable_bytes"])
    writable = int(rust["disk.available_bytes"])
    mem_total = int(rust["memory.total_bytes"])
    mem_used = int(rust["memory.used_bytes"])
    swap_total = int(rust["memory.swap_total_bytes"])

    print("=" * 74)
    print(" 对账看板（十进制 GB，与 Finder / 活动监视器 / RunCat 同口径）")
    print("=" * 74)
    print(
        f" 磁盘   总 {gb(total):.1f} GB ｜ 已用 {gb(used):.1f} GB（{used / total * 100:.1f}%）"
        f" ｜ 可用（含可清除）{gb(important):.1f} GB"
    )
    print(
        f"        其中可清除 {gb(purgeable):.1f} GB ｜ 真实可写 {gb(writable):.1f} GB"
        f"（= df；差 {gb(purgeable):.1f} GB 就是可清除）"
    )
    print(
        f" 内存   已用 {mem_used / mem_total * 100:.1f}%（{gb(mem_used):.1f} GB / {gb(mem_total):.1f} GB）"
        f" ｜ App {gb(rust['memory.app_bytes']):.1f} + 联动 {gb(rust['memory.wired_bytes']):.1f}"
        f" + 被压缩 {gb(rust['memory.compressed_bytes']):.1f}"
    )
    print(
        f"        文件缓存 {gb(rust['memory.file_cache_bytes']):.1f} GB（可回收，不计入已用）"
        f" ｜ 压力 {rust['memory.pressure']}（内核等级）"
    )
    print(
        f" swap   {gb(rust['memory.swap_used_bytes']):.2f} GB 已用 / {gb(swap_total):.2f} GB 已分配"
    )
    if "cpu.usage_percent" in rust:
        print(
            f" CPU    {float(rust['cpu.usage_percent']):.1f}%"
            f"（用户 {float(rust['cpu.user_percent']):.1f} + 系统 {float(rust['cpu.system_percent']):.1f}，"
            f"空闲 {float(rust['cpu.idle_percent']):.1f}）"
            f" ｜ 窗口 {rust['cpu.window_ms']} ms ｜ {rust['cpu.cores']} 核"
        )
    print(f" 系统工具侧（第二次快照）：df 可写 {gb(system['disk_available_bytes']):.1f} GB，"
          f"diskutil Container Free {gb(system['disk_container_free_bytes']):.1f} GB")
    print()


def main() -> int:
    parser = argparse.ArgumentParser(description="把 rinse 的系统读数与 macOS 工具对账")
    parser.add_argument("--release", action="store_true", help="用 release 构建跑示例")
    args = parser.parse_args()
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

    before = snapshot()
    rust = collect_rust(args.release)
    after = snapshot()
    print_dashboard(rust, after)

    checks = [
        ("App 内存（anon − purgeable）", int(rust["memory.app_bytes"]), "app_bytes", MEMORY_TOLERANCE),
        ("联动内存（wired）", int(rust["memory.wired_bytes"]), "wired_bytes", MEMORY_TOLERANCE),
        ("被压缩（compressor）", int(rust["memory.compressed_bytes"]), "compressed_bytes", MEMORY_TOLERANCE),
        ("文件缓存（file-backed）", int(rust["memory.file_cache_bytes"]), "file_cache_bytes", MEMORY_TOLERANCE),
        ("swap 已用", int(rust["memory.swap_used_bytes"]), "swap_used_bytes", SWAP_TOLERANCE),
        ("磁盘总量 vs diskutil", int(rust["disk.total_bytes"]), "disk_total_bytes", TOTAL_TOLERANCE),
        ("可写空间 vs df", int(rust["disk.available_bytes"]), "disk_available_bytes", DISK_TOLERANCE),
    ]

    print(f"{'项目':30s}{'平台层':>16s}{'系统工具（前 → 后）':>34s}  结果")
    failed = 0
    for name, ours, key, tolerance in checks:
        lo = min(before[key], after[key]) - tolerance
        hi = max(before[key], after[key]) + tolerance
        ok = lo <= ours <= hi
        failed += 0 if ok else 1
        span = f"{before[key]:,} → {after[key]:,}"
        print(f"{name:30s}{ours:>16,}{span:>34s}  {'OK' if ok else 'FAIL'}")

    important = int(rust["disk.important_available_bytes"])
    purgeable = int(rust["disk.purgeable_bytes"])
    container_free = after["disk_container_free_bytes"]
    semantic = important > container_free
    print(
        f"\nimportant-usage 口径：{important:,} B = Container Free {container_free:,} B"
        f" + 可清除 {purgeable:,} B（{gb(purgeable):.1f} GB）"
    )
    if not semantic and purgeable > 0:
        failed += 1
        print("  FAIL：important-usage 应大于 statfs 可写空间")

    print(f"\n结论：{'全部对账通过' if failed == 0 else f'{failed} 项超差，需检查采集逻辑'}")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())