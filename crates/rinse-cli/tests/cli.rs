//! 端到端 CLI 测试：真实启动 `rinse` 二进制，用 `RINSE_HOME` 指向隔离的 fixture home。
//!
//! fixture 放在 workspace 的 `target/tmp`：属于构建产物，不写用户目录、不依赖具体 `$TMPDIR`，
//! `cargo clean` 时一并清掉。`rinse_core::scope` 只要求 home 健全且 finding 在 home 之内。

use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use serde_json::Value;

/// `cargo test` 会把这个二进制路径注入环境变量。
const BIN: &str = env!("CARGO_BIN_EXE_rinse");

fn fixture_root() -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/tmp/rinse-cli-fixtures");
    std::fs::create_dir_all(&root).expect("创建 fixture 根目录失败");
    std::fs::canonicalize(&root).expect("规范化 fixture 根目录失败")
}

/// 造一个 home：`Library/Caches/big`（4 MiB 缓存）+ `Library/Logs/diag`（2 MiB 日志）
/// + 一个 100 KiB 的小目录（低于 1 MiB 阈值，应进 skipped）。
fn fixture_home() -> tempfile::TempDir {
    let home = tempfile::Builder::new()
        .prefix("home-")
        .tempdir_in(fixture_root())
        .expect("创建 fixture home 失败");

    let caches = home.path().join("Library/Caches/big");
    std::fs::create_dir_all(&caches).expect("创建 Library/Caches/big 失败");
    for index in 0..2 {
        let file = caches.join(format!("blob-{index}.bin"));
        std::fs::write(file, vec![0_u8; 2 * 1024 * 1024]).expect("写入缓存文件失败");
    }

    let small = home.path().join("Library/Caches/small");
    std::fs::create_dir_all(&small).expect("创建 Library/Caches/small 失败");
    std::fs::write(small.join("tiny.bin"), vec![0_u8; 100 * 1024]).expect("写入小文件失败");

    let logs = home.path().join("Library/Logs/diag");
    std::fs::create_dir_all(&logs).expect("创建 Library/Logs/diag 失败");
    std::fs::write(logs.join("app.log"), vec![1_u8; 2 * 1024 * 1024]).expect("写入日志文件失败");

    home
}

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

fn expect_json(output: &Output) -> Value {
    assert!(
        output.status.success(),
        "命令失败（exit={:?}），stderr：\n{}",
        output.status.code(),
        stderr_text(output)
    );
    serde_json::from_slice(&output.stdout)
        .unwrap_or_else(|err| panic!("stdout 不是合法 JSON：{err}\n{}", stdout_text(output)))
}

#[test]
fn status_json_has_the_documented_shape() {
    let home = fixture_home();
    let output = run(home.path(), &["status", "--json"]);
    let json = expect_json(&output);

    assert_eq!(json["schema_version"].as_u64(), Some(2));
    for key in ["home", "cpu", "disk", "memory", "full_disk_access"] {
        assert!(json.get(key).is_some(), "status JSON 缺少字段 {key}");
    }
    assert!(json["home"].as_str().is_some(), "home 必须是字符串");

    // 默认路径必须真采样一次 CPU：窗口 ≥ 500 ms，四态百分比之和约 100%。
    let cpu = &json["cpu"];
    assert!(cpu.is_object(), "默认 status 应包含 CPU 采样：{cpu:?}");
    assert!(
        cpu["window_ms"].as_u64().unwrap_or(0) >= 500,
        "window_ms = {cpu:?}"
    );
    assert!(cpu["cores"].as_u64().unwrap_or(0) > 0, "cores = {cpu:?}");
    let sum: f64 = [
        "user_percent",
        "system_percent",
        "idle_percent",
        "nice_percent",
    ]
    .iter()
    .map(|key| {
        cpu[*key]
            .as_f64()
            .unwrap_or_else(|| panic!("cpu 缺少字段 {key}：{cpu:?}"))
    })
    .sum();
    assert!((sum - 100.0).abs() < 0.01, "四态百分比之和 = {sum}");

    // v2 磁盘：两个可用量并存，旧 free_bytes 已删除。
    let disk = &json["disk"];
    for key in [
        "total_bytes",
        "available_bytes",
        "important_available_bytes",
        "volume",
    ] {
        assert!(disk.get(key).is_some(), "disk 缺少字段 {key}");
    }
    assert!(
        disk.get("free_bytes").is_none(),
        "free_bytes 已从 v2 契约删除"
    );
    assert!(disk["total_bytes"].as_u64().unwrap_or(0) > 0);
    let available = disk["available_bytes"].as_u64().unwrap_or(0);
    let important = disk["important_available_bytes"].as_u64().unwrap_or(0);
    assert!(
        important >= available,
        "important_available_bytes 必须 ≥ available_bytes"
    );

    // v2 内存：四分解 + 内核压力等级，旧 free_percent 已删除。
    let memory = &json["memory"];
    for key in [
        "total_bytes",
        "app_bytes",
        "wired_bytes",
        "compressed_bytes",
        "file_cache_bytes",
        "swap_total_bytes",
        "swap_used_bytes",
        "pressure",
    ] {
        assert!(memory.get(key).is_some(), "memory 缺少字段 {key}");
    }
    assert!(
        memory.get("free_percent").is_none(),
        "free_percent 已从 v2 契约删除"
    );
    let pressure = memory["pressure"].as_str().expect("pressure 必须是字符串");
    assert!(
        ["normal", "warning", "critical", "unknown"].contains(&pressure),
        "pressure = {pressure}"
    );
}

#[test]
fn status_no_cpu_marks_null_and_prints_the_breakdown() {
    let home = fixture_home();
    let json = expect_json(&run(home.path(), &["status", "--no-cpu", "--json"]));
    assert_eq!(json["schema_version"].as_u64(), Some(2));
    assert!(json.get("cpu").is_some(), "cpu 字段必须存在");
    assert!(
        json["cpu"].is_null(),
        "--no-cpu 必须给 null 而不是 0%：{}",
        json["cpu"]
    );

    let human = run(home.path(), &["status", "--no-cpu"]);
    assert!(human.status.success(), "stderr：{}", stderr_text(&human));
    let text = stdout_text(&human);
    for needle in [
        "CPU",
        "未采样",
        "内存",
        "已用：",
        "App：",
        "联动：",
        "被压缩：",
        "文件缓存：",
        "压力：",
        "swap：",
        "磁盘",
        "可用（含可清除）：",
        "其中可清除：",
        "真实可写：",
        "完全磁盘访问：",
    ] {
        assert!(text.contains(needle), "人类输出缺少「{needle}」：\n{text}");
    }
}

#[test]
fn status_human_prints_cpu_window_and_core_count() {
    let home = fixture_home();
    let human = run(home.path(), &["status"]);
    assert!(human.status.success(), "stderr：{}", stderr_text(&human));
    let text = stdout_text(&human);
    for needle in ["使用率：", "窗口", "逻辑核数", "系统：", "用户：", "空闲："]
    {
        assert!(text.contains(needle), "人类输出缺少「{needle}」：\n{text}");
    }
}

#[test]
fn cpu_window_below_platform_minimum_fails_with_actionable_chinese_error() {
    let home = fixture_home();
    let output = run(home.path(), &["status", "--cpu-window-ms", "300"]);
    assert_eq!(
        output.status.code(),
        Some(1),
        "窗口过短必须退出 1，stderr：{}",
        stderr_text(&output)
    );
    let stderr = stderr_text(&output);
    assert!(stderr.contains("最少 500 ms"), "stderr：{stderr}");
    assert!(
        stderr.contains("--no-cpu"),
        "错误信息要给出可执行的退路：{stderr}"
    );
}

#[test]
fn scan_quick_portable_json_lists_findings() {
    let home = fixture_home();
    let output = run(
        home.path(),
        &["scan", "--panel", "quick", "--walker", "portable", "--json"],
    );
    let json = expect_json(&output);

    assert_eq!(json["schema_version"].as_u64(), Some(2));
    assert_eq!(json["panel"].as_str(), Some("quick"));
    assert_eq!(json["dispatch"]["chosen_by"].as_str(), Some("user"));

    let findings = json["findings"].as_array().expect("findings 必须是数组");
    assert!(!findings.is_empty(), "fixture 里应该有缓存与日志 finding");
    assert!(
        json["reclaimable_bytes"].as_u64().unwrap_or(0) > 0,
        "reclaimable_bytes = {:?}",
        json["reclaimable_bytes"]
    );
    // 每条 finding 都要有契约字段，并且路径落在 fixture home 之内（Plan 顶层没有 home 字段）。
    let home_prefix = home.path().to_string_lossy().into_owned();
    for finding in findings {
        for key in ["id", "target", "path", "kind", "bytes", "risk", "note"] {
            assert!(finding.get(key).is_some(), "finding 缺少字段 {key}");
        }
        let path = finding["path"].as_str().expect("path 必须是字符串");
        assert!(path.starts_with(&home_prefix), "finding 越界：{path}");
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
    let home = fixture_home();
    let output = run(
        home.path(),
        &["scan", "--panel", "auto", "--walker", "portable", "--json"],
    );
    let json = expect_json(&output);

    assert_eq!(json["dispatch"]["chosen_by"].as_str(), Some("auto"));
    let reasons = json["dispatch"]["reasons"]
        .as_array()
        .expect("reasons 必须是数组");
    assert!(!reasons.is_empty());
    let panel = json["dispatch"]["panel"]
        .as_str()
        .expect("panel 必须是字符串");
    assert!(
        ["quick", "standard", "heavy", "delicate"].contains(&panel),
        "panel = {panel}"
    );
    assert_eq!(json["panel"].as_str(), Some(panel));
}

#[test]
fn plan_json_carries_dispatch_and_operations_human_prints_them() {
    let home = fixture_home();

    let output = run(home.path(), &["plan", "--panel", "quick", "--json"]);
    let json = expect_json(&output);
    assert_eq!(json["dispatch"]["chosen_by"].as_str(), Some("user"));
    assert_eq!(
        json["dispatch"]["reasons"],
        serde_json::json!(["用户指定档位"])
    );
    assert!(!json["selected"].as_array().expect("selected").is_empty());

    let human = run(home.path(), &["plan", "--panel", "quick"]);
    assert!(human.status.success(), "stderr：{}", stderr_text(&human));
    let text = stdout_text(&human);
    assert!(text.contains("选档：chosen_by = user"), "输出：\n{text}");
    assert!(text.contains("将执行的操作"), "输出：\n{text}");
    assert!(text.contains("移入废纸篓"), "输出：\n{text}");
}

#[test]
fn human_scan_mentions_panel_and_total() {
    let home = fixture_home();
    let output = run(
        home.path(),
        &["scan", "--panel", "quick", "--walker", "portable"],
    );
    assert!(output.status.success(), "stderr：{}", stderr_text(&output));
    let text = stdout_text(&output);
    assert!(text.contains("面板：快洗"), "输出：\n{text}");
    assert!(text.contains("合计可回收"), "输出：\n{text}");
    assert!(text.contains("安全"), "输出：\n{text}");
}

#[test]
fn invalid_panel_exits_with_code_two() {
    let home = fixture_home();
    let output = run(home.path(), &["scan", "--panel", "turbo"]);
    assert_eq!(
        output.status.code(),
        Some(2),
        "非法面板必须由 clap 报错，stderr：{}",
        stderr_text(&output)
    );

    let plan_output = run(home.path(), &["plan", "--panel", "urgent"]);
    assert_eq!(plan_output.status.code(), Some(2));
}

#[test]
fn drain_reports_memory_breakdown_honestly() {
    let home = fixture_home();
    let json = expect_json(&run(home.path(), &["drain", "--json"]));

    assert_eq!(json["schema_version"].as_u64(), Some(2));
    let memory = json["memory"].as_object().expect("memory 必须是对象");
    for key in [
        "total_bytes",
        "app_bytes",
        "wired_bytes",
        "compressed_bytes",
        "file_cache_bytes",
        "swap_total_bytes",
        "swap_used_bytes",
        "pressure",
    ] {
        assert!(memory.contains_key(key), "memory 缺少字段 {key}");
    }
    assert!(
        !memory.contains_key("free_percent"),
        "free_percent 已从 v2 契约删除"
    );

    let notes = json["notes"].as_array().expect("notes 必须是数组");
    assert!(!notes.is_empty());
    assert!(
        notes.iter().any(|note| note
            .as_str()
            .unwrap_or_default()
            .contains("没有公开的系统级内存释放 API")),
        "notes = {notes:?}"
    );

    // 人类输出要同步新的内存分解，并保留「只报告不释放」的说明。
    let human = run(home.path(), &["drain"]);
    assert!(human.status.success(), "stderr：{}", stderr_text(&human));
    let text = stdout_text(&human);
    for needle in [
        "已用：",
        "App：",
        "联动：",
        "被压缩：",
        "文件缓存：",
        "压力：",
        "swap：",
        "没有公开的系统级内存释放 API",
    ] {
        assert!(text.contains(needle), "人类输出缺少「{needle}」：\n{text}");
    }
}

#[test]
fn spin_bundle_id_json_is_read_only_report() {
    let home = fixture_home();
    let json = expect_json(&run(
        home.path(),
        &["spin", "--bundle-id", "com.apple.Safari", "--json"],
    ));

    assert_eq!(json["schema_version"].as_u64(), Some(2));
    assert_eq!(json["bundle_id"].as_str(), Some("com.apple.Safari"));
    assert!(json["candidates"].as_array().is_some());
    assert_eq!(json["total_bytes"].as_u64(), Some(0));
    assert_eq!(json["notes"].as_array().map(Vec::len), Some(2));
}
