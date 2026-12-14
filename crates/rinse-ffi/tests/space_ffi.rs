//! ABI 9 空间入口的闭环 smoke test。

#![expect(
    unsafe_code,
    reason = "smoke test 必须直接调用 C ABI 并释放返回的字符串"
)]
#![expect(
    clippy::expect_used,
    reason = "测试请求固定无 NUL，响应失败即说明 C ABI 已破坏，直接 panic 便于定位"
)]

use std::ffi::{CStr, CString, c_char};
use std::sync::{Mutex, MutexGuard};
use std::thread::sleep;
use std::time::Duration;

use rinse_testkit::FixtureHome;
use serde_json::Value;

/// 引擎同一时刻只保留一个空间会话，测试必须串行。
static SPACE_TEST_LOCK: Mutex<()> = Mutex::new(());

fn lock_space_tests() -> MutexGuard<'static, ()> {
    SPACE_TEST_LOCK
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

#[test]
fn space_session_round_trip() {
    let _guard = lock_space_tests();
    let home = FixtureHome::empty();
    home.write_file("Downloads/archive.dmg", 2_048);
    home.write_file("Documents/notes.txt", 1_024);

    let start_request = "{\"scope\":{\"kind\":\"custom_path\",\"path\":\"".to_owned()
        + &home.path().to_string_lossy()
        + "\"}}";
    let start = call(&start_request, rinse_ffi::rinse_space_scan_start_json);
    let session_id = start["session_id"].as_str().expect("session id").to_owned();
    assert_eq!(start["status"], "scanning");

    let mut completed = Value::Null;
    for _ in 0..100 {
        let poll = call(
            &format!("{{\"session_id\":\"{session_id}\"}}"),
            rinse_ffi::rinse_space_scan_poll_json,
        );
        if poll["status"] == "completed" {
            completed = poll;
            break;
        }
        assert_ne!(poll["status"], "failed");
        sleep(Duration::from_millis(20));
    }
    assert_eq!(completed["status"], "completed");
    assert!(completed["total_nodes"].as_u64().unwrap_or(0) >= 3);

    let children = call(
        &format!("{{\"session_id\":\"{session_id}\",\"node_id\":0,\"limit\":20}}"),
        rinse_ffi::rinse_space_list_children_json,
    );
    assert!(
        children["entries"]
            .as_array()
            .is_some_and(|items| !items.is_empty())
    );

    let slice = call(
        &format!(
            "{{\"session_id\":\"{session_id}\",\"kind\":\"large_files\",\"min_alloc_bytes\":1,\"limit\":20}}"
        ),
        rinse_ffi::rinse_space_query_slice_json,
    );
    assert!(slice["total_count"].as_u64().unwrap_or(0) >= 1);

    let apply = call(
        &format!("{{\"session_id\":\"{session_id}\",\"node_ids\":[]}}"),
        rinse_ffi::rinse_space_apply_json,
    );
    assert_eq!(apply["apply"]["trashed_count"], 0);
    assert_eq!(apply["pruned_count"], 0);

    let cancelled = call(
        &format!("{{\"session_id\":\"{session_id}\"}}"),
        rinse_ffi::rinse_space_scan_cancel_json,
    );
    assert_eq!(cancelled["session_id"], session_id);

    let freed = call(
        &format!("{{\"session_id\":\"{session_id}\"}}"),
        rinse_ffi::rinse_space_session_free_json,
    );
    assert_eq!(freed["released"], true);
}

#[test]
fn space_insight_and_snapshot_entries_are_read_only_json() {
    let _guard = lock_space_tests();
    let home = FixtureHome::empty();
    home.write_file("Downloads/archive.dmg", 2_048);
    home.write_file("Documents/notes.txt", 1_024);
    let start_request = format!(
        "{{\"scope\":{{\"kind\":\"custom_path\",\"path\":\"{}\"}}}}",
        home.path().to_string_lossy()
    );
    let start = call(&start_request, rinse_ffi::rinse_space_scan_start_json);
    let session_id = start["session_id"].as_str().expect("session id").to_owned();
    let mut completed = false;
    for _ in 0..100 {
        let poll = call(
            &format!("{{\"session_id\":\"{session_id}\"}}"),
            rinse_ffi::rinse_space_scan_poll_json,
        );
        if poll["status"] == "completed" {
            completed = true;
            break;
        }
        sleep(Duration::from_millis(20));
    }
    assert!(completed, "空间扫描未完成");

    let insight = call(
        &format!("{{\"session_id\":\"{session_id}\"}}"),
        rinse_ffi::rinse_space_insight_json,
    );
    assert_eq!(insight["policy"], "heuristic");
    assert!(
        insight["headline"]
            .as_str()
            .is_some_and(|headline| !headline.is_empty())
    );
    assert!(
        insight["notes"]
            .as_array()
            .is_some_and(|notes| !notes.is_empty())
    );

    let snapshots = call("{}", rinse_ffi::rinse_space_snapshots_json);
    assert!(snapshots["mount_point"].as_str().is_some());
    assert!(snapshots["apfs_supported"].is_boolean());
    assert!(snapshots["snapshots"].as_array().is_some());

    let freed = call(
        &format!("{{\"session_id\":\"{session_id}\"}}"),
        rinse_ffi::rinse_space_session_free_json,
    );
    assert_eq!(freed["released"], true);
}

fn call(request: &str, entry: unsafe extern "C" fn(*const c_char) -> *mut c_char) -> Value {
    let request = CString::new(request).expect("请求无 NUL");
    // SAFETY: 请求 CString 在调用期间有效；返回值由 Rust 分配，按约定释放。
    let pointer = unsafe { entry(request.as_ptr()) };
    assert!(!pointer.is_null(), "FFI 返回空指针");
    // SAFETY: 非空返回值来自 `respond`，以 NUL 结尾。
    let text = unsafe { CStr::from_ptr(pointer) }
        .to_str()
        .expect("UTF-8 响应")
        .to_owned();
    // SAFETY: 同一个指针只释放一次。
    unsafe { rinse_ffi::rinse_string_free(pointer) };
    serde_json::from_str(&text).expect("JSON 响应")
}
