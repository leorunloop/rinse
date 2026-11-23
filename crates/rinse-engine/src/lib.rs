//! 用例层：把平台采集、选档规则与核心逻辑串成一个个完整的用例。
//!
//! CLI 与 C ABI 是同一组用例的两种协议外壳：它们只负责解析入参、调用这里的函数、
//! 把结果序列化出去，不直接依赖 `rinse-macos` 与 `rinse-ai`。同一个用例的行为因此
//! 只有一份实现，两个入口不会各改各的。
//!
//! 全部只读：这里没有任何写盘动作，也不向 stdout / stderr 打印——
//! 降级与失败都通过返回值交给调用方决定怎么呈现。

#![forbid(unsafe_code)]

mod dispatch;
mod error;
mod scan;
mod system;

pub use error::EngineError;
pub use rinse_macos::PlatformError;
pub use scan::{PanelChoice, ScanRequest, WalkerChoice, plan_scan};
pub use system::{
    LiveSample, LiveSampler, MIN_CPU_WINDOW, UninstallTarget, current_home, memory_report, status,
    status_with_cpu, uninstall_report,
};
