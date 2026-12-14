//! 卷容量对账：`statfs` 提供真实可用空间，CoreFoundation 补充可清除空间。

use std::os::unix::ffi::OsStrExt;
use std::path::Path;

use rinse_core::space::SpaceVolumeSummary;

use crate::volume::important_available_bytes;

pub(super) fn volume_summary(
    path: &Path,
    scanned_bytes: u64,
    inaccessible: u64,
) -> SpaceVolumeSummary {
    // SAFETY: statfs 只写整数与定长数组，全零是合法初值；path 的 C 字符串在调用期间有效。
    let mut raw: libc::statfs = unsafe { std::mem::zeroed() };
    let c_path = std::ffi::CString::new(path.as_os_str().as_bytes()).unwrap_or_default();
    // SAFETY: `c_path` 是以 NUL 结尾的有效 C 字符串，`raw` 是可写的 statfs 结构体。
    let rc = unsafe { libc::statfs(c_path.as_ptr(), &mut raw) };
    if rc != 0 {
        return SpaceVolumeSummary {
            total_bytes: 0,
            scanned_bytes: 0,
            purgeable_bytes: 0,
            available_bytes: 0,
            unscanned_or_protected_bytes: 0,
            inaccessible_dir_count: inaccessible,
        };
    }
    let block_size = u64::from(raw.f_bsize);
    let total = raw.f_blocks.saturating_mul(block_size);
    let real_available = raw.f_bavail.saturating_mul(block_size);
    let important = important_available_bytes(path).unwrap_or(real_available);
    let (purgeable, unscanned_or_protected) =
        reconcile(total, scanned_bytes, real_available, important);
    SpaceVolumeSummary {
        total_bytes: total,
        scanned_bytes,
        purgeable_bytes: purgeable,
        available_bytes: real_available,
        unscanned_or_protected_bytes: unscanned_or_protected,
        inaccessible_dir_count: inaccessible,
    }
}

fn reconcile(total: u64, scanned: u64, available: u64, important: u64) -> (u64, u64) {
    let purgeable = important.saturating_sub(available);
    let unscanned = total
        .saturating_sub(scanned)
        .saturating_sub(available)
        .saturating_sub(purgeable);
    (purgeable, unscanned)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn four_segments_close_to_total() {
        let (purgeable, unscanned) = reconcile(1_000, 300, 400, 450);
        assert_eq!(purgeable, 50);
        assert_eq!(unscanned, 250);
        assert_eq!(300 + unscanned + purgeable + 400, 1_000);
    }

    #[test]
    fn statfs_failure_returns_zero_capacity() {
        let summary = volume_summary(Path::new("/definitely/not/a/real/rinse/path"), 10, 3);
        assert_eq!(summary.total_bytes, 0);
        assert_eq!(summary.scanned_bytes, 0);
        assert_eq!(summary.purgeable_bytes, 0);
        assert_eq!(summary.available_bytes, 0);
        assert_eq!(summary.unscanned_or_protected_bytes, 0);
        assert_eq!(summary.inaccessible_dir_count, 3);
    }
}
