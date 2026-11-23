//! `rinse status` 与 `rinse drain` 的人类可读输出。

use rinse_core::text::{format_bytes, format_percent, pressure_label};
use rinse_core::{CpuStat, DiskStat, FdaState, MemoryReport, MemoryStat, StatusReport};

use super::print_bulleted;
use crate::labels::fda_label;

/// `rinse status`：CPU、内存、磁盘、完全磁盘访问。
pub fn print_status(report: &StatusReport) {
    println!("Rinse 状态");
    println!("  扫描根：{}", report.home.display());
    println!();
    print_cpu(report.cpu);
    println!();
    println!("内存");
    print_memory(&report.memory);
    println!();
    print_disk(&report.disk);
    println!();
    println!("完全磁盘访问：{}", fda_label(report.full_disk_access));
    match report.full_disk_access {
        FdaState::Denied => println!(
            "  ⚠ 未开启完全磁盘访问，部分目录不可读（例如 ~/Library/Mail）；这些目录会记入不可读目录，扫描结果标注为不完整。"
        ),
        FdaState::Unknown => {
            println!("  （两个探测路径都不存在，无法判断；扫描结果可能不完整。）");
        }
        FdaState::Granted => {}
    }
}

/// `rinse drain`：内存与 swap，外加「不释放」的说明。
pub fn print_memory_report(report: &MemoryReport) {
    println!("内存与 swap（只报告，不执行释放）");
    print_memory(&report.memory);
    println!();
    print_bulleted("说明：", &report.notes);
}

/// CPU 段：没有样本时明说「未采样」，绝不把 `null` 显示成 0%。
fn print_cpu(cpu: Option<CpuStat>) {
    println!("CPU");
    let Some(cpu) = cpu else {
        println!("  未采样（cpu = null，不是 0%）：本次用 --no-cpu 跳过了采样。");
        return;
    };
    println!(
        "  使用率：{}（窗口 {} ms ｜ 逻辑核数 {}）",
        format_percent(cpu.usage_percent()),
        cpu.window_ms,
        cpu.cores
    );
    println!("  系统：{}", format_percent(cpu.system_percent));
    // nice 在桌面场景基本是 0，并入用户行展示；JSON 里仍是独立字段。
    println!(
        "  用户：{}（含 nice {}）",
        format_percent(cpu.user_percent + cpu.nice_percent),
        format_percent(cpu.nice_percent)
    );
    println!("  空闲：{}", format_percent(cpu.idle_percent));
}

/// 内存段：已用 = App + 联动 + 被压缩（活动监视器口径），文件缓存单列并注明可回收。
fn print_memory(memory: &MemoryStat) {
    println!(
        "  已用：{} / {}（{}）",
        format_bytes(memory.used_bytes()),
        format_bytes(memory.total_bytes),
        format_percent(memory.used_percent())
    );
    println!("  App：{}", format_bytes(memory.app_bytes));
    println!("  联动：{}", format_bytes(memory.wired_bytes));
    println!("  被压缩：{}", format_bytes(memory.compressed_bytes));
    println!(
        "  文件缓存：{}（可回收，不计入已用）",
        format_bytes(memory.file_cache_bytes)
    );
    println!("  压力：{}", pressure_label(memory.pressure));
    // swap 总量是动态增长的，拿它当分母的百分比没有可比性，所以只报字节。
    println!(
        "  swap：{} 已用 / {} 已分配",
        format_bytes(memory.swap_used_bytes),
        format_bytes(memory.swap_total_bytes)
    );
}

/// 磁盘段：可用量用 important-usage 口径（与 Finder 一致），并单列可清除与真实可写。
fn print_disk(disk: &DiskStat) {
    println!("磁盘");
    println!("  卷：{}", disk.volume);
    println!(
        "  可用（含可清除）：{} / {}（{}）",
        format_bytes(disk.important_available_bytes),
        format_bytes(disk.total_bytes),
        format_percent(disk.available_percent())
    );
    println!(
        "  已用：{}（{}）",
        format_bytes(disk.used_bytes()),
        format_percent(disk.used_percent())
    );
    // 可清除是系统能回收的空间，不等于清理工具能腾出的量；清理承诺只认 plan 的实测字节。
    println!(
        "  其中可清除：{}（系统可回收，非清理承诺量）",
        format_bytes(disk.purgeable_bytes())
    );
    println!(
        "  真实可写：{}（现在就写得进去的字节数）",
        format_bytes(disk.available_bytes)
    );
}
