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
use rinse_ffi::{rinse_sample_json, rinse_scan_json, rinse_status_json, rinse_string_free};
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
fn abi_version_is_two() {
    // ABI 2 是因为新增了 rinse_sample_json；它与 JSON 的 schema_version 各自演进。
    assert_eq!(rinse_ffi::rinse_abi_version(), 2);
    assert_eq!(rinse_ffi::RINSE_ABI_VERSION, 2);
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
