//! APFS 本地快照的只读平台查询。
//!
//! 只调用 `diskutil apfs listSnapshots -plist`，不提供删除入口，也不执行任何写操作。

use std::ffi::{CStr, CString, OsStr};
use std::io::Cursor;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process::Command;

use rinse_core::space::{
    SpaceApfsSnapshot, SpaceSnapshotKind, SpaceSnapshotReport, parse_local_timestamp,
    time_machine_timestamp,
};

use crate::PlatformError;

/// 查询一个卷的 APFS 本地快照；非 APFS 卷返回温和降级报告。
pub fn list_apfs_snapshots(mount_point: &Path) -> Result<SpaceSnapshotReport, PlatformError> {
    std::fs::metadata(mount_point).map_err(|source| PlatformError::Io {
        path: mount_point.to_path_buf(),
        source,
    })?;
    let mount = mount_point_for(mount_point);
    let output = Command::new("/usr/sbin/diskutil")
        .args(["apfs", "listSnapshots"])
        .arg(&mount)
        .arg("-plist")
        .output()
        .map_err(|source| PlatformError::Io {
            path: mount.clone(),
            source,
        })?;
    if !output.status.success() {
        return Ok(SpaceSnapshotReport {
            mount_point: mount.to_string_lossy().into_owned(),
            apfs_supported: false,
            snapshots: Vec::new(),
            note: Some("当前卷不是 APFS 卷，或暂不支持本地快照透视。".to_owned()),
        });
    }
    parse_diskutil_snapshots_plist(&mount.to_string_lossy(), &output.stdout)
}

/// 解析 `diskutil apfs listSnapshots -plist` 的 XML 输出。
pub fn parse_diskutil_snapshots_plist(
    mount_point: &str,
    bytes: &[u8],
) -> Result<SpaceSnapshotReport, PlatformError> {
    let value =
        plist::Value::from_reader(Cursor::new(bytes)).map_err(|source| PlatformError::Plist {
            path: PathBuf::from(mount_point),
            source,
        })?;
    let dictionary = value
        .as_dictionary()
        .ok_or_else(|| invalid_data(mount_point, "plist 顶层不是字典"))?;
    let entries = dictionary
        .get("Snapshots")
        .and_then(plist::Value::as_array)
        .ok_or_else(|| invalid_data(mount_point, "plist 缺少 Snapshots 数组"))?;
    let mut snapshots = Vec::with_capacity(entries.len());
    for entry in entries {
        let item = entry
            .as_dictionary()
            .ok_or_else(|| invalid_data(mount_point, "Snapshots 项不是字典"))?;
        let name = string_value(item, "SnapshotName", mount_point)?;
        let uuid = string_value(item, "SnapshotUUID", mount_point)?;
        let xid = item
            .get("SnapshotXID")
            .and_then(plist::Value::as_unsigned_integer)
            .ok_or_else(|| invalid_data(mount_point, "快照缺少 SnapshotXID"))?;
        let purgeable = item
            .get("Purgeable")
            .and_then(plist::Value::as_boolean)
            .unwrap_or(false);
        let kind = SpaceSnapshotKind::from_name(&name);
        let timestamp = time_machine_timestamp(&name);
        let created_unix = timestamp.and_then(local_timestamp_to_unix);
        let reference_command =
            timestamp.map(|stamp| format!("tmutil deletelocalsnapshots {stamp}"));
        snapshots.push(SpaceApfsSnapshot {
            name,
            uuid,
            xid,
            created_unix,
            purgeable,
            kind,
            kind_label: kind.label().to_owned(),
            reference_command,
        });
    }
    snapshots.sort_by(|left, right| {
        right
            .created_unix
            .cmp(&left.created_unix)
            .then_with(|| right.name.cmp(&left.name))
    });
    Ok(SpaceSnapshotReport {
        mount_point: mount_point.to_owned(),
        apfs_supported: true,
        snapshots,
        note: None,
    })
}

/// 把 Time Machine 名称中的本地墙钟时间换算成 Unix 秒。
///
/// `libc::mktime` 会按本机时区与夏令时解释字段；不要用 UTC 公式替代。
pub fn local_timestamp_to_unix(stamp: &str) -> Option<u64> {
    let local = parse_local_timestamp(stamp)?;
    // SAFETY: tm 是全零的 C 结构体，下面逐字段写入合法值，指针在调用期间有效。
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    tm.tm_year = local.year - 1900;
    tm.tm_mon = i32::try_from(local.month).ok()? - 1;
    tm.tm_mday = i32::try_from(local.day).ok()?;
    tm.tm_hour = i32::try_from(local.hour).ok()?;
    tm.tm_min = i32::try_from(local.minute).ok()?;
    tm.tm_sec = i32::try_from(local.second).ok()?;
    tm.tm_isdst = -1;
    // SAFETY: mktime 只读取并规范化上面填好的 tm；返回值负数表示无法表示。
    let seconds = unsafe { libc::mktime(&mut tm) };
    u64::try_from(seconds).ok()
}

fn string_value(
    dictionary: &plist::Dictionary,
    key: &str,
    mount_point: &str,
) -> Result<String, PlatformError> {
    dictionary
        .get(key)
        .and_then(plist::Value::as_string)
        .map(ToOwned::to_owned)
        .ok_or_else(|| invalid_data(mount_point, &format!("快照缺少 {key}")))
}

fn invalid_data(path: &str, detail: &str) -> PlatformError {
    PlatformError::Io {
        path: PathBuf::from(path),
        source: std::io::Error::new(std::io::ErrorKind::InvalidData, detail.to_owned()),
    }
}

fn mount_point_for(path: &Path) -> PathBuf {
    let Ok(c_path) = CString::new(path.as_os_str().as_bytes()) else {
        return path.to_path_buf();
    };
    let mut raw = std::mem::MaybeUninit::<libc::statfs>::uninit();
    // SAFETY: c_path 是有效的 NUL 结尾路径，raw 指向足够大的 statfs 缓冲区。
    let result = unsafe { libc::statfs(c_path.as_ptr(), raw.as_mut_ptr()) };
    if result != 0 {
        return path.to_path_buf();
    }
    // SAFETY: statfs 成功时已初始化 raw，f_mntonname 是内核写入的 NUL 结尾挂载点。
    let raw = unsafe { raw.assume_init() };
    // SAFETY: f_mntonname 由 statfs 填入并以 NUL 结尾。
    let name = unsafe { CStr::from_ptr(raw.f_mntonname.as_ptr()) };
    PathBuf::from(OsStr::from_bytes(name.to_bytes()))
}

#[cfg(test)]
mod tests {
    use super::local_timestamp_to_unix;

    #[test]
    fn local_timestamp_round_trips_through_localtime() {
        let unix = local_timestamp_to_unix("2026-12-13-120000").expect("valid local timestamp");
        let seconds = libc::time_t::try_from(unix).expect("unix seconds fit time_t");
        // SAFETY: tm 是足够大的输出缓冲区，seconds 是有效的 time_t。
        let mut tm: libc::tm = unsafe { std::mem::zeroed() };
        // SAFETY: localtime_r 写入 tm，seconds 与 tm 在调用期间均有效。
        let result = unsafe { libc::localtime_r(&seconds, &mut tm) };
        assert!(!result.is_null());
        assert_eq!(tm.tm_year, 126);
        assert_eq!(tm.tm_mon, 11);
        assert_eq!(tm.tm_mday, 13);
        assert_eq!(tm.tm_hour, 12);
        assert_eq!(tm.tm_min, 0);
        assert_eq!(tm.tm_sec, 0);
    }
}
