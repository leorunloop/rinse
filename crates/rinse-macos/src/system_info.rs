//! 主机硬件信息、开机运行时长与系统平均负载（只读）。

use std::time::{SystemTime, UNIX_EPOCH};

use rinse_core::SystemInfo;

use crate::sysctl;

/// 采集当前主机摘要（机型、芯片、系统版本、运行时长与 1/5/15 分钟负载）。
#[must_use]
pub fn system_info() -> SystemInfo {
    let uptime_seconds = sysctl::read::<libc::timeval>(c"kern.boottime")
        .ok()
        .and_then(|tv| {
            let boot = u64::try_from(tv.tv_sec).ok()?;
            let now = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
            Some(now.saturating_sub(boot))
        });

    let mut avgs = [0.0_f64; 3];
    // SAFETY: `avgs` 为长度 3 的可写 `f64` 数组，返回值等于写入个数（0..=3）。
    let loaded = unsafe { libc::getloadavg(avgs.as_mut_ptr(), 3) };
    let (load_one, load_five, load_fifteen) = if loaded == 3 {
        (Some(avgs[0]), Some(avgs[1]), Some(avgs[2]))
    } else {
        (None, None, None)
    };

    SystemInfo {
        model: sysctl::read_string(c"hw.model"),
        chip: sysctl::read_string(c"machdep.cpu.brand_string"),
        os_version: sysctl::read_string(c"kern.osproductversion"),
        uptime_seconds,
        load_one,
        load_five,
        load_fifteen,
    }
}
