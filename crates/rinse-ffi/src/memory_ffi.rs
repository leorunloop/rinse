//! ABI 5 的内存释放入口。C ABI 的外壳与错误处理复用父模块。
//!
//! 只读：只采一次进程足迹与内存读数，不退出进程、不写盘、不动系统缓存。

use std::ffi::c_char;
use std::sync::PoisonError;

use super::{LIVE_SAMPLER, respond, to_json};

/// 生成一份内存诊断快照，返回 `MemoryDrainSnapshotReport` JSON。
///
/// 行为：
///
/// - 若 [`rinse_sample_json`] 之前已被调用过（界面在轮询读数），复用它的进程内趋势缓冲，
///   每个分组的 `growth` 是最近 30 分钟的真实增长；
/// - 否则是一次瞬时采集，此时所有 `growth` 为 `null`——没观测过就不编造斜率。
///
/// 受保护的分组（系统关键进程与 Rinse 自身）始终带 `protected: true`，
/// `advice.recommended_group_ids` 里绝不会出现它们。
///
/// 失败返回空指针（采集失败）。阻塞：需要枚举全量进程并读取 `.app` 的 `Info.plist`，
/// 应在后台队列调用。
///
/// # Safety
///
/// 无参数。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_memory_drain_snapshot_json() -> *mut c_char {
    respond("rinse_memory_drain_snapshot_json", || {
        // 锁只包住「取一份趋势副本」这一小段：采集本身可能几十毫秒，不该堵住 1 Hz 采样。
        let trend = LIVE_SAMPLER
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .as_ref()
            .map(|sampler| sampler.trend().clone());
        to_json(&rinse_engine::memory_drain_snapshot(trend.as_ref())?)
    })
}
