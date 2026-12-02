//! 磁盘块存储驱动累计读写字节读取（`IOKit` `IOBlockStorageDriver`，只读）。

use std::ffi::c_char;

use rinse_core::DiskIoTotals;

use crate::cf::{CFRef, OwnedCF, cf_string, dict_u64};

#[link(name = "IOKit", kind = "framework")]
unsafe extern "C" {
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

/// 汇总所有 `IOBlockStorageDriver` 实例的累计读取与写入字节数。
#[must_use]
pub fn disk_io_totals() -> DiskIoTotals {
    let Some(stats_key) = cf_string(c"Statistics") else {
        return DiskIoTotals::default();
    };
    // SAFETY: `IOServiceMatching` 接收静态 NUL 结尾类名字符串，返回字典所有权移交
    // `IOServiceGetMatchingServices` 消费。
    let matching = unsafe { IOServiceMatching(c"IOBlockStorageDriver".as_ptr()) };
    if matching.is_null() {
        return DiskIoTotals::default();
    }

    let mut iterator: u32 = 0;
    // SAFETY: `main_port = 0`（`kIOMainPortDefault`），成功时返回待释放的 `iterator`。
    let kr = unsafe { IOServiceGetMatchingServices(0, matching, &mut iterator) };
    if kr != 0 || iterator == 0 {
        return DiskIoTotals::default();
    }

    let mut read_total: u64 = 0;
    let mut write_total: u64 = 0;
    loop {
        // SAFETY: `iterator` 是有效的 IOKit 枚举器，每次返回的对象用 `IOObjectRelease` 释放。
        let service = unsafe { IOIteratorNext(iterator) };
        if service == 0 {
            break;
        }
        // SAFETY: 读取只读字典属性 `Statistics`，OwnedCF 负责成对释放。
        let raw_stats =
            unsafe { IORegistryEntryCreateCFProperty(service, stats_key.0, std::ptr::null(), 0) };
        if !raw_stats.is_null() {
            let stats = OwnedCF(raw_stats);
            if let Some(bytes_read) = dict_u64(stats.0, c"Bytes (Read)") {
                read_total = read_total.saturating_add(bytes_read);
            }
            if let Some(bytes_written) = dict_u64(stats.0, c"Bytes (Write)") {
                write_total = write_total.saturating_add(bytes_written);
            }
        }
        // SAFETY: 成对释放本次枚举到的 IOService。
        let _ = unsafe { IOObjectRelease(service) };
    }

    // SAFETY: 成对释放枚举器。
    let _ = unsafe { IOObjectRelease(iterator) };
    DiskIoTotals {
        read_bytes: read_total,
        write_bytes: write_total,
    }
}
