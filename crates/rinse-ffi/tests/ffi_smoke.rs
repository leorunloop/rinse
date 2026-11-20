// 测试必须直接调用 C ABI（裸指针），与库里一样显式豁免 workspace 的 unsafe_code 警告。
#![allow(unsafe_code)]

//! FFI smoke test：走真实 C ABI（`CString` 传入 / `CStr` 读回 / `rinse_string_free` 释放），
//! 断言返回的 JSON 可解析、`schema_version == 2`，并覆盖失败路径与空指针释放。

use std::ffi::{CStr, CString};
use std::path::{Path, PathBuf};

use serde_json::Value;

/// 在 workspace 的 `target/tmp` 下建 fixture 根。
///
/// 选它而不是 `std::env::temp_dir()`：fixture 属于构建产物，放在 `target/tmp` 里
/// 不写用户目录、不依赖具体 `$TMPDIR`（也便于 `cargo clean` 一并清掉）。
/// `rinse_core::scope` 只要求 home 本身健全且 finding 在 home 之内。
fn fixture_root() -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/tmp/rinse-ffi-fixtures");
    std::fs::create_dir_all(&root).expect("创建 fixture 根目录失败");
    std::fs::canonicalize(&root).expect("规范化 fixture 根目录失败")
}

/// 造一个 home：`Library/Caches/big`（4 MiB）+ `Library/Logs/diag`（2 MiB）。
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

    let logs = home.path().join("Library/Logs/diag");
    std::fs::create_dir_all(&logs).expect("创建 Library/Logs/diag 失败");
    std::fs::write(logs.join("app.log"), vec![1_u8; 2 * 1024 * 1024]).expect("写入日志文件失败");

    home
}

/// 通过 C ABI 调用一次扫描，返回解析后的 JSON；`None` 表示 C 侧返回了空指针。
fn call(request_json: &str) -> Option<Value> {
    let request = CString::new(request_json).expect("请求文本里不能有 NUL 字节");
    // SAFETY: request 以 NUL 结尾，且在整个调用期间保持存活；本函数不持有其他别名。
    let raw = unsafe { rinse_ffi::rinse_scan_json(request.as_ptr()) };
    if raw.is_null() {
        return None;
    }
    // SAFETY: 非空返回值按 rinse.h 的契约是一段以 NUL 结尾的 UTF-8 字符串，
    // 由本库分配、在本函数里尚未释放。
    let text = unsafe { CStr::from_ptr(raw) }
        .to_str()
        .expect("响应必须是 UTF-8")
        .to_owned();
    // SAFETY: raw 来自上面的 rinse_scan_json，且尚未释放；释放后不再使用。
    unsafe { rinse_ffi::rinse_string_free(raw) };

    Some(serde_json::from_str(&text).expect("C ABI 返回值必须是可解析的 JSON"))
}

/// 拼一个请求 JSON，避免手写转义。
fn request(home: &Path, panel: &str, walker: &str) -> String {
    serde_json::json!({
        "home": home.to_string_lossy(),
        "panel": panel,
        "walker": walker,
        "max_seconds": 30_u64,
    })
    .to_string()
}

#[test]
fn abi_version_is_one() {
    // ABI 只描述函数签名与调用约定；v2 改的是 JSON 内容（字段增删），所以 ABI 不动。
    assert_eq!(rinse_ffi::rinse_abi_version(), 1);
    assert_eq!(rinse_core::SCHEMA_VERSION, 2);
}

#[test]
fn scan_returns_parseable_plan_json() {
    let home = fixture_home();
    let json = call(&request(home.path(), "quick", "portable")).expect("C ABI 应返回 JSON");

    assert_eq!(json["schema_version"].as_u64(), Some(2));
    assert_eq!(json["panel"].as_str(), Some("quick"));
    assert_eq!(json["dispatch"]["chosen_by"].as_str(), Some("user"));

    let findings = json["findings"].as_array().expect("findings 必须是数组");
    assert!(!findings.is_empty(), "fixture 里应该有缓存与日志 finding");
    let reclaimable = json["reclaimable_bytes"]
        .as_u64()
        .expect("reclaimable_bytes 必须是整数");
    assert!(reclaimable > 0, "reclaimable_bytes = {reclaimable}");
}

#[test]
fn auto_panel_uses_heuristic_policy() {
    let home = fixture_home();
    let json = call(&request(home.path(), "auto", "portable")).expect("C ABI 应返回 JSON");

    assert_eq!(json["schema_version"].as_u64(), Some(2));
    assert_eq!(
        json["dispatch"]["chosen_by"].as_str(),
        Some("auto"),
        "panel=auto 必须由策略选档"
    );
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
fn invalid_requests_return_null() {
    assert!(call("这不是 JSON").is_none());
    assert!(call(r#"{"panel":"quick"}"#).is_none(), "缺少 home 必须失败");
    assert!(
        call(r#"{"home":"relative/path","panel":"quick"}"#).is_none(),
        "home 必须是绝对路径"
    );
    assert!(
        call(r#"{"home":"/Users/nobody","panel":"turbo"}"#).is_none(),
        "未知面板必须失败"
    );
}

#[test]
fn freeing_null_is_a_noop() {
    // SAFETY: rinse_string_free 的契约明确允许空指针。
    unsafe { rinse_ffi::rinse_string_free(std::ptr::null_mut()) };
}

#[test]
fn status_json_has_the_documented_shape() {
    // SAFETY: 传空指针是头文件允许的“用当前用户 home”形式。
    let raw = unsafe { rinse_ffi::rinse_status_json(std::ptr::null()) };
    assert!(!raw.is_null(), "status 读取不应失败");
    // SAFETY: raw 来自 rinse_status_json，符合所有权契约。
    let text = unsafe { CStr::from_ptr(raw) }
        .to_str()
        .expect("状态 JSON 必须是 UTF-8")
        .to_owned();
    // SAFETY: 同一指针只释放一次。
    unsafe { rinse_ffi::rinse_string_free(raw) };

    let value: Value = serde_json::from_str(&text).expect("状态必须是合法 JSON");
    assert_eq!(value["schema_version"], 2);

    // 顶层字段集是契约：`cpu` 在瞬时读数里是 null，但键必须存在。
    for key in ["home", "cpu", "disk", "memory", "full_disk_access"] {
        assert!(value.get(key).is_some(), "缺少字段 {key}");
    }

    // v2 删掉了 v1 的 disk.free_bytes / memory.free_percent，它们不能再被序列化出来。
    assert!(
        value["disk"].get("free_bytes").is_none(),
        "v2 已删除 disk.free_bytes"
    );
    assert!(
        value["memory"].get("free_percent").is_none(),
        "v2 已删除 memory.free_percent"
    );

    // 磁盘：两个可用量并存，`important` 夹在 [available, total]（由 DiskStat::new 保证）。
    let disk = &value["disk"];
    let total = disk["total_bytes"]
        .as_u64()
        .expect("disk.total_bytes 必须是整数");
    let available = disk["available_bytes"]
        .as_u64()
        .expect("disk.available_bytes 必须是整数");
    let important = disk["important_available_bytes"]
        .as_u64()
        .expect("disk.important_available_bytes 必须是整数");
    assert!(total > 0, "disk.total_bytes = {total}");
    assert!(
        available <= total,
        "disk.available_bytes = {available} 不能超过 total = {total}"
    );
    assert!(
        important >= available && important <= total,
        "disk.important_available_bytes = {important} 应在 [{available}, {total}] 内"
    );
    assert!(
        disk["volume"].as_str().is_some(),
        "disk.volume 必须是字符串"
    );

    // 瞬时 status 不采样 CPU：必须是 null，而不是 0%（v2 的「未采样」语义）。
    assert!(value["cpu"].is_null(), "瞬时 status 的 cpu 应为 null");

    // 内存：四分解 + swap 字节 + 内核压力等级；不再有 free_percent。
    let memory = &value["memory"];
    for key in [
        "total_bytes",
        "app_bytes",
        "wired_bytes",
        "compressed_bytes",
        "file_cache_bytes",
        "swap_total_bytes",
        "swap_used_bytes",
    ] {
        assert!(memory[key].as_u64().is_some(), "memory.{key} 必须是整数");
    }
    assert!(
        memory["total_bytes"].as_u64().unwrap() > 0,
        "memory.total_bytes 必须 > 0"
    );
    let pressure = memory["pressure"]
        .as_str()
        .expect("memory.pressure 必须是字符串");
    assert!(
        ["normal", "warning", "critical", "unknown"].contains(&pressure),
        "memory.pressure = {pressure}"
    );

    // FDA 三态之一；具体值取决于本机权限，不做环境相关断言。
    let fda = value["full_disk_access"]
        .as_str()
        .expect("full_disk_access 必须是字符串");
    assert!(
        ["granted", "denied", "unknown"].contains(&fda),
        "full_disk_access = {fda}"
    );
}
