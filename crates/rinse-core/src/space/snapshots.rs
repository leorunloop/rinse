//! APFS 本地快照与空间诊断的只读契约。
//!
//! 本模块只描述平台层解析后的数据，不调用任何命令，也不包含删除或修改快照的入口。

use serde::{Deserialize, Serialize};

/// 本地快照的归属类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceSnapshotKind {
    /// Time Machine 本地快照。
    TimeMachine,
    /// 系统更新或启动快照。
    SystemUpdate,
    /// 其他 APFS 本地快照。
    Other,
}

impl SpaceSnapshotKind {
    /// 从快照完整名称推断归属。
    pub fn from_name(name: &str) -> Self {
        if name.starts_with("com.apple.TimeMachine.") {
            Self::TimeMachine
        } else if name.contains("com.apple.os.update") || name.contains("com.apple.bless") {
            Self::SystemUpdate
        } else {
            Self::Other
        }
    }

    /// 界面展示的中文或产品名。
    pub fn label(self) -> &'static str {
        match self {
            Self::TimeMachine => "Time Machine",
            Self::SystemUpdate => "系统更新",
            Self::Other => "本地快照",
        }
    }
}

/// 一个 APFS 本地快照的只读摘要。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceApfsSnapshot {
    /// 快照完整名称。
    pub name: String,
    /// 快照 UUID。
    pub uuid: String,
    /// APFS 事务 ID。
    pub xid: u64,
    /// 从名称时间戳推导的 Unix 秒。
    pub created_unix: Option<u64>,
    /// 是否可由系统自动清除。
    pub purgeable: bool,
    /// 快照归属类型。
    pub kind: SpaceSnapshotKind,
    /// 归属类型的展示文案。
    pub kind_label: String,
    /// 仅供用户复制的只读参考命令；不是 Rinse 的执行入口。
    pub reference_command: Option<String>,
}

/// 当前卷的 APFS 本地快照报告。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceSnapshotReport {
    /// 查询的挂载点。
    pub mount_point: String,
    /// 当前卷是否支持 APFS 本地快照。
    pub apfs_supported: bool,
    /// 快照列表，按创建时间与名称降序。
    pub snapshots: Vec<SpaceApfsSnapshot>,
    /// 降级或空结果的温和说明。
    pub note: Option<String>,
}

/// 启发式空间诊断的只读结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceInsightReport {
    /// 使用的策略标识。
    pub policy: String,
    /// 一行诊断摘要。
    pub headline: String,
    /// 口径与边界说明。
    pub notes: Vec<String>,
}

/// 从 Time Machine 名称中提取可安全复制的日期时间戳。
///
/// 返回值只包含数字与连字符，避免把快照名中的任意字符带进终端命令。
pub fn time_machine_timestamp(name: &str) -> Option<&str> {
    let rest = name.strip_prefix("com.apple.TimeMachine.")?;
    let stamp = rest.get(..17)?;
    let bytes = stamp.as_bytes();
    for (index, byte) in bytes.iter().enumerate() {
        let separator = matches!(index, 4 | 7 | 10);
        if separator != (*byte == b'-') {
            return None;
        }
        if !separator && !byte.is_ascii_digit() {
            return None;
        }
    }
    if !matches!(rest.get(17..), Some(".local") | Some(".backup")) {
        return None;
    }
    parse_timestamp(stamp).map(|_| stamp)
}

/// Time Machine 快照名称中的本地墙钟时间。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SpaceLocalTimestamp {
    /// 年。
    pub year: i32,
    /// 月。
    pub month: u32,
    /// 日。
    pub day: u32,
    /// 时。
    pub hour: u32,
    /// 分。
    pub minute: u32,
    /// 秒。
    pub second: u32,
}

/// 解析 `YYYY-MM-DD-HHMMSS` 形式的本地墙钟时间。
pub fn parse_local_timestamp(stamp: &str) -> Option<SpaceLocalTimestamp> {
    if stamp.len() != 17
        || stamp.as_bytes().get(4) != Some(&b'-')
        || stamp.as_bytes().get(7) != Some(&b'-')
        || stamp.as_bytes().get(10) != Some(&b'-')
    {
        return None;
    }
    let year = stamp.get(0..4)?.parse::<i32>().ok()?;
    let month = stamp.get(5..7)?.parse::<u32>().ok()?;
    let day = stamp.get(8..10)?.parse::<u32>().ok()?;
    let hour = stamp.get(11..13)?.parse::<u32>().ok()?;
    let minute = stamp.get(13..15)?.parse::<u32>().ok()?;
    let second = stamp.get(15..17)?.parse::<u32>().ok()?;
    if year < 1970 || !(1..=12).contains(&month) || day == 0 || day > days_in_month(year, month) {
        return None;
    }
    if hour > 23 || minute > 59 || second > 59 {
        return None;
    }
    Some(SpaceLocalTimestamp {
        year,
        month,
        day,
        hour,
        minute,
        second,
    })
}

/// 把 `YYYY-MM-DD-HHMMSS` 换算成 Unix 秒。
pub fn parse_timestamp(stamp: &str) -> Option<u64> {
    let local = parse_local_timestamp(stamp)?;
    let days = days_from_civil(local.year, local.month, local.day);
    let seconds = days * 86_400 + i64::from(local.hour * 3_600 + local.minute * 60 + local.second);
    u64::try_from(seconds).ok()
}

fn days_in_month(year: i32, month: u32) -> u32 {
    match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 if is_leap_year(year) => 29,
        2 => 28,
        _ => 0,
    }
}

fn is_leap_year(year: i32) -> bool {
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

fn days_from_civil(year: i32, month: u32, day: u32) -> i64 {
    let adjusted_year = year - i32::from(month <= 2);
    let era = if adjusted_year >= 0 {
        adjusted_year
    } else {
        adjusted_year - 399
    } / 400;
    let year_of_era = adjusted_year - era * 400;
    let shifted_month = i64::from(month) + if month > 2 { -3 } else { 9 };
    let day_of_year = (153 * shifted_month + 2) / 5 + i64::from(day) - 1;
    let day_of_era = i64::from(year_of_era) * 365 + i64::from(year_of_era) / 4
        - i64::from(year_of_era) / 100
        + day_of_year;
    i64::from(era) * 146_097 + day_of_era - 719_468
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn timestamp_is_converted_to_unix_seconds() {
        assert_eq!(parse_timestamp("2026-12-13-120000"), Some(1_797_163_200));
    }

    #[test]
    fn local_timestamp_exposes_wall_clock_fields() {
        assert_eq!(
            parse_local_timestamp("2026-12-13-120000"),
            Some(SpaceLocalTimestamp {
                year: 2026,
                month: 12,
                day: 13,
                hour: 12,
                minute: 0,
                second: 0,
            })
        );
        assert_eq!(parse_local_timestamp("2026-02-29-120000"), None);
    }

    #[test]
    fn invalid_or_injected_names_do_not_produce_a_command() {
        assert_eq!(
            time_machine_timestamp("com.apple.TimeMachine.2026-13-99-999999.local"),
            None
        );
        assert_eq!(
            time_machine_timestamp("com.apple.TimeMachine.2026-12-13-120000.local; rm -rf /"),
            None
        );
    }

    #[test]
    fn kind_is_derived_from_name_prefix() {
        assert_eq!(
            SpaceSnapshotKind::from_name("com.apple.TimeMachine.2026-12-13-120000.local"),
            SpaceSnapshotKind::TimeMachine
        );
        assert_eq!(
            SpaceSnapshotKind::from_name("com.apple.os.update-123"),
            SpaceSnapshotKind::SystemUpdate
        );
        assert_eq!(
            SpaceSnapshotKind::from_name("com.apple.bless.123"),
            SpaceSnapshotKind::SystemUpdate
        );
        assert_eq!(
            SpaceSnapshotKind::from_name("my.snapshot"),
            SpaceSnapshotKind::Other
        );
    }
}
