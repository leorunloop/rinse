//! 系统读数对账工具：把 `rinse status` 的每个数字打印成人读得懂的形式，方便逐项和
//! `vm_stat` / `memory_pressure` / `df` / `diskutil` 对照。
//!
//! ```text
//! cargo run -q -p rinse-macos --example system-stats                 # CPU 窗口 1 秒
//! cargo run -q -p rinse-macos --example system-stats -- 2000         # CPU 窗口 2 秒
//! cargo run -q -p rinse-macos --example system-stats -- 1000 --per-core  # 额外打印每个核
//! ```
//!
//! `--per-core` 是**可选**的：逐核采样要再花一个窗口，会让对账脚本的两侧采样间隔变大，
//! 所以默认不跑。
//!
//! 输出里的 GiB 是 1024 进制；交叉验证时注意 `df -h`/Finder 用的是十进制 GB。

#![expect(
    clippy::print_stdout,
    clippy::print_stderr,
    reason = "诊断程序的产出就是打印到终端的读数"
)]

use std::time::Duration;

use rinse_core::{CpuStat, CpuTicks, DiskStat, MemoryStat, StatusReport};
use rinse_macos::{cpu, paths, stats};

fn gib(bytes: u64) -> f64 {
    bytes as f64 / (1024.0 * 1024.0 * 1024.0)
}

fn main() {
    let mut window_ms = 1000_u64;
    let mut per_core = false;
    for arg in std::env::args().skip(1) {
        if arg == "--per-core" {
            per_core = true;
        } else if let Ok(parsed) = arg.parse::<u64>() {
            window_ms = parsed;
        }
    }
    let window = Duration::from_millis(window_ms);
    let home = paths::home();

    println!("== 采集 ==");
    println!("home        : {}", home.display());
    println!("cpu window  : {} ms", window.as_millis());

    let report = match stats::status_with_cpu(&home, window) {
        Ok(report) => report,
        Err(err) => {
            eprintln!("采集失败：{err}");
            std::process::exit(1);
        }
    };

    print_cpu(report.cpu);
    if per_core {
        print_per_core(window);
    }
    print_memory(&report.memory);
    print_disk(&report.disk);
    println!("\n== 其它 ==");
    println!("FDA         : {:?}", report.full_disk_access);
    println!("schema      : v{}", report.schema_version);

    print_machine_readable(&report);
}

fn print_cpu(cpu: Option<CpuStat>) {
    println!("\n== CPU ==");
    match cpu {
        Some(cpu) => {
            println!(
                "使用率      : {:.1}%（user {:.1} / system {:.1} / nice {:.1} / idle {:.1}）",
                cpu.usage_percent(),
                cpu.user_percent,
                cpu.system_percent,
                cpu.nice_percent,
                cpu.idle_percent
            );
            println!(
                "窗口 / 核数 : {} ms / {}（四态之和 {:.3}%）",
                cpu.window_ms,
                cpu.cores,
                cpu.sum_percent()
            );
        }
        None => println!("未采样（cpu = null）"),
    }
    match cpu::cpu_ticks() {
        Ok(ticks) => print_raw_ticks(ticks),
        Err(err) => println!("累计 tick   : 读取失败：{err}"),
    }
}

fn print_raw_ticks(ticks: CpuTicks) {
    println!(
        "累计 tick   : user {} / system {} / idle {} / nice {}（合计 {}，10 核约 49.7 天回绕）",
        ticks.user,
        ticks.system,
        ticks.idle,
        ticks.nice,
        ticks.total()
    );
}

/// 逐核读数要再花一个采样窗口，所以只在显式要求时才跑。
fn print_per_core(window: Duration) {
    match cpu::per_core_usage(window) {
        Ok(cores) => {
            let busy: Vec<String> = cores
                .iter()
                .map(|core| format!("core{} {:.0}%", core.index, core.busy_percent()))
                .collect();
            let mean =
                cores.iter().map(|core| core.busy_percent()).sum::<f64>() / cores.len() as f64;
            println!("按核        : {}", busy.join("  "));
            // 聚合接口给的就是各核 tick 之和，所以「同一窗口的按核平均」= 聚合值；
            // 上面那行「使用率」是另一个 1 秒窗口，逐位不必相等。
            println!("本次窗口聚合: {mean:.1}%（= 按核平均，与上面的使用率是两个不同窗口）");
        }
        Err(err) => println!("按核读数失败: {err}"),
    }
}

fn print_memory(memory: &MemoryStat) {
    println!("\n== 内存 ==");
    println!(
        "已用        : {}（{:.2} GiB） / 总 {:.2} GiB = {:.1}%",
        memory.used_bytes(),
        gib(memory.used_bytes()),
        gib(memory.total_bytes),
        memory.used_percent()
    );
    println!(
        "  App       : {:.2} GiB（匿名页 − 可清除页）",
        gib(memory.app_bytes)
    );
    println!("  联动      : {:.2} GiB（wired）", gib(memory.wired_bytes));
    println!(
        "  被压缩    : {:.2} GiB（compressor）",
        gib(memory.compressed_bytes)
    );
    println!(
        "  文件缓存  : {:.2} GiB（file-backed，不计入已用）",
        gib(memory.file_cache_bytes)
    );
    println!(
        "可用        : {:.2} GiB（{:.1}%）",
        gib(memory.available_bytes()),
        memory.available_percent()
    );
    println!(
        "swap        : 已用 {:.2} GiB / 已分配 {:.2} GiB（{:.1}%，总量动态，不用作压力信号）",
        gib(memory.swap_used_bytes),
        gib(memory.swap_total_bytes),
        memory.swap_used_percent()
    );
    println!(
        "压力        : {:?}（kern.memorystatus_vm_pressure_level）",
        memory.pressure
    );
}

fn print_disk(disk: &DiskStat) {
    println!("\n== 磁盘 ==");
    println!("卷          : {}", disk.volume);
    println!(
        "总容量      : {}（{:.2} GiB）",
        disk.total_bytes,
        gib(disk.total_bytes)
    );
    println!(
        "可写空间    : {}（{:.2} GiB）  ← statfs f_bavail",
        disk.available_bytes,
        gib(disk.available_bytes)
    );
    println!(
        "含可清除    : {}（{:.2} GiB）  ← important-usage",
        disk.important_available_bytes,
        gib(disk.important_available_bytes)
    );
    println!(
        "其中可清除  : {}（{:.2} GiB）",
        disk.purgeable_bytes(),
        gib(disk.purgeable_bytes())
    );
    println!(
        "已用        : {}（{:.2} GiB）= {:.2}%",
        disk.used_bytes(),
        gib(disk.used_bytes()),
        disk.used_percent()
    );
}

/// 供脚本逐项对账：键值对，一行一个，方便 `grep`。
fn print_machine_readable(report: &StatusReport) {
    let memory = &report.memory;
    let disk = &report.disk;
    // 供脚本逐项对账：键值对，一行一个，方便 `grep`。
    println!("\n== 机器可读 ==");
    println!("memory.total_bytes={}", memory.total_bytes);
    println!("memory.app_bytes={}", memory.app_bytes);
    println!("memory.wired_bytes={}", memory.wired_bytes);
    println!("memory.compressed_bytes={}", memory.compressed_bytes);
    println!("memory.file_cache_bytes={}", memory.file_cache_bytes);
    println!("memory.swap_total_bytes={}", memory.swap_total_bytes);
    println!("memory.swap_used_bytes={}", memory.swap_used_bytes);
    println!("disk.total_bytes={}", disk.total_bytes);
    println!("disk.available_bytes={}", disk.available_bytes);
    println!(
        "disk.important_available_bytes={}",
        disk.important_available_bytes
    );
    println!("disk.purgeable_bytes={}", disk.purgeable_bytes());
    println!("disk.used_bytes={}", disk.used_bytes());
    println!("memory.used_bytes={}", memory.used_bytes());
    println!("memory.pressure={:?}", memory.pressure);
    if let Some(cpu) = report.cpu {
        println!("cpu.usage_percent={:.4}", cpu.usage_percent());
        println!("cpu.user_percent={:.4}", cpu.user_percent);
        println!("cpu.system_percent={:.4}", cpu.system_percent);
        println!("cpu.idle_percent={:.4}", cpu.idle_percent);
        println!("cpu.window_ms={}", cpu.window_ms);
        println!("cpu.cores={}", cpu.cores);
    }
}
