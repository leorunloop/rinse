//! 网络接口累计流量读取（`getifaddrs` + `AF_LINK` `if_data`，只读）。

use std::ffi::CStr;

use rinse_core::NetworkTotals;

/// 汇总当前在线的真实物理/移动网络接口（`en*` / `pdp_ip*`）的累计收发字节数。
///
/// 过滤回环（`lo*`）、点对点与虚拟隧道（`utun*` / `awdl*`），避免 VPN 封装导致的双倍计费。
#[must_use]
pub fn network_totals() -> NetworkTotals {
    let mut head: *mut libc::ifaddrs = std::ptr::null_mut();
    // SAFETY: `getifaddrs` 分配链表并写入 `head`，成功时用 `freeifaddrs(head)` 成对释放。
    if unsafe { libc::getifaddrs(&mut head) } != 0 || head.is_null() {
        return NetworkTotals::default();
    }

    let mut rx_total: u64 = 0;
    let mut tx_total: u64 = 0;
    let mut cursor = head;
    while !cursor.is_null() {
        // SAFETY: `cursor` 在 `freeifaddrs` 之前为有效的 `ifaddrs` 节点。
        let ifa = unsafe { &*cursor };
        cursor = ifa.ifa_next;

        if ifa.ifa_addr.is_null() || ifa.ifa_data.is_null() || ifa.ifa_name.is_null() {
            continue;
        }
        let flags = i32::try_from(ifa.ifa_flags).unwrap_or(0);
        let active_mask = libc::IFF_UP | libc::IFF_RUNNING;
        if (flags & active_mask) != active_mask || (flags & libc::IFF_LOOPBACK) != 0 {
            continue;
        }
        // SAFETY: `ifa_addr` 非空且指向内核写入的 `sockaddr`。
        let family = i32::from(unsafe { (*ifa.ifa_addr).sa_family });
        if family != libc::AF_LINK {
            continue;
        }
        // SAFETY: `ifa_name` 为 NUL 结尾接口名 C 字符串。
        let Ok(name) = unsafe { CStr::from_ptr(ifa.ifa_name) }.to_str() else {
            continue;
        };
        if !(name.starts_with("en") || name.starts_with("pdp_ip")) {
            continue;
        }
        // SAFETY: `AF_LINK` 节点的 `ifa_data` 指向内核回填的 `libc::if_data`。
        let data = unsafe { &*(ifa.ifa_data.cast::<libc::if_data>()) };
        rx_total = rx_total.saturating_add(u64::from(data.ifi_ibytes));
        tx_total = tx_total.saturating_add(u64::from(data.ifi_obytes));
    }

    // SAFETY: `head` 由上面的 `getifaddrs` 分配。
    unsafe { libc::freeifaddrs(head) };
    NetworkTotals {
        rx_bytes: rx_total,
        tx_bytes: tx_total,
    }
}
