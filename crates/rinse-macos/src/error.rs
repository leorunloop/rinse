//! 平台层错误。
//!
//! 每个变体对应一种可区分的失败原因。`Display` 文案面向最终用户（中文）；
//! 调用方需要分支处理时匹配变体，不要解析文案。

use std::path::PathBuf;

/// 平台层错误。
#[derive(Debug, thiserror::Error)]
pub enum PlatformError {
    /// 文件系统操作失败（statfs、读取目录等）。
    #[error("无法访问 {path}：{source}")]
    Io {
        /// 出错的路径。
        path: PathBuf,
        /// 底层 IO 错误。
        #[source]
        source: std::io::Error,
    },
    /// 路径不是有效的 `.app` 包（缺 `Contents/Info.plist` 或 `CFBundleIdentifier`）。
    #[error("不是有效的应用包：{path}")]
    NotABundle {
        /// 传入的 `.app` 路径。
        path: PathBuf,
    },
    /// `Info.plist` 无法解析。
    #[error("无法解析 Info.plist {path}：{source}")]
    Plist {
        /// `Info.plist` 的路径。
        path: PathBuf,
        /// 解析错误。
        #[source]
        source: plist::Error,
    },
    /// Mach 调用返回了非 `KERN_SUCCESS`。
    #[error("{call} 失败：kern_return_t = {code}")]
    Mach {
        /// 调用名与 flavor，例如 `host_statistics(HOST_CPU_LOAD_INFO)`。
        call: &'static str,
        /// 内核返回的 `kern_return_t`。
        code: i32,
    },
    /// Mach 调用成功，但回写的元素个数与约定的常量不符（内核 ABI 与编译时的假设不一致）。
    #[error("{call} 返回长度异常：{actual}")]
    MachCount {
        /// 调用名与 flavor。
        call: &'static str,
        /// 内核回写的元素个数。
        actual: u32,
    },
    /// `sysctlbyname` 调用失败。
    #[error("sysctlbyname({name}) 失败：{source}")]
    Sysctl {
        /// sysctl 的名字。
        name: &'static str,
        /// `errno` 对应的错误。
        #[source]
        source: std::io::Error,
    },
    /// `sysctlbyname` 返回的字节数与期望的类型大小不符。
    #[error("sysctlbyname({name}) 返回长度异常：{actual}")]
    SysctlSize {
        /// sysctl 的名字。
        name: &'static str,
        /// 内核实际返回的字节数。
        actual: usize,
    },
    /// CPU 采样窗口短于下限：tick 太少，量化误差大到不能报百分比。
    #[error("CPU 采样窗口太短：{window_ms} ms（最少 {min_ms} ms）")]
    CpuWindowTooShort {
        /// 请求的窗口（毫秒）。
        window_ms: u64,
        /// 允许的最小窗口（毫秒）。
        min_ms: u64,
    },
    /// 采样窗口内 tick 没有任何增长，算不出百分比。
    #[error("CPU 采样窗口内没有任何 tick 增长（{elapsed_ms} ms），无法给出百分比")]
    CpuTicksStalled {
        /// 两次读数之间的实际间隔（毫秒）。
        elapsed_ms: u64,
    },
    /// 按核采样期间逻辑核数发生了变化，前后两份读数无法配对。
    #[error("采样期间核数发生变化：{before} → {after}")]
    CoreCountChanged {
        /// 第一次读到的核数。
        before: usize,
        /// 第二次读到的核数。
        after: usize,
    },
}
