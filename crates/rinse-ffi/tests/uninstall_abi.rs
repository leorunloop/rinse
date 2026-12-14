//! ABI 4 软件卸载入口的 C 侧冒烟测试。

#![expect(unsafe_code, reason = "测试的就是 C ABI，必须经由裸指针调用")]
#![expect(
    clippy::expect_used,
    reason = "辅助函数里的前置条件不成立时测试没有继续的意义"
)]

use std::ffi::{CStr, CString, c_char};

use rinse_core::SCHEMA_VERSION;
use rinse_ffi::{
    rinse_list_apps_json, rinse_orphans_scan_json, rinse_string_free, rinse_uninstall_apply_json,
    rinse_uninstall_record_privileged_json, rinse_uninstall_record_privileged_rollback_json,
    rinse_uninstall_rollback_json, rinse_uninstall_scan_json,
};
use rinse_testkit::FixtureHome;
use serde_json::Value;

type JsonEntry = unsafe extern "C" fn(*const c_char) -> *mut c_char;

fn call(entry: JsonEntry, argument: Option<&str>) -> Option<Value> {
    let c_argument = argument.map(|text| CString::new(text).expect("参数里不能有 NUL 字节"));
    let pointer = c_argument
        .as_ref()
        .map_or(std::ptr::null(), |text| text.as_ptr());
    // SAFETY: `pointer` 要么是空指针，要么指向 `c_argument` 持有的、以 NUL 结尾的字符串。
    let raw = unsafe { entry(pointer) };
    if raw.is_null() {
        return None;
    }
    // SAFETY: 非空返回值按约定是 NUL 结尾的字符串，由库分配、尚未释放。
    let text = unsafe { CStr::from_ptr(raw) }
        .to_str()
        .expect("响应必须是 UTF-8")
        .to_owned();
    // SAFETY: `raw` 来自上面的调用且只在这里释放一次。
    unsafe { rinse_string_free(raw) };
    Some(serde_json::from_str(&text).expect("C ABI 返回值必须是可解析的 JSON"))
}

#[test]
fn uninstall_entries_reject_null_and_invalid_json() {
    for entry in [
        rinse_uninstall_scan_json,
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
