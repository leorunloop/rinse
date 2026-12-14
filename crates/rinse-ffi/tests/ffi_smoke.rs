//! C ABI 冒烟测试：走真实的导出函数（`CString` 传入 / `CStr` 读回 / `rinse_string_free` 释放），
//! 守住指针与所有权的约定、失败路径，以及返回的 JSON 仍是文档里的那份契约。
//!
//! 用例本身的行为（选档、扫描、裁定）由 `rinse-engine` 与 `rinse-core` 的测试覆盖，这里不重复。

#![expect(unsafe_code, reason = "测试的就是 C ABI，必须经由裸指针调用")]
#![expect(
    clippy::expect_used,
    reason = "辅助函数里的前置条件不成立时测试没有继续的意义"
)]

use std::ffi::{CStr, CString, c_char};
use std::path::Path;
use std::time::Duration;

use rinse_core::SCHEMA_VERSION;
use rinse_ffi::{
    rinse_apply_json, rinse_list_apps_json, rinse_orphans_scan_json, rinse_rollback_json,
    rinse_sample_json, rinse_scan_json, rinse_status_json, rinse_string_free,
    rinse_uninstall_apply_json, rinse_uninstall_record_privileged_json,
    rinse_uninstall_record_privileged_rollback_json, rinse_uninstall_rollback_json,
    rinse_uninstall_scan_json,
};
use rinse_testkit::FixtureHome;
use serde_json::Value;

/// 三个返回 JSON 的导出函数签名相同。
type JsonEntry = unsafe extern "C" fn(*const c_char) -> *mut c_char;

/// 经由 C ABI 调用一次，返回解析后的 JSON；`None` 表示 C 侧返回了空指针。
///
/// `argument` 为 `None` 时传空指针。
fn call(entry: JsonEntry, argument: Option<&str>) -> Option<Value> {
    let c_argument = argument.map(|text| CString::new(text).expect("参数里不能有 NUL 字节"));
    let pointer = c_argument
        .as_ref()
        .map_or(std::ptr::null(), |text| text.as_ptr());
    // SAFETY: `pointer` 要么是空指针，要么指向 `c_argument` 持有的、以 NUL 结尾的字符串，
    // 后者活到本函数结束。
    let raw = unsafe { entry(pointer) };
    if raw.is_null() {
        return None;
    }
    // SAFETY: 非空返回值按约定是 NUL 结尾的字符串，由库分配、尚未释放。
    let text = unsafe { CStr::from_ptr(raw) }
        .to_str()
        .expect("响应必须是 UTF-8")
        .to_owned();
    // SAFETY: `raw` 来自上面的调用且只在这里释放一次，之后不再使用。
    unsafe { rinse_string_free(raw) };

    Some(serde_json::from_str(&text).expect("C ABI 返回值必须是可解析的 JSON"))
}

fn call_with_home(entry: JsonEntry, home: &Path) -> Option<Value> {
    call(entry, Some(&home.to_string_lossy()))
}

/// 拼一个扫描请求，避免手写 JSON 转义。
fn scan_request(home: &Path, panel: &str) -> String {
    serde_json::json!({
        "home": home.to_string_lossy(),
        "panel": panel,
        "walker": "portable",
        "max_seconds": 30_u64,
    })
    .to_string()
}

#[test]
fn abi_version_is_nine() {
    // 2：sample；3：apply/rollback；4：软件卸载；5：内存诊断；6：空间透视；7：空间清理；8：重复文件；9：快照与诊断。
    assert_eq!(rinse_ffi::rinse_abi_version(), 9);
    assert_eq!(rinse_ffi::RINSE_ABI_VERSION, 9);
}

#[test]
fn scan_returns_the_plan_contract() {
    let home = FixtureHome::with_typical_junk();
    let plan = call(rinse_scan_json, Some(&scan_request(home.path(), "quick")))
        .expect("合法请求应返回 JSON");

    assert_eq!(plan["schema_version"], SCHEMA_VERSION);
    assert_eq!(plan["panel"], "quick");
    assert_eq!(plan["dispatch"]["chosen_by"], "user");
    assert!(
        !plan["findings"]
            .as_array()
            .expect("findings 必须是数组")
            .is_empty(),
        "fixture 里有缓存与日志"
    );
    assert!(
        plan["reclaimable_bytes"].as_u64().is_some_and(|n| n > 0),
        "reclaimable_bytes = {}",
        plan["reclaimable_bytes"]
    );
}

#[test]
fn scan_defaults_to_auto_panel_when_the_request_omits_it() {
    let home = FixtureHome::with_typical_junk();
    let request = serde_json::json!({ "home": home.path().to_string_lossy() }).to_string();
    let plan = call(rinse_scan_json, Some(&request)).expect("只有 home 的请求也应成功");

    assert_eq!(plan["dispatch"]["chosen_by"], "auto");
    assert_eq!(plan["scan"]["walker"], "fast", "walker 省略时用快遍历");
}

#[test]
fn invalid_scan_requests_return_null() {
    assert!(call(rinse_scan_json, None).is_none(), "空指针");
    assert!(call(rinse_scan_json, Some("这不是 JSON")).is_none());
    assert!(
        call(rinse_scan_json, Some(r#"{"panel":"quick"}"#)).is_none(),
        "缺少 home"
    );
    assert!(
        call(
            rinse_scan_json,
            Some(r#"{"home":"relative/path","panel":"quick"}"#)
        )
        .is_none(),
        "home 不是绝对路径"
    );
    assert!(
        call(
            rinse_scan_json,
            Some(r#"{"home":"/Users/nobody","panel":"turbo"}"#)
        )
        .is_none(),
        "未知面板"
    );
}

#[test]
fn non_utf8_arguments_return_null() {
    let invalid = CString::new(vec![0xff, 0xfe]).expect("没有内嵌的 NUL");
    for entry in [
        rinse_scan_json as JsonEntry,
        rinse_status_json,
        rinse_sample_json,
    ] {
        // SAFETY: `invalid` 是以 NUL 结尾的 C 字符串，活到循环结束。
        let raw = unsafe { entry(invalid.as_ptr()) };
        assert!(raw.is_null(), "非 UTF-8 输入必须返回空指针");
    }
}

#[test]
fn freeing_null_is_a_noop() {
    // SAFETY: 约定明确允许对空指针调用。
    unsafe { rinse_string_free(std::ptr::null_mut()) };
}

#[test]
fn status_is_instant_and_has_the_documented_shape() {
    let home = FixtureHome::empty();
    let status = call_with_home(rinse_status_json, home.path()).expect("status 读取不应失败");

    assert_eq!(status["schema_version"], SCHEMA_VERSION);
    // 顶层字段集是契约：`cpu` 在瞬时读数里是 null，但键必须存在。
    for key in ["home", "cpu", "disk", "memory", "full_disk_access"] {
        assert!(status.get(key).is_some(), "缺少字段 {key}");
    }
    assert!(
        status["cpu"].is_null(),
        "瞬时读数不能编造 CPU：{}",
        status["cpu"]
    );
    assert!(status["disk"]["important_available_bytes"].is_u64());
    assert!(status["memory"]["compressed_bytes"].is_u64());
}

#[test]
fn status_accepts_null_and_empty_home_as_the_current_user() {
    for home in [None, Some("")] {
        let status = call(rinse_status_json, home).expect("应退回当前用户的 home");
        assert!(
            status["home"].as_str().is_some_and(|home| !home.is_empty()),
            "home = {}",
            status["home"]
        );
    }
}

#[test]
fn relative_home_is_rejected() {
    for entry in [rinse_status_json as JsonEntry, rinse_sample_json] {
        assert!(
            call(entry, Some("relative/path")).is_none(),
            "相对路径必须返回空指针"
        );
    }
}

#[test]
fn sample_reports_cpu_only_from_the_second_call() {
    let home = FixtureHome::empty();
    // 第一次没有可以求差的基准：cpu 必须是 null（不是 0%）。
    let first = call_with_home(rinse_sample_json, home.path()).expect("第一次应返回 JSON");
    assert!(
        first["cpu"].is_null(),
        "首次采样应为 null：{}",
        first["cpu"]
    );

    std::thread::sleep(Duration::from_millis(1100));
    let second = call_with_home(rinse_sample_json, home.path()).expect("第二次应返回 JSON");
    let cpu = &second["cpu"];
    assert!(cpu.is_object(), "第二次必须给出 CPU 百分比：{cpu}");
    let sum: f64 = [
        "user_percent",
        "system_percent",
        "idle_percent",
        "nice_percent",
    ]
    .iter()
    .map(|key| cpu[*key].as_f64().expect("四态百分比都必须是数字"))
    .sum();
    assert!(
        (sum - 100.0).abs() < 1e-6,
        "四态之和必须是 100%，实际 {sum}"
    );
    assert!(
        cpu["window_ms"].as_u64().is_some_and(|ms| ms >= 900),
        "窗口应至少 900 ms：{cpu}"
    );
    // 采样不影响其它读数。
    assert!(
        second["disk"]["total_bytes"]
            .as_u64()
            .is_some_and(|n| n > 0)
    );
}

// ── ABI 3：清理与撤销 ─────────────────────────────────────────────────────

/// 造一份「可清理」的夹具：一个够大的缓存目录，plan 会把它选进 selected。
fn cleanable_home() -> FixtureHome {
    let home = FixtureHome::empty();
    home.write_file("Library/Caches/Google/blob.bin", 2 * 1024 * 1024);
    home
}

fn apply_request(home: &Path, finding_id: &str, path: &Path, risk: &str) -> String {
    serde_json::json!({
        "home": home.to_str().expect("home 是 UTF-8"),
        "scope_label": "全部",
        "allow_caution": false,
        "items": [{
            "finding_id": finding_id,
            "path": path.to_str().expect("path 是 UTF-8"),
            "bytes": 2_097_152_u64,
            "risk": risk,
            "action": "move_to_trash",
        }],
    })
    .to_string()
}

#[test]
fn apply_and_rollback_round_trip_through_the_abi() {
    let home = cleanable_home();
    let target = home.path().join("Library/Caches/Google");

    let report = call(
        rinse_apply_json,
        Some(&apply_request(
            home.path(),
            "user-caches-xyz",
            &target,
            "safe",
        )),
    )
    .expect("合法清理请求应返回 JSON");

    assert_eq!(report["schema_version"], SCHEMA_VERSION);
    assert_eq!(
        report["trashed_count"], 1,
        "outcomes: {}",
        report["outcomes"]
    );
    assert_eq!(report["skipped_count"], 0);
    assert_eq!(report["failed_count"], 0);
    assert!(!target.exists(), "目标应已被移入废纸篓");

    let batch_id = report["batch_id"].as_str().expect("batch_id").to_owned();
    assert!(!batch_id.is_empty());
    assert!(
        report["journal_path"]
            .as_str()
            .expect("journal_path")
            .contains("Rinse/journals"),
        "journal 应落在约定目录"
    );

    // 撤销：逆序放回，JSON 往返闭环。
    let rollback_request = serde_json::json!({
        "home": home.path().to_str().expect("home 是 UTF-8"),
        "batch_id": batch_id,
    })
    .to_string();
    let rolled = call(rinse_rollback_json, Some(&rollback_request)).expect("应返回 JSON");

    assert_eq!(rolled["schema_version"], SCHEMA_VERSION);
    assert_eq!(rolled["restored_count"], 1);
    assert_eq!(rolled["skipped_count"], 0);
    assert!(target.exists(), "文件应已放回原路径");
    assert!(target.join("blob.bin").exists());
}

#[test]
fn apply_refuses_high_risk_items_without_failing_the_call() {
    let home = cleanable_home();
    let target = home.path().join("Library/Caches/Google");

    let report = call(
        rinse_apply_json,
        Some(&apply_request(home.path(), "trash-item", &target, "high")),
    )
    .expect("High 项是被跳过，不是整批失败");

    assert_eq!(report["trashed_count"], 0);
    assert_eq!(report["skipped_count"], 1);
    assert!(target.exists(), "High 项绝不能被动过");
}

#[test]
fn rollback_rejects_a_traversing_batch_id() {
    let home = cleanable_home();
    let request = serde_json::json!({
        "home": home.path().to_str().expect("home 是 UTF-8"),
        "batch_id": "../escape",
    })
    .to_string();

    assert!(
        call(rinse_rollback_json, Some(&request)).is_none(),
        "含 ../ 的批次 id 必须返回空指针"
    );
}

#[test]
fn apply_rejects_malformed_requests() {
    assert!(call(rinse_apply_json, None).is_none(), "空指针应失败");
    assert!(call(rinse_apply_json, Some("不是 JSON")).is_none());
    let missing_home =
        serde_json::json!({ "scope_label": "全部", "allow_caution": false, "items": [] })
            .to_string();
    assert!(
        call(rinse_apply_json, Some(&missing_home)).is_none(),
        "缺 home 应失败"
    );
}

// ── ABI 4：软件卸载 ───────────────────────────────────────────────────────

#[test]
fn uninstall_entries_reject_null_and_invalid_json() {
    for entry in [
        rinse_uninstall_scan_json as JsonEntry,
        rinse_uninstall_apply_json,
        rinse_uninstall_record_privileged_json,
        rinse_uninstall_rollback_json,
        rinse_uninstall_record_privileged_rollback_json,
    ] {
        assert!(call(entry, None).is_none(), "空指针必须返回 null");
        assert!(
            call(entry, Some("不是 JSON")).is_none(),
            "非法 JSON 必须返回 null"
        );
    }
    assert!(
        call(rinse_list_apps_json, None).is_some(),
        "空 home 表示当前用户"
    );
    assert!(
        call(rinse_orphans_scan_json, None).is_some(),
        "空 home 表示当前用户"
    );
}

#[test]
fn uninstall_apply_record_and_rollback_round_trip() {
    let home = FixtureHome::empty();
    let target = home.create_dir("Library/Caches/com.example.uninstall");
    let request = serde_json::json!({
        "home": home.path().to_string_lossy(),
        "scope_label": "Demo",
        "items": [{
            "item_id": "uninstall-caches-demo",
            "path": target.to_string_lossy(),
            "category": "caches",
            "bytes": 1_u64,
            "requires_admin": false,
            "confidence": "exact",
        }],
        "pkg_receipt_ids": [],
    })
    .to_string();
    let report = call(rinse_uninstall_apply_json, Some(&request)).expect("卸载请求应成功");
    assert_eq!(report["schema_version"], SCHEMA_VERSION);
    assert_eq!(report["trashed_count"], 1);
    assert_eq!(
        report["pending_privileged"].as_array().expect("数组").len(),
        0
    );
    assert!(!target.exists());

    let batch_id = report["batch_id"].as_str().expect("batch_id").to_owned();
    let record = serde_json::json!({
        "home": home.path().to_string_lossy(),
        "batch_id": batch_id,
        "outcomes": [],
    })
    .to_string();
    let merged =
        call(rinse_uninstall_record_privileged_json, Some(&record)).expect("合并空提权结果应成功");
    assert_eq!(merged["trashed_count"], 1);

    let rollback = serde_json::json!({
        "home": home.path().to_string_lossy(),
        "batch_id": batch_id,
    })
    .to_string();
    let rolled = call(rinse_uninstall_rollback_json, Some(&rollback)).expect("回滚应成功");
    assert_eq!(rolled["restored_count"], 1);
    assert!(target.exists(), "目录应被放回");

    let record_rb = serde_json::json!({
        "home": home.path().to_string_lossy(),
        "batch_id": batch_id,
        "outcomes": [],
    })
    .to_string();
    let merged_rb = call(
        rinse_uninstall_record_privileged_rollback_json,
        Some(&record_rb),
    )
    .expect("合并空提权回滚结果应成功");
    assert_eq!(merged_rb["restored_count"], 1);
}
