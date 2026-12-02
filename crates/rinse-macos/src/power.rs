//! 电源与内置电池状态读取（`IOKit.ps` 与 `AppleSmartBattery`，只读）。

use std::ffi::c_char;

use rinse_core::PowerStat;

use crate::cf::{
    CFArrayGetCount, CFArrayGetValueAtIndex, CFRef, OwnedCF, cf_string, dict_bool, dict_string,
    dict_u64,
};

#[link(name = "IOKit", kind = "framework")]
unsafe extern "C" {
    fn IOPSCopyPowerSourcesInfo() -> CFRef;
    fn IOPSCopyPowerSourcesList(blob: CFRef) -> CFRef;
    fn IOPSGetPowerSourceDescription(blob: CFRef, ps: CFRef) -> CFRef;
    fn IOServiceMatching(name: *const c_char) -> CFRef;
    fn IOServiceGetMatchingServices(main_port: u32, matching: CFRef, existing: *mut u32) -> i32;
    fn IOIteratorNext(iterator: u32) -> u32;
    fn IORegistryEntryCreateCFProperty(
        entry: u32,
        key: CFRef,
        allocator: CFRef,
        options: u32,
    ) -> CFRef;
    fn IOObjectRelease(object: u32) -> i32;
}

/// 读取当前电源接入状态与内置电池摘要；桌面 Mac 无电池时 `battery_percent` 为 `None`。
#[must_use]
pub fn power_stat() -> Option<PowerStat> {
    // SAFETY: `IOPSCopyPowerSourcesInfo` 返回归调用方所有的 CFTypeRef，`OwnedCF` 负责释放。
    let blob_raw = unsafe { IOPSCopyPowerSourcesInfo() };
    if blob_raw.is_null() {
        return None;
    }
    let blob = OwnedCF(blob_raw);
    // SAFETY: `blob.0` 非空，`IOPSCopyPowerSourcesList` 返回需要释放的 CFArrayRef。
    let list_raw = unsafe { IOPSCopyPowerSourcesList(blob.0) };
    if list_raw.is_null() {
        return Some(PowerStat {
            on_ac: true,
            ..PowerStat::default()
        });
    }
    let list = OwnedCF(list_raw);
    // SAFETY: `list.0` 为有效 CFArray。
    let count = unsafe { CFArrayGetCount(list.0) };
    if count <= 0 {
        return Some(PowerStat {
            on_ac: true,
            ..PowerStat::default()
        });
    }

    for idx in 0..count {
        // SAFETY: `0 <= idx < count`。
        let ps = unsafe { CFArrayGetValueAtIndex(list.0, idx) };
        // SAFETY: `ps` 来自 `list.0`，返回的字典属于 `blob` 生命周期，不释放。
        let desc = unsafe { IOPSGetPowerSourceDescription(blob.0, ps) };
        if desc.is_null() {
            continue;
        }
        let kind = dict_string(desc, c"Type");
        if kind.as_deref() != Some("InternalBattery") {
            continue;
        }
        return Some(build_battery_stat(desc));
    }

    Some(PowerStat {
        on_ac: true,
        ..PowerStat::default()
    })
}

fn build_battery_stat(desc: CFRef) -> PowerStat {
    let current = dict_u64(desc, c"Current Capacity");
    let max_cap = dict_u64(desc, c"Max Capacity");
    let battery_percent = match (current, max_cap) {
        (Some(cur), Some(max_v)) if max_v > 0 => {
            let pct = cur.saturating_mul(100) / max_v;
            u8::try_from(pct.min(100)).ok()
        }
        _ => None,
    };
    let state = dict_string(desc, c"Power Source State");
    let on_ac = state.as_deref() != Some("Battery Power");
    let is_charging = dict_bool(desc, c"Is Charging");
    let time_remaining_minutes = if is_charging == Some(true) {
        dict_u64(desc, c"Time to Full Charge")
    } else if !on_ac {
        dict_u64(desc, c"Time to Empty")
    } else {
        None
    }
    .and_then(|mins| {
        if mins > 0 && mins < 10_000 {
            u32::try_from(mins).ok()
        } else {
            None
        }
    });

    let (cycle_count, health_percent) = smart_battery_health();
    PowerStat {
        on_ac,
        battery_percent,
        is_charging,
        cycle_count,
        health_percent,
        time_remaining_minutes,
    }
}

/// 读取 `AppleSmartBattery` 的循环次数与健康度（只读）。
fn smart_battery_health() -> (Option<u32>, Option<u8>) {
    // SAFETY: `IOServiceMatching` 传入静态字符串，由 `IOServiceGetMatchingServices` 接管释放。
    let matching = unsafe { IOServiceMatching(c"AppleSmartBattery".as_ptr()) };
    if matching.is_null() {
        return (None, None);
    }
    let mut iterator: u32 = 0;
    // SAFETY: `main_port = 0`（`kIOMainPortDefault`）。
    let kr = unsafe { IOServiceGetMatchingServices(0, matching, &mut iterator) };
    if kr != 0 || iterator == 0 {
        return (None, None);
    }
    // SAFETY: 取第一块内置电池服务。
    let service = unsafe { IOIteratorNext(iterator) };
    // SAFETY: 立即释放枚举器。
    let _ = unsafe { IOObjectRelease(iterator) };
    if service == 0 {
        return (None, None);
    }

    let cycle_count = read_service_u64(service, c"CycleCount").and_then(|v| u32::try_from(v).ok());
    let raw_max = read_service_u64(service, c"AppleRawMaxCapacity");
    let design = read_service_u64(service, c"DesignCapacity");
    let health_percent = match (raw_max, design) {
        (Some(max_c), Some(des_c)) if des_c > 0 => {
            let pct = max_c.saturating_mul(100) / des_c;
            u8::try_from(pct.min(100)).ok()
        }
        _ => None,
    };

    // SAFETY: 成对释放 `AppleSmartBattery` 服务句柄。
    let _ = unsafe { IOObjectRelease(service) };
    (cycle_count, health_percent)
}

fn read_service_u64(service: u32, key_name: &'static std::ffi::CStr) -> Option<u64> {
    let key = cf_string(key_name)?;
    // SAFETY: 只读属性查询，`OwnedCF` 负责释放。
    let raw = unsafe { IORegistryEntryCreateCFProperty(service, key.0, std::ptr::null(), 0) };
    if raw.is_null() {
        return None;
    }
    let val = OwnedCF(raw);
    crate::cf::cf_to_u64(val.0)
}
