//! macOS 平台层：`$HOME` 解析、M1 目标表、快/慢两套目录遍历、系统状态采集、
//! 应用包元数据与卸载残留探测。
//!
//! 设计边界：
//! - 扫描路径只读；唯一的写路径是 M2 的 [`trash`] 与 [`journal`] 两处受控白名单模块，
//!   前者只经系统废纸篓 API，后者只写 `$HOME/Library/Application Support/Rinse/journals`；
//! - 只在 `$HOME` 内动手：目标表由 [`targets_for`] 生成，护栏测试逐条校验允许域；
//! - 平台相关能力通过 [`rinse_core::Walker`] trait 注入 core，core 侧零 unsafe；
//! - unsafe 仅出现在 [`fast_walk`]、[`stats`]、[`cpu`]、[`volume`] 与内部的 sysctl 封装这几处
//!   系统调用边界，逐处写了 `SAFETY:` 注释。
//!
//! 数据流：`targets_for` → [`Walker`](rinse_core::Walker) → core 的
//! `scan` / `build` / `operations`（只读渲染，M1 不执行任何写操作）。

#![expect(
    unsafe_code,
    reason = "getattrlistbulk / statfs / host_statistics / sysctlbyname / CoreFoundation 只有 C 接口"
)]

pub mod bundles;
mod cf;
pub mod cpu;
pub mod disk_io;
mod error;
pub mod fast_walk;
pub mod journal;
pub mod network;
pub mod paths;
pub mod portable_walk;
pub mod power;
pub mod processes;
pub mod stats;
mod sysctl;
pub mod system_info;
pub mod targets;
pub mod trash;
pub mod uninstall;
pub mod usage;
pub mod volume;
mod walk_common;

pub use bundles::{BundleInfo, bundle_info};
pub use cpu::{CoreBusy, CpuSampler, cpu_snapshot, cpu_ticks, per_core_usage};
pub use disk_io::disk_io_totals;
pub use error::PlatformError;
pub use fast_walk::FastWalker;
pub use journal::FileJournalStore;
pub use network::network_totals;
pub use paths::home;
pub use portable_walk::PortableWalker;
pub use power::power_stat;
pub use processes::{ProcessSampler, top_memory_snapshot};
pub use stats::{memory_report, status_for, status_with_cpu};
pub use system_info::system_info;
pub use targets::targets_for;
pub use trash::FileSystemTrashMover;
pub use uninstall::{residue_candidates, uninstall_report_for_app, uninstall_report_for_id};
pub use usage::LibprocUsageProbe;
