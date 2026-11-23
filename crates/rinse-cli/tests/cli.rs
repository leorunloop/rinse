//! 端到端 CLI 测试：真实启动 `rinse` 二进制，用 `RINSE_HOME` 指向隔离的 fixture home。
//!
//! 守的是命令行这一层的契约：子命令与选项、退出码、`--json` 的字段形状、
//! 人类输出里用户会去找的关键字样。

#![expect(
    clippy::expect_used,
    reason = "辅助函数里的前置条件不成立时测试没有继续的意义"
)]

use std::path::Path;
use std::process::{Command, Output};

use rinse_testkit::FixtureHome;
use serde_json::Value;

/// `cargo test` 会把这个二进制的路径注入环境变量。
const BIN: &str = env!("CARGO_BIN_EXE_rinse");

/// `status` / `drain` 里 `memory` 对象的字段集。
const MEMORY_KEYS: [&str; 8] = [
    "total_bytes",
    "app_bytes",
    "wired_bytes",
    "compressed_bytes",
    "file_cache_bytes",
    "swap_total_bytes",
    "swap_used_bytes",
    "pressure",
];

/// 内存分解在人类输出里的各行标题。
const MEMORY_LINES: [&str; 7] = [
    "已用：",
    "App：",
    "联动：",
    "被压缩：",
    "文件缓存：",
    "压力：",
    "swap：",
];

fn run(home: &Path, args: &[&str]) -> Output {
    Command::new(BIN)
        .args(args)
        .env("RINSE_HOME", home)
        .output()
        .expect("启动 rinse 失败")
}

fn stdout_text(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn stderr_text(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

/// 命令必须成功，返回它的 stdout。
fn expect_stdout(output: &Output) -> String {
    assert!(
        output.status.success(),
        "命令失败（exit={:?}），stderr：\n{}",
        output.status.code(),
        stderr_text(output)
    );
    stdout_text(output)
}

/// 命令必须成功，且 stdout 是合法 JSON。
fn expect_json(output: &Output) -> Value {
    let stdout = expect_stdout(output);
    serde_json::from_str(&stdout)
        .unwrap_or_else(|err| panic!("stdout 不是合法 JSON：{err}\n{stdout}"))
}

fn assert_contains_all(text: &str, needles: &[&str]) {
    for needle in needles {
        assert!(text.contains(needle), "输出缺少「{needle}」：\n{text}");
    }
}

fn assert_has_keys(object: &Value, name: &str, keys: &[&str]) {
    for key in keys {
        assert!(object.get(key).is_some(), "{name} 缺少字段 {key}：{object}");
    }
}

#[test]
fn status_json_has_the_documented_shape() {
    let home = FixtureHome::empty();
    let json = expect_json(&run(home.path(), &["status", "--json"]));

    assert_eq!(json["schema_version"], 2);
    assert_has_keys(
        &json,
        "status",
        &["home", "cpu", "disk", "memory", "full_disk_access"],
    );
    assert!(json["home"].is_string(), "home 必须是字符串");

    // 默认路径必须真采样一次 CPU：窗口 ≥ 500 ms，四态百分比之和约 100%。
    let cpu = &json["cpu"];
    assert!(cpu.is_object(), "默认 status 应包含 CPU 采样：{cpu}");
    assert!(
        cpu["window_ms"].as_u64().is_some_and(|ms| ms >= 500),
        "window_ms：{cpu}"
    );
    assert!(cpu["cores"].as_u64().is_some_and(|n| n > 0), "cores：{cpu}");
    let sum: f64 = [
        "user_percent",
        "system_percent",
        "idle_percent",
        "nice_percent",
    ]
    .iter()
    .map(|key| cpu[*key].as_f64().expect("四态百分比都必须是数字"))
    .sum();
    assert!((sum - 100.0).abs() < 0.01, "四态百分比之和 = {sum}");

    let disk = &json["disk"];
    assert_has_keys(
        disk,
        "disk",
        &[
            "total_bytes",
            "available_bytes",
            "important_available_bytes",
            "volume",
        ],
    );
    assert!(disk["total_bytes"].as_u64().is_some_and(|n| n > 0));
    assert!(
        disk["important_available_bytes"].as_u64() >= disk["available_bytes"].as_u64(),
        "含可清除的可用量不能小于真实可写：{disk}"
    );

    let memory = &json["memory"];
    assert_has_keys(memory, "memory", &MEMORY_KEYS);
    let pressure = memory["pressure"].as_str().expect("pressure 必须是字符串");
    assert!(
        ["normal", "warning", "critical", "unknown"].contains(&pressure),
        "pressure = {pressure}"
    );
}

#[test]
fn status_no_cpu_marks_null_and_prints_the_breakdown() {
    let home = FixtureHome::empty();
    let json = expect_json(&run(home.path(), &["status", "--no-cpu", "--json"]));
    assert!(json.get("cpu").is_some(), "cpu 字段必须存在");
    assert!(
        json["cpu"].is_null(),
        "--no-cpu 必须给 null 而不是 0%：{}",
        json["cpu"]
    );

    let text = expect_stdout(&run(home.path(), &["status", "--no-cpu"]));
    assert_contains_all(&text, &["CPU", "未采样", "内存"]);
    assert_contains_all(&text, &MEMORY_LINES);
    assert_contains_all(
        &text,
        &[
            "磁盘",
            "可用（含可清除）：",
            "其中可清除：",
            "真实可写：",
            "完全磁盘访问：",
        ],
    );
}

#[test]
fn status_human_prints_cpu_window_and_core_count() {
    let home = FixtureHome::empty();
    let text = expect_stdout(&run(home.path(), &["status"]));
    assert_contains_all(
        &text,
        &["使用率：", "窗口", "逻辑核数", "系统：", "用户：", "空闲："],
    );
}

#[test]
fn cpu_window_below_the_minimum_fails_with_an_actionable_message() {
    let home = FixtureHome::empty();
    let output = run(home.path(), &["status", "--cpu-window-ms", "300"]);
    let stderr = stderr_text(&output);
    assert_eq!(
        output.status.code(),
        Some(1),
        "窗口过短必须退出 1，stderr：{stderr}"
    );
    assert!(stderr.contains("最少 500 ms"), "stderr：{stderr}");
    assert!(
        stderr.contains("--no-cpu"),
        "错误信息要给出可执行的退路：{stderr}"
    );
}

#[test]
fn scan_quick_portable_json_lists_findings() {
    let home = FixtureHome::with_typical_junk();
    let json = expect_json(&run(
        home.path(),
        &["scan", "--panel", "quick", "--walker", "portable", "--json"],
    ));

    assert_eq!(json["schema_version"], 2);
    assert_eq!(json["panel"], "quick");
    assert_eq!(json["dispatch"]["chosen_by"], "user");
    assert_eq!(json["scan"]["walker"], "portable");

    let findings = json["findings"].as_array().expect("findings 必须是数组");
    assert!(!findings.is_empty(), "fixture 里有缓存与日志");
    assert!(
        json["reclaimable_bytes"].as_u64().is_some_and(|n| n > 0),
        "reclaimable_bytes = {}",
        json["reclaimable_bytes"]
    );
    // 每条 finding 都要有契约字段，并且路径落在 fixture home 之内（Plan 顶层没有 home 字段）。
    let home_prefix = home.path().to_string_lossy();
    for finding in findings {
        assert_has_keys(
            finding,
            "finding",
            &["id", "target", "path", "kind", "bytes", "risk", "note"],
        );
        let path = finding["path"].as_str().expect("path 必须是字符串");
        assert!(path.starts_with(&*home_prefix), "finding 越界：{path}");
    }
    // 100 KiB 的目录低于 1 MiB 阈值，必须进 skipped。
    assert!(
        !json["skipped"]
            .as_array()
            .expect("skipped 必须是数组")
            .is_empty(),
        "小目录应被阈值过滤进 skipped"
    );
}

#[test]
fn auto_panel_is_attributed_to_the_policy() {
    let home = FixtureHome::with_typical_junk();
    let json = expect_json(&run(
        home.path(),
        &["scan", "--panel", "auto", "--walker", "portable", "--json"],
    ));

    assert_eq!(json["dispatch"]["chosen_by"], "auto");
    assert!(
        !json["dispatch"]["reasons"]
            .as_array()
            .expect("reasons 必须是数组")
            .is_empty()
    );
    let panel = json["dispatch"]["panel"]
        .as_str()
        .expect("panel 必须是字符串");
    assert!(
        ["quick", "standard", "heavy", "delicate"].contains(&panel),
        "panel = {panel}"
    );
    assert_eq!(json["panel"], panel);
}

#[test]
fn plan_json_carries_dispatch_and_the_human_form_previews_operations() {
    let home = FixtureHome::with_typical_junk();

    let json = expect_json(&run(home.path(), &["plan", "--panel", "quick", "--json"]));
    assert_eq!(json["dispatch"]["chosen_by"], "user");
    assert_eq!(
        json["dispatch"]["reasons"],
        serde_json::json!(["用户指定档位"])
    );
    assert!(!json["selected"].as_array().expect("selected").is_empty());

    let text = expect_stdout(&run(home.path(), &["plan", "--panel", "quick"]));
    assert_contains_all(
        &text,
        &[
            "选档：chosen_by = user",
            "阈值：最小 1.0 MB",
            "将执行的操作",
            "移入废纸篓",
        ],
    );
}

#[test]
fn human_scan_mentions_panel_total_and_risk() {
    let home = FixtureHome::with_typical_junk();
    let text = expect_stdout(&run(
        home.path(),
        &["scan", "--panel", "quick", "--walker", "portable"],
    ));
    assert_contains_all(&text, &["面板：快洗", "合计可回收", "安全"]);
}

#[test]
fn invalid_panel_exits_with_code_two() {
    let home = FixtureHome::empty();
    for args in [["scan", "--panel", "turbo"], ["plan", "--panel", "urgent"]] {
        let output = run(home.path(), &args);
        assert_eq!(
            output.status.code(),
            Some(2),
            "非法面板必须由 clap 报错，stderr：{}",
            stderr_text(&output)
        );
    }
}

#[test]
fn spin_requires_exactly_one_target() {
    let home = FixtureHome::empty();
    let output = run(home.path(), &["spin"]);
    assert_eq!(
        output.status.code(),
        Some(2),
        "缺少 --bundle-id / --app 属于参数错误，stderr：{}",
        stderr_text(&output)
    );
}

#[test]
fn drain_reports_memory_breakdown_honestly() {
    let home = FixtureHome::empty();
    let json = expect_json(&run(home.path(), &["drain", "--json"]));

    assert_eq!(json["schema_version"], 2);
    assert_has_keys(&json["memory"], "memory", &MEMORY_KEYS);
    let notes = json["notes"].as_array().expect("notes 必须是数组");
    assert!(
        notes.iter().any(|note| note
            .as_str()
            .is_some_and(|note| note.contains("没有公开的系统级内存释放 API"))),
        "notes = {notes:?}"
    );

    // 人类输出要带同样的内存分解，并保留「只报告不释放」的说明。
    let text = expect_stdout(&run(home.path(), &["drain"]));
    assert_contains_all(&text, &MEMORY_LINES);
    assert_contains_all(&text, &["没有公开的系统级内存释放 API"]);
}

#[test]
fn spin_bundle_id_json_is_a_read_only_report() {
    let home = FixtureHome::empty();
    let json = expect_json(&run(
        home.path(),
        &["spin", "--bundle-id", "com.apple.Safari", "--json"],
    ));

    assert_eq!(json["schema_version"], 2);
    assert_eq!(json["bundle_id"], "com.apple.Safari");
    assert_eq!(json["candidates"], serde_json::json!([]));
    assert_eq!(json["total_bytes"], 0);
    assert_eq!(json["notes"].as_array().map(Vec::len), Some(2));
}

#[test]
fn spin_lists_residue_with_its_category() {
    let home = FixtureHome::empty();
    home.write_file("Library/Preferences/com.example.demo.plist", 5);
    let json = expect_json(&run(
        home.path(),
        &["spin", "--bundle-id", "com.example.demo", "--json"],
    ));

    let candidates = json["candidates"]
        .as_array()
        .expect("candidates 必须是数组");
    assert_eq!(candidates.len(), 1, "{candidates:?}");
    assert_eq!(candidates[0]["category"], "preferences");
    assert_eq!(candidates[0]["bytes"], 5);

    let text = expect_stdout(&run(
        home.path(),
        &["spin", "--bundle-id", "com.example.demo"],
    ));
    assert_contains_all(&text, &["偏好设置", "com.example.demo.plist"]);
}
