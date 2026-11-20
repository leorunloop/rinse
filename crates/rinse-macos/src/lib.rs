//! macOS 平台层：`$HOME` 解析、M1 目标表、快/慢两套目录遍历、系统状态采集、
//! 应用包元数据与卸载残留探测。
//!
//! 设计边界：
//! - 只读：本 crate 没有任何删除/写入用户文件的代码路径；
//! - 只在 `$HOME` 内动手：目标表由 [`targets_for`] 生成，护栏测试逐条校验允许域；
//! - 平台相关能力通过 [`rinse_core::Walker`] trait 注入 core，core 侧零 unsafe；
//! - unsafe 仅出现在 [`fast_walk`] 与 [`stats`] / [`cpu`] / [`volume`] 的系统调用边界，
//!   逐处写了 `SAFETY:` 注释。
//!
//! 数据流：`targets_for` → [`Walker`](rinse_core::Walker) → core 的
//! `scan` / `build` / `operations`（只读渲染，M1 不执行任何写操作）。

// 系统调用（getattrlistbulk / statfs / host_statistics64 / sysctlbyname）必须 unsafe；
// 工作区把 `unsafe_code` 设为 warn，这里显式放行，并靠逐处 `SAFETY:` 注释约束。
#![allow(unsafe_code)]

pub mod bundles;
pub mod cpu;
pub mod fast_walk;
pub mod paths;
pub mod portable_walk;
pub mod stats;
pub mod targets;
pub mod uninstall;
pub mod volume;
mod walk_common;

use std::path::PathBuf;

pub use bundles::{BundleInfo, bundle_info};
pub use cpu::{CoreBusy, CpuSampler, cpu_snapshot, cpu_ticks, per_core_usage};
pub use fast_walk::FastWalker;
pub use paths::home;
pub use portable_walk::PortableWalker;
pub use stats::{memory_report, status_for, status_with_cpu};
pub use targets::targets_for;
pub use uninstall::{residue_candidates, uninstall_report_for_app, uninstall_report_for_id};

/// 平台层错误。
#[derive(Debug, thiserror::Error)]
pub enum PlatformError {
    /// 文件系统操作失败（statfs、读取目录等）。
    #[error("无法访问 {path}：{source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },
    /// 路径不是有效的 `.app` 包（缺 `Contents/Info.plist` 或 `CFBundleIdentifier`）。
    #[error("不是有效的应用包：{path}")]
    NotABundle { path: PathBuf },
    /// `Info.plist` 无法解析。
    #[error("无法解析 Info.plist {path}：{source}")]
    Plist {
        path: PathBuf,
        #[source]
        source: plist::Error,
    },
    /// 其他平台错误（sysctl / Mach 调用失败等）。
    #[error("{0}")]
    Other(String),
}
