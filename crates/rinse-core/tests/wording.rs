//! 「给人看的写法」的共用用例：`fixtures/wording.json` 同时被桌面端的测试读取
//! （`apps/macos/Tests/RinseUITests/SharedWordingTests.swift`），两边因此不会各写各的。
//!
//! 这里核对 `rinse_core::text` 负责的部分：字节、百分比、面板名、内存压力。
//! 风险与类型的中文说法在 `rinse-cli` 的 `labels.rs`，由它自己的测试对着同一份文件核对。

#![expect(
    clippy::expect_used,
    reason = "辅助函数里的前置条件不成立时测试没有继续的意义"
)]

use std::collections::HashMap;

use rinse_core::text::{format_bytes, format_percent, panel_label, pressure_label};
use rinse_core::{Panel, PressureLevel};
use serde::Deserialize;

#[derive(Deserialize)]
struct Wording {
    bytes: Vec<ByteCase>,
    percent: Vec<PercentCase>,
    panel_labels: HashMap<Panel, String>,
    pressure_labels: HashMap<PressureLevel, String>,
}

#[derive(Deserialize)]
struct ByteCase {
    bytes: u64,
    text: String,
}

#[derive(Deserialize)]
struct PercentCase {
    percent: f64,
    text: String,
}

fn wording() -> Wording {
    serde_json::from_str(include_str!("fixtures/wording.json")).expect("共用用例必须是合法 JSON")
}

#[test]
fn bytes_are_written_as_the_shared_cases_say() {
    for case in wording().bytes {
        assert_eq!(format_bytes(case.bytes), case.text, "{} B", case.bytes);
    }
}

#[test]
fn percentages_are_written_as_the_shared_cases_say() {
    for case in wording().percent {
        assert_eq!(format_percent(case.percent), case.text, "{}", case.percent);
    }
}

#[test]
fn every_panel_is_named_as_the_shared_cases_say() {
    let labels = wording().panel_labels;
    assert_eq!(labels.len(), Panel::ALL.len(), "共用用例要覆盖全部面板");
    for (panel, label) in labels {
        assert_eq!(panel_label(panel), label, "{panel}");
    }
}

#[test]
fn every_pressure_level_is_named_as_the_shared_cases_say() {
    let labels = wording().pressure_labels;
    assert_eq!(labels.len(), 4, "共用用例要覆盖全部压力等级");
    for (pressure, label) in labels {
        assert_eq!(pressure_label(pressure), label, "{pressure:?}");
    }
}
