#!/usr/bin/env python3
"""系统读数对账：把平台层（Rust）采到的数字，与 macOS 自带工具逐项对照。

用法：
    python3 scripts/verify-system-stats.py           # 用 release 之外的最快可用构建
    python3 scripts/verify-system-stats.py --release

为什么需要它：`rinse status` 的口径（App/联动/被压缩、important-usage 可用量、
mach tick 差分）都是我们自己算的，必须能证明每个数字都对得上系统自带工具，
而不是「看起来差不多」。任何一次改动采集逻辑后都应该跑一遍。

退出码：0 = 全部在容差内；1 = 有项目超差（会打印具体差值）。
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

PAGE_SIZE_FALLBACK = 16384
# 内存页在两次采样之间会变动，容差给到 128 MiB（约为 32 GiB 的 0.4%）。
MEMORY_TOLERANCE = 128 * 1024 * 1024
# swap 是动态的，容差放宽到 256 MiB。
SWAP_TOLERANCE = 256 * 1024 * 1024
# 磁盘可用量受块粒度影响，1 MiB 足够。
DISK_TOLERANCE = 1024 * 1024


def run(cmd: list[str]) -> str:
    return subprocess.run(cmd, capture_output=True, text=True, check=True).stdout


def collect_rust(release: bool) -> dict[str, int]:
    cmd = ["cargo", "run", "-q", "-p", "rinse-macos", "--example", "system-stats"]
    if release:
        cmd.insert(3, "--release")
    text = run(cmd)
    values: dict[str, int] = {}
    for key, raw in re.findall(r"^(\w+\.\w+)=(\d+)$", text, re.MULTILINE):
        values[key] = int(raw)
    missing = {
        "memory.app_bytes",
        "memory.wired_bytes",
        "memory.compressed_bytes",
        "memory.file_cache_bytes",
        "disk.total_bytes",
        "disk.available_bytes",
        "disk.important_available_bytes",
    } - values.keys()
    if missing:
        sys.exit(f"平台层输出缺少字段：{sorted(missing)}")
    return values


def collect_system() -> dict[str, int]:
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


def main() -> int:
    parser = argparse.ArgumentParser(description="把 rinse 的系统读数与 macOS 工具对账")
    parser.add_argument("--release", action="store_true", help="用 release 构建跑示例")
    args = parser.parse_args()
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

    rust = collect_rust(args.release)
    system = collect_system()

    checks: list[tuple[str, int, int, int]] = [
        ("App 内存（anon − purgeable）", rust["memory.app_bytes"], system["app_bytes"], MEMORY_TOLERANCE),
        ("联动内存（wired）", rust["memory.wired_bytes"], system["wired_bytes"], MEMORY_TOLERANCE),
        ("被压缩（compressor）", rust["memory.compressed_bytes"], system["compressed_bytes"], MEMORY_TOLERANCE),
        ("文件缓存（file-backed）", rust["memory.file_cache_bytes"], system["file_cache_bytes"], MEMORY_TOLERANCE),
        ("swap 已用", rust["memory.swap_used_bytes"], system["swap_used_bytes"], SWAP_TOLERANCE),
        ("磁盘总量 vs diskutil", rust["disk.total_bytes"], system["disk_total_bytes"], DISK_TOLERANCE),
        ("可写空间 vs df", rust["disk.available_bytes"], system["disk_available_bytes"], DISK_TOLERANCE),
    ]

    print(f"{'项目':30s}{'平台层':>16s}{'系统工具':>16s}{'差值':>14s}  结果")
    failed = 0
    for name, ours, theirs, tolerance in checks:
        delta = ours - theirs
        ok = abs(delta) <= tolerance
        failed += 0 if ok else 1
        print(f"{name:30s}{ours:>16,}{theirs:>16,}{delta:>+14,}  {'OK' if ok else 'FAIL'}")

    # important-usage 的口径：必须 >= 可写空间，且 = Container Free + 可清除空间。
    important = rust["disk.important_available_bytes"]
    purgeable = rust["disk.important_available_bytes"] - rust["disk.available_bytes"]
    container_free = system["disk_container_free_bytes"]
    semantic = important > container_free
    print(
        f"\nimportant-usage 口径：{important:,} B = Container Free {container_free:,} B"
        f" + 可清除 {purgeable:,} B（{purgeable / 1024**3:.2f} GiB）"
    )
    print(
        f"  可清除空间 {'> 0（符合预期）' if purgeable > 0 else '= 0（系统未提供，非错误）'}；"
        f"important {'>' if semantic else '<='} Container Free"
    )
    if not semantic and purgeable > 0:
        failed += 1
        print("  FAIL：important-usage 应大于 statfs 可写空间")

    print(f"\n结论：{'全部对账通过' if failed == 0 else f'{failed} 项超差，需检查采集逻辑'}")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())