//! ABI 5 的内存诊断快照：走真实的导出函数校验 JSON 契约与保护隔离。

#![expect(unsafe_code, reason = "测试的就是 C ABI，必须经由裸指针调用")]
#![expect(clippy::expect_used, reason = "前置条件不成立时测试没有继续的意义")]

use std::ffi::CStr;

use rinse_core::SCHEMA_VERSION;
use rinse_ffi::{rinse_memory_drain_snapshot_json, rinse_sample_json, rinse_string_free};
use serde_json::Value;

/// 调用无参数的导出函数，返回解析后的 JSON；`None` 表示 C 侧返回了空指针。
fn snapshot() -> Option<Value> {
    // SAFETY: 该导出函数不读任何参数，返回值按约定由库分配、以 NUL 结尾。
    let raw = unsafe { rinse_memory_drain_snapshot_json() };
    if raw.is_null() {
        return None;
    }
    // SAFETY: 非空返回值是 NUL 结尾的 UTF-8 字符串，尚未释放。
    let text = unsafe { CStr::from_ptr(raw) }
        .to_str()
        .expect("响应必须是 UTF-8")
        .to_owned();
    // SAFETY: `raw` 来自上面的调用且只在这里释放一次。
    unsafe { rinse_string_free(raw) };
    Some(serde_json::from_str(&text).expect("C ABI 返回值必须是可解析的 JSON"))
}

#[test]
fn memory_snapshot_returns_the_documented_contract() {
    let report = snapshot().expect("内存快照必须返回非空 JSON");

    assert_eq!(report["schema_version"], SCHEMA_VERSION);
    assert!(report["generated_at_unix"].as_u64().expect("时间戳") > 0);
    assert!(report["memory"]["total_bytes"].as_u64().expect("总量") > 0);
    let groups = report["groups"].as_array().expect("groups 必须是数组");
    assert!(!groups.is_empty(), "至少要有当前测试进程自己");
    assert_eq!(report["advice"]["policy"], "heuristic");
    assert!(
        report["advice"]["headline"]
            .as_str()
            .is_some_and(|text| !text.is_empty()),
        "建议必须带一句人话"
    );
}

#[test]
fn current_process_is_protected_and_never_recommended() {
    let report = snapshot().expect("内存快照必须返回非空 JSON");
    let groups = report["groups"].as_array().expect("数组");
    let own_pid = i64::from(i32::try_from(std::process::id()).expect("PID"));

    let own = groups
        .iter()
        .find(|group| {
            group["pids"]
                .as_array()
                .is_some_and(|pids| pids.iter().any(|pid| pid.as_i64() == Some(own_pid)))
        })
        .expect("当前进程必须出现在分组里");
    assert_eq!(own["protected"], true, "当前进程必须受保护");
    assert!(
        own["protected_reason"]
            .as_str()
            .is_some_and(|text| !text.is_empty()),
        "受保护必须给出原因"
    );

    let recommended: Vec<&str> = report["advice"]["recommended_group_ids"]
        .as_array()
        .expect("数组")
        .iter()
        .filter_map(Value::as_str)
        .collect();
    // 干净 CI Runner 可能没有任何 ≥200 MB 的 .app，因此不能断言推荐非空；
    // 只校验每一条推荐都真实存在、是 .app 且未受保护。
    for id in &recommended {
        let group = groups
            .iter()
            .find(|group| group["id"].as_str() == Some(id))
            .unwrap_or_else(|| panic!("推荐的分组必须存在：{id}"));
        assert_eq!(group["kind"], "app_bundle", "只推荐 .app 分组：{id}");
        assert_eq!(group["protected"], false, "推荐里不得出现受保护分组：{id}");
    }
}

#[test]
fn snapshot_after_sampling_reuses_the_shared_trend() {
    // 先走一次 1 Hz 采样入口，让进程内采样器（含趋势缓冲）存在。
    // SAFETY: 该入口接受空指针，表示当前用户 home；返回值同样由库分配。
    let raw = unsafe { rinse_sample_json(std::ptr::null()) };
    if !raw.is_null() {
        // SAFETY: 非空返回值来自上面的调用，且只在这里释放一次。
        unsafe { rinse_string_free(raw) };
    }

    let report = snapshot().expect("复用采样器后仍必须返回合法 JSON");
    assert_eq!(report["schema_version"], SCHEMA_VERSION);
    assert!(
        report["groups"]
            .as_array()
            .is_some_and(|groups| !groups.is_empty())
    );
}
