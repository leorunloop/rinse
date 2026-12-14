//! macOS 平台层：`$HOME` 解析、M1 目标表、快/慢两套目录遍历、系统状态采集、
//! 应用包元数据与卸载残留探测。
//!
//! 设计边界：
//! - 扫描路径只读；唯一的写路径是 M2 的 [`trash`] 与 [`journal`] 两处受控白名单模块，
//!   前者只经系统废纸篓 API，后者只写 `$HOME/Library/Application Support/Rinse/journals`；
//! - 只在 `$HOME` 内动手：目标表由 [`targets_for`] 生成，护栏测试逐条校验允许域；
//! - 平台相关能力通过 [`rinse_core::Walker`] trait 注入 core，core 侧零 unsafe；
//! - unsafe 仅出现在 [`fast_walk`]、[`stats`]、[`cpu`]、[`volume`]、[`usage`]、[`trash`]、
//!   [`processes`]、`rusage`、`cf`、entitlements 与内部的 sysctl 封装这些系统调用边界，
//!   逐处写了 `SAFETY:` 注释。
//!
//! 数据流：`targets_for` → [`Walker`](rinse_core::Walker) → core 的
//! `scan` / `build` / `operations`（只读渲染，M1 不执行任何写操作）。

#![expect(
    unsafe_code,
    reason = "getattrlistbulk / statfs / host_statistics / sysctlbyname / CoreFoundation 只有 C 接口"
)]

pub mod apps;
pub mod bundles;
mod cf;
pub mod config_store;
pub mod cpu;
pub mod disk_io;
mod entitlements;
mod error;
pub mod fast_walk;
pub mod journal;
pub mod memory_snapshot;
pub mod network;
pub mod paths;
pub mod pending_plan_store;
mod pkg_receipts;
pub mod portable_walk;
pub mod power;
pub mod processes;
mod rusage;
pub mod space_duplicates;
pub mod space_scan;
pub mod space_snapshots;
pub mod stats;
mod sysctl;
pub mod system_info;
pub mod targets;
pub mod trash;
pub mod uninstall;
pub mod uninstall_scan;
pub mod usage;
pub mod volume;
mod walk_common;

pub use apps::{
    AppRoots, installed_app, installed_app_with_signals, is_app_bundle, list_installed_apps,
};
pub use bundles::{BundleInfo, BundleSignals, bundle_info, bundle_signals, self_bundle_path};
pub use config_store::{CONFIG_FILE_NAME, FileConfigStore};
pub use cpu::{CoreBusy, CpuSampler, cpu_snapshot, cpu_ticks, per_core_usage};
pub use disk_io::disk_io_totals;
pub use error::PlatformError;
pub use fast_walk::FastWalker;
pub use journal::FileJournalStore;
pub use memory_snapshot::{
    MemoryDiskIoBaseline, collect_memory_groups, collect_memory_groups_from_raw, memory_snapshot,
    memory_snapshot_with,
};
pub use network::network_totals;
pub use paths::home;
pub use pending_plan_store::{FilePendingPlanStore, PENDING_PLAN_FILE_NAME, RinsedRunLock};
pub use pkg_receipts::{PkgReceipt, matching_receipts, parse_bom_paths, read_receipts};
pub use portable_walk::PortableWalker;
pub use power::power_stat;
pub use processes::{ProcessSampler, running_app_processes, top_memory_snapshot};
pub use space_duplicates::{SpaceDuplicateScanOutput, find_space_duplicates};
pub use space_scan::{SpaceScanOutput, scan_space};
pub use space_snapshots::{list_apfs_snapshots, parse_diskutil_snapshots_plist};
pub use stats::{memory_report, status_for, status_with_cpu};
pub use system_info::system_info;
pub use targets::targets_for;
pub use trash::FileSystemTrashMover;
pub use uninstall::{residue_candidates, uninstall_report_for_app, uninstall_report_for_id};
pub use uninstall_scan::{CategoryRoot, UninstallRoots, scan_app_uninstall, scan_orphans};
pub use usage::LibprocUsageProbe;
