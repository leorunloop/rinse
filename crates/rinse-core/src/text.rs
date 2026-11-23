//! 给人看的写法：字节与百分比的单位口径、面板与内存压力的中文说法，全仓只此一份。
//!
//! JSON 里一律是原始字节（`u64`）与未取整的百分比；这里的函数只用于拼给人读的句子
//! （CLI 输出、`dispatch.reasons`）。
//!
//! 字节用**十进制**单位（1 GB = 10^9 B）、一位小数、`KB` / `MB` / `GB` 大写，与 Finder、
//! 活动监视器、系统设置的写法一致——用户拿系统界面核对时数字要能对上。同一块盘按 GiB
//! 写是 `926.3 GiB`、按 GB 写是 `994.6 GB`，两种写法出现在同一个界面里会被当成对不上。

use crate::model::{Panel, PressureLevel};

const BYTES_PER_KB: u64 = 1_000;
const BYTES_PER_MB: u64 = 1_000_000;
const BYTES_PER_GB: u64 = 1_000_000_000;

/// 从这个值起，按一位小数写成 KB 会进位成 `1000.0 KB`，改用 MB。
const KB_ROLLOVER_BYTES: u64 = 999_950;

/// 从这个值起，按一位小数写成 MB 会进位成 `1000.0 MB`，改用 GB。
const MB_ROLLOVER_BYTES: u64 = 999_950_000;

/// 自适应单位（B / KB / MB / GB），一位小数；不足 1 KB 时写整数字节。
#[must_use]
pub fn format_bytes(bytes: u64) -> String {
    if bytes < BYTES_PER_KB {
        format!("{bytes} B")
    } else if bytes < KB_ROLLOVER_BYTES {
        format!("{:.1} KB", in_unit(bytes, BYTES_PER_KB))
    } else if bytes < MB_ROLLOVER_BYTES {
        format!("{:.1} MB", in_unit(bytes, BYTES_PER_MB))
    } else {
        format!("{:.1} GB", in_unit(bytes, BYTES_PER_GB))
    }
}

/// 固定用 MB、一位小数：给需要纵向对齐、一眼比大小的列表用。
#[must_use]
pub fn format_megabytes(bytes: u64) -> String {
    format!("{:.1} MB", in_unit(bytes, BYTES_PER_MB))
}

/// 百分比，一位小数。入参已经是 0–100 的百分数，不是 0–1 的比例。
#[must_use]
pub fn format_percent(percent: f64) -> String {
    format!("{percent:.1}%")
}

/// 面板的中文名（洗衣机面板语义）。
#[must_use]
pub const fn panel_label(panel: Panel) -> &'static str {
    match panel {
        Panel::Quick => "快洗",
        Panel::Standard => "标准洗",
        Panel::Heavy => "强力洗",
        Panel::Delicate => "轻柔洗",
    }
}

/// 内存压力等级的中文说法。
///
/// `Critical` 用「危急」而不是「紧张」：后者听起来像「可用空间紧张」这类容量描述，
/// 会让人误以为压力是算出来的百分比；内核实际报的是等级。
#[must_use]
pub const fn pressure_label(pressure: PressureLevel) -> &'static str {
    match pressure {
        PressureLevel::Normal => "正常",
        PressureLevel::Warning => "偏高",
        PressureLevel::Critical => "危急",
        PressureLevel::Unknown => "未知",
    }
}

fn in_unit(bytes: u64, bytes_per_unit: u64) -> f64 {
    bytes as f64 / bytes_per_unit as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bytes_pick_the_unit_by_magnitude() {
        let cases = [
            (0, "0 B"),
            (999, "999 B"),
            (1_000, "1.0 KB"),
            (500_000, "500.0 KB"),
            (1_000_000, "1.0 MB"),
            (512_000_000, "512.0 MB"),
            (1_000_000_000, "1.0 GB"),
            (38_654_705_664, "38.7 GB"),
            (994_610_155_520, "994.6 GB"),
        ];
        for (bytes, expected) in cases {
            assert_eq!(format_bytes(bytes), expected, "{bytes} B");
        }
    }

    #[test]
    fn bytes_near_a_unit_boundary_roll_over_instead_of_printing_1000() {
        let cases = [
            (999_949, "999.9 KB"),
            (999_950, "1.0 MB"),
            (999_999, "1.0 MB"),
            (999_949_999, "999.9 MB"),
            (999_950_000, "1.0 GB"),
            (999_999_999, "1.0 GB"),
        ];
        for (bytes, expected) in cases {
            assert_eq!(format_bytes(bytes), expected, "{bytes} B");
        }
    }

    #[test]
    fn megabytes_keep_a_fixed_unit() {
        assert_eq!(format_megabytes(0), "0.0 MB");
        assert_eq!(format_megabytes(512_000), "0.5 MB");
        assert_eq!(format_megabytes(38_654_705_664), "38654.7 MB");
    }

    #[test]
    fn percent_keeps_one_decimal() {
        assert_eq!(format_percent(0.0), "0.0%");
        assert_eq!(format_percent(61.06), "61.1%");
        assert_eq!(format_percent(100.0), "100.0%");
    }

    #[test]
    fn pressure_labels_follow_kernel_levels() {
        assert_eq!(pressure_label(PressureLevel::Normal), "正常");
        assert_eq!(pressure_label(PressureLevel::Warning), "偏高");
        assert_eq!(pressure_label(PressureLevel::Critical), "危急");
        assert_eq!(pressure_label(PressureLevel::Unknown), "未知");
    }
}
