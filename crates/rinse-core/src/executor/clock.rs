//! 时间源：报告与 journal 里的时间戳都要能注入，测试才能断言精确值。

use crate::model::unix_now;

/// 取「现在」的能力。
pub trait Clock: Send + Sync {
    /// 当前 Unix 秒。
    fn now_unix(&self) -> u64;
}

/// 真实时钟。取不到系统时间时回退到 0（与 [`unix_now`] 一致）。
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemClock;

impl Clock for SystemClock {
    fn now_unix(&self) -> u64 {
        unix_now()
    }
}

/// 测试用的固定时钟：每次调用都返回同一个值。非 `cfg(test)` 也保留，
/// 因为集成测试与将来的「按计划时间执行」都需要它。
#[derive(Debug, Clone, Copy)]
pub struct FixedClock(pub u64);

impl Clock for FixedClock {
    fn now_unix(&self) -> u64 {
        self.0
    }
}
