//! 空间透视的领域数据结构与 JSON 契约。
//!
//! 这一层只描述数据，不读磁盘、不做规则判断；扫描、聚合、切片与保护规则分别由
//! 同目录的 `tree`、`slice`、`protect` 负责。

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::apply::ApplyReport;

/// 空间树节点的形态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceNodeKind {
    /// 普通目录。
    Dir,
    /// 普通文件。
    File,
    /// macOS 包（`.app`、`.photoslibrary` 等），在树中作为叶级展示单元。
    Bundle,
    /// 符号链接；不跟随、不计入内容体积。
    Symlink,
}

/// 空间节点的语义标签位图。
///
/// 位图只由名称、扩展名、BSD flags 与保护规则推导，绝不读取文件内容。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(transparent)]
pub struct SpaceTagFlags(pub u16);

impl SpaceTagFlags {
    /// 构建产物（`node_modules`、`target`、`.venv` 等）。
    pub const BUILD_ARTIFACT: Self = Self(1 << 0);
    /// 安装包与归档（`.dmg`、`.pkg`、`.zip` 等）。
    pub const INSTALLER_ARCHIVE: Self = Self(1 << 1);
    /// 媒体与工程文件。
    pub const MEDIA_PROJECT: Self = Self(1 << 2);
    /// 模型与镜像文件。
    pub const MODEL_IMAGE: Self = Self(1 << 3);
    /// BSD `UF_HIDDEN`。
    pub const HIDDEN: Self = Self(1 << 4);
    /// 云端占位（`SF_DATALESS` 或 `.icloud`）。
    pub const DATALESS: Self = Self(1 << 5);
    /// 受保护路径。
    pub const PROTECTED: Self = Self(1 << 6);
    /// 硬链接的后续副本；物理占用记 0。
    pub const HARDLINK_DUP: Self = Self(1 << 7);

    /// 空标签。
    #[must_use]
    pub const fn empty() -> Self {
        Self(0)
    }

    /// 是否包含全部给定标签。
    #[must_use]
    pub const fn contains(self, other: Self) -> bool {
        self.0 & other.0 == other.0
    }

    /// 合并标签。
    #[must_use]
    pub const fn union(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }

    /// 是否没有任何标签。
    #[must_use]
    pub const fn is_empty(self) -> bool {
        self.0 == 0
    }

    /// 原始位图。
    #[must_use]
    pub const fn bits(self) -> u16 {
        self.0
    }

    /// 人类可读的标签名，按位从低到高排列。
    #[must_use]
    pub fn labels(self) -> Vec<&'static str> {
        let mut labels = Vec::new();
        for (flag, label) in [
            (Self::BUILD_ARTIFACT, "构建产物"),
            (Self::INSTALLER_ARCHIVE, "安装包与归档"),
            (Self::MEDIA_PROJECT, "媒体与工程"),
            (Self::MODEL_IMAGE, "模型与镜像"),
            (Self::HIDDEN, "隐藏"),
            (Self::DATALESS, "仅在云端"),
            (Self::PROTECTED, "受保护"),
            (Self::HARDLINK_DUP, "硬链接副本"),
        ] {
            if self.contains(flag) {
                labels.push(label);
            }
        }
        labels
    }
}

/// 一个紧凑 Arena 空间节点。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceNode {
    /// 稳定节点 ID。
    pub id: u32,
    /// 父节点 ID；根节点为 `u32::MAX`。
    pub parent: u32,
    /// 第一个子节点；`u32::MAX` 表示没有子节点。
    pub first_child: u32,
    /// 下一个兄弟节点；`u32::MAX` 表示没有下一个。
    pub next_sibling: u32,
    /// 名称在 `name_pool` 中的字节偏移。
    pub name_offset: u32,
    /// 名称字节长度。
    pub name_len: u16,
    /// 节点形态。
    pub kind: SpaceNodeKind,
    /// 语义标签。
    pub tags: SpaceTagFlags,
    /// 自身或子树聚合后的物理分配字节数。
    pub alloc_bytes: u64,
    /// 自身或子树聚合后的逻辑字节数。
    pub logical_bytes: u64,
    /// 子树内文件总数。
    pub item_count: u32,
    /// 自身或子树内最新修改时间（Unix 秒）；0 表示未知。
    pub modified_unix: u64,
}

/// 扫描范围。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SpaceScanScope {
    /// 当前用户主目录。
    Home,
    /// 整个数据卷；macOS 上优先解析 APFS 的 `/System/Volumes/Data`。
    FullDisk,
    /// 用户指定的绝对路径。
    CustomPath {
        /// 绝对目录路径。
        path: PathBuf,
    },
}

/// 卷容量对账摘要。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceVolumeSummary {
    /// 卷总容量。
    pub total_bytes: u64,
    /// 本次扫描计入的物理字节数。
    pub scanned_bytes: u64,
    /// APFS 可清除空间。
    pub purgeable_bytes: u64,
    /// 不含可清除空间的真实可用字节数。
    pub available_bytes: u64,
    /// 未扫描或受保护的空间。
    pub unscanned_or_protected_bytes: u64,
    /// 因权限跳过的目录数。
    pub inaccessible_dir_count: u64,
}

/// 列表行的引导目标。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceGuideTarget {
    /// 引导到清理页。
    Clean,
    /// 引导到卸载页。
    Uninstall,
}

/// 单层目录列表的一项。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceEntryDto {
    /// 节点 ID。
    pub id: u32,
    /// 父节点 ID。
    pub parent_id: u32,
    /// 展示名。
    pub name: String,
    /// 绝对路径。
    pub path: String,
    /// 节点形态。
    pub kind: SpaceNodeKind,
    /// 语义标签位图。
    pub tags: SpaceTagFlags,
    /// 物理分配字节数。
    pub alloc_bytes: u64,
    /// 逻辑字节数。
    pub logical_bytes: u64,
    /// 子树内文件数。
    pub item_count: u32,
    /// 最新修改时间（Unix 秒）。
    pub modified_unix: u64,
    /// 相对当前目录的占比（0.0–1.0）。
    pub share_ratio: f64,
    /// 是否受保护。
    pub protected: bool,
    /// 受保护原因。
    pub protected_reason: Option<String>,
    /// 可选引导目标。
    pub guide: Option<SpaceGuideTarget>,
}

/// 面包屑的一项。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceBreadcrumbItem {
    /// 节点 ID。
    pub id: u32,
    /// 展示名。
    pub name: String,
    /// 绝对路径。
    pub path: String,
}

/// 当前目录的一层子节点。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceChildrenPage {
    /// 当前节点 ID。
    pub node_id: u32,
    /// 从根到当前节点的面包屑。
    pub breadcrumbs: Vec<SpaceBreadcrumbItem>,
    /// 当前节点的聚合物理字节数。
    pub total_alloc_bytes: u64,
    /// 当前节点的子节点总数。
    pub total_count: u32,
    /// 排序并截断后的子节点。
    pub entries: Vec<SpaceEntryDto>,
}

/// 快捷切片类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceSliceKind {
    /// 大文件。
    LargeFiles,
    /// 久未变动文件。
    StaleFiles,
    /// 安装包与归档。
    InstallersArchives,
    /// 构建产物（`node_modules`、`target` 等，按目录子树聚合）。
    BuildArtifacts,
    /// 媒体与工程文件。
    MediaProjects,
    /// 模型与镜像文件。
    ModelImages,
}

/// 列表排序方式。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceSortBy {
    /// 物理体积从大到小。
    AllocBytesDesc,
    /// 修改时间从旧到新。
    ModifiedAsc,
    /// 名称升序。
    NameAsc,
}

/// 切片查询参数。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceSliceQuery {
    /// 切片类型。
    pub kind: SpaceSliceKind,
    /// 覆盖默认体积门槛。
    pub min_alloc_bytes: Option<u64>,
    /// 覆盖默认未变动天数。
    pub older_than_days: Option<u32>,
    /// 排序方式。
    pub sort: SpaceSortBy,
    /// 最大返回条数。
    pub limit: u32,
}

/// 切片查询结果。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceSlicePage {
    /// 切片类型。
    pub kind: SpaceSliceKind,
    /// 实际使用的体积门槛。
    pub min_alloc_bytes: u64,
    /// 实际使用的未变动天数（仅久未变动切片）。
    pub older_than_days: Option<u32>,
    /// 匹配项总数。
    pub total_count: u32,
    /// 匹配项物理字节总数。
    pub total_alloc_bytes: u64,
    /// 截断后的结果。
    pub entries: Vec<SpaceEntryDto>,
}

/// 扫描状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceScanStatus {
    /// 扫描中。
    Scanning,
    /// 已完成。
    Completed,
    /// 已取消。
    Cancelled,
    /// 失败。
    Failed,
}

/// 扫描进度。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceScanProgress {
    /// 已扫目录数。
    pub dirs_scanned: u64,
    /// 已扫文件数。
    pub files_scanned: u64,
    /// 已计入的物理字节数。
    pub bytes_scanned: u64,
    /// 当前正在扫描的路径。
    pub current_path: String,
    /// 已耗时毫秒。
    pub elapsed_ms: u64,
    /// 因权限跳过的目录数。
    pub inaccessible_dir_count: u64,
}

/// 启动扫描的响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceScanStartResponse {
    /// 会话 ID。
    pub session_id: String,
    /// 初始状态。
    pub status: SpaceScanStatus,
}

/// 轮询扫描的响应。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceScanSnapshot {
    /// 会话 ID。
    pub session_id: String,
    /// 当前状态。
    pub status: SpaceScanStatus,
    /// 当前进度。
    pub progress: SpaceScanProgress,
    /// 完成后的卷摘要。
    pub volume: Option<SpaceVolumeSummary>,
    /// 完成后的根节点 ID。
    pub root_id: Option<u32>,
    /// 当前树节点数。
    pub total_nodes: u64,
    /// 失败原因。
    pub error: Option<String>,
}

/// 释放会话的响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceSessionFreeResponse {
    /// 是否释放了一个活跃会话。
    pub released: bool,
}

/// 局部摘除节点的结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpacePruneResult {
    /// 实际摘除的顶层节点数（父子嵌套已去重）。
    pub removed: u32,
    /// 摘除后根节点的物理字节数。
    pub root_alloc_bytes: u64,
}

/// 空间页一次安全暂存执行的请求。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceApplyRequest {
    /// 活跃扫描会话 ID。
    pub session_id: String,
    /// 用户勾选的节点 ID；服务端会按父子关系去重并重新校验保护态。
    pub node_ids: Vec<u32>,
}

/// 服务端解析后的待清理候选。
///
/// 这是“服务端二次校验”的输入，不直接信任 Swift 侧的勾选状态。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpaceApplyCandidate {
    /// 树节点 ID。
    pub node_id: u32,
    /// 规范化后的绝对路径（数据卷路径会映射回系统卷视角）。
    pub path: std::path::PathBuf,
    /// 节点聚合物理字节数。
    pub alloc_bytes: u64,
    /// 是否受保护。
    pub is_protected: bool,
    /// 是否仅为云端占位。
    pub is_dataless: bool,
}

/// 空间页安全暂存执行的结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceApplyReport {
    /// 底层清理批次结果；含可供撤销的 `batch_id`。
    pub apply: ApplyReport,
    /// 清理成功后局部摘除的节点数。
    pub pruned_count: u32,
    /// 摘除后的根节点聚合物理字节数。
    pub root_alloc_bytes: u64,
    /// 更新后的卷摘要。
    pub volume: Option<SpaceVolumeSummary>,
}
