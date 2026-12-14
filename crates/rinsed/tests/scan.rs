//! `rinsed --once` 的真实进程退出码与摘要落盘测试。

#![expect(
    clippy::expect_used,
    reason = "辅助函数里的前置条件不成立时测试没有继续的意义"
)]

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn fixture(label: &str) -> PathBuf {
    let home = std::env::temp_dir().join(format!(
        "rinsed-test-{}-{}-{}",
        label,
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .expect("time")
            .as_nanos()
    ));
    fs::create_dir_all(home.join("Library/Application Support/Rinse")).expect("dir");
    home
}

fn write_config(home: &Path, enabled: bool) {
    let json = format!(
        "{{\"schema_version\":1,\"default_panel\":\"auto\",\"excluded_paths\":[],\
         \"sound_enabled\":true,\"schedule\":{{\"enabled\":{enabled},\"interval_hours\":168,\
         \"panel\":\"standard\"}}}}"
    );
    fs::write(
        home.join("Library/Application Support/Rinse/config.json"),
        json,
    )
    .expect("config");
}

fn run(home: &Path, force: bool) -> std::process::Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_rinsed"));
    command.args(["--once", "--home"]).arg(home);
    if force {
        command.arg("--force");
    }
    command.output().expect("run")
}

fn plan_path(home: &Path) -> PathBuf {
    home.join("Library/Application Support/Rinse/pending_plan.json")
}

#[test]
fn disabled_exits_zero_without_plan() {
    let home = fixture("disabled");
    write_config(&home, false);
    let output = run(&home, false);
    assert!(output.status.success());
    assert!(!plan_path(&home).exists());
}

#[test]
fn enabled_writes_plan_and_exits_zero() {
    let home = fixture("enabled");
    write_config(&home, true);
    let output = run(&home, false);
    assert!(output.status.success());
    let text = fs::read_to_string(plan_path(&home)).expect("plan");
    assert!(text.contains("\"schema_version\": 1"));
    assert!(text.contains("\"dismissed\": false"));
    assert!(text.contains("\"resolved_panel\": \"standard\""));
}

#[test]
fn force_writes_plan_when_disabled() {
    let home = fixture("force");
    write_config(&home, false);
    let output = run(&home, true);
    assert!(output.status.success());
    assert!(plan_path(&home).exists());
}
