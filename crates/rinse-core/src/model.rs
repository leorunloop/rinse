//! 领域模型：所有 JSON 契约的唯一定义处。
//!
//! JSON 键一律英文 + snake_case，`schema_version` 只在破坏性变更时递增。

use std::fmt;
use std::path::PathBuf;
use std::str::FromStr;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

/// 所有 JSON 载荷的格式版本。破坏性变更时才递增。
///
/// 变更历史：
/// - `1`：M1 的只读扫描契约（`status` / `scan` / `plan` / `spin` / `drain`）；
/// - `2`：系统读数改口径——`disk.free_bytes` → `available_bytes` + `important_available_bytes`，
///   `memory.free_percent` → App / 联动 / 被压缩 / 文件缓存四分解，`status` 新增 `cpu`。
pub const SCHEMA_VERSION: u32 = 2;

/// 当前 Unix 秒。取不到时钟时返回 0，使调用方无需处理错误。
#[must_use]
pub fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

/// 洗衣机面板语义下的清理档位。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Panel {
    /// 快洗：日常缓存，秒级收工。
    Quick,
    /// 标准洗：默认档，90% 的场景。
    Standard,
    /// 强力洗：深度清理，慢但不虚。
    Heavy,
    /// 轻柔洗：只碰确定安全的项，逐项人工确认。
    Delicate,
}

impl Panel {
    pub const ALL: [Self; 4] = [Self::Quick, Self::Standard, Self::Heavy, Self::Delicate];

    #[must_use]
    pub const fn id(self) -> &'static str {
        match self {
            Self::Quick => "quick",
            Self::Standard => "standard",
            Self::Heavy => "heavy",
            Self::Delicate => "delicate",
        }
    }

    #[must_use]
    pub const fn display_zh(self) -> &'static str {
        match self {
            Self::Quick => "快洗",
            Self::Standard => "标准洗",
            Self::Heavy => "强力洗",
            Self::Delicate => "轻柔洗",
        }
    }
}

impl fmt::Display for Panel {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.id())
    }
}

impl FromStr for Panel {
    type Err = String;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s {
            "quick" => Ok(Self::Quick),
            "standard" => Ok(Self::Standard),
            "heavy" => Ok(Self::Heavy),
            "delicate" => Ok(Self::Delicate),
            other => Err(format!(
                "未知面板 `{other}`，可用值：quick / standard / heavy / delicate"
            )),
        }
    }
}

/// 一个候选项属于哪类垃圾。决定档位过滤与展示文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EntryKind {
    Cache,
    Log,
    SavedState,
    DerivedData,
    Archive,
    DeviceSupport,
    Trash,
    LargeFile,
    UninstallResidue,
    Other,
}

impl EntryKind {
    #[must_use]
    pub const fn id(self) -> &'static str {
        match self {
            Self::Cache => "cache",
            Self::Log => "log",
            Self::SavedState => "saved_state",
            Self::DerivedData => "derived_data",
            Self::Archive => "archive",
            Self::DeviceSupport => "device_support",
            Self::Trash => "trash",
            Self::LargeFile => "large_file",
            Self::UninstallResidue => "uninstall_residue",
            Self::Other => "other",
        }
    }
}

/// 风险分级。顺序即严重程度：`Safe < Caution < High`。
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Risk {
    /// 删了只会让下次变慢。
    Safe,
    /// 删了会丢历史/状态，但可重建。
    Caution,
    /// 会丢用户数据，必须显式确认。
    High,
}

impl Risk {
    #[must_use]
    pub const fn id(self) -> &'static str {
        match self {
            Self::Safe => "safe",
            Self::Caution => "caution",
            Self::High => "high",
        }
    }
}

impl fmt::Display for Risk {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.id())
    }
}

/// 遍历实现的种类，写进统计以区分实测口径。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WalkerKind {
    /// `getattrlistbulk` + rayon 的 macOS 快路径。
    Fast,
    /// `walkdir` 参考实现，用于对照与兼容。
    Portable,
    /// 测试用注入实现。
    Fake,
}

/// 完全磁盘访问（FDA）状态。`Unknown` 表示两个探测路径都不存在，无从判断。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FdaState {
    Granted,
    Denied,
    Unknown,
}

/// 内存压力等级。
///
/// macOS 官方**只按等级**报告内存压力（`kern.memorystatus_vm_pressure_level`），
/// 不提供「压力百分比」。因此这里不存百分比：`Unknown` 表示这次没读到内核等级，
/// 调用方不得用自算公式冒充。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PressureLevel {
    Normal,
    Warning,
    Critical,
    Unknown,
}

impl PressureLevel {
    /// 把 `kern.memorystatus_vm_pressure_level` 的原始值映射为等级。
    ///
    /// macOS 现行取值：`1` = 正常，`2` = 警告，`4` = 危急（`>= 4` 一律按危急处理，
    /// 以便未来出现更高等级时仍偏保守）。其他值（含 sysctl 读取失败）→ `Unknown`。
    #[must_use]
    pub const fn from_kernel_level(level: i32) -> Self {
        match level {
            1 => Self::Normal,
            2 => Self::Warning,
            level if level >= 4 => Self::Critical,
            _ => Self::Unknown,
        }
    }

    /// 是否已经处于需要用户注意的压力（`Warning` / `Critical`）。
    #[must_use]
    pub const fn is_pressured(self) -> bool {
        matches!(self, Self::Warning | Self::Critical)
    }
}

/// 扫描目标的稳定标识，序列化为裸字符串。
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(transparent)]
pub struct TargetId(String);

impl TargetId {
    #[must_use]
    pub fn new(id: impl Into<String>) -> Self {
        Self(id.into())
    }

    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for TargetId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl From<&str> for TargetId {
    fn from(value: &str) -> Self {
        Self(value.to_owned())
    }
}

/// 一个可回收候选项。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Finding {
    /// 稳定 id，由 target id 与路径内容哈希得出。
    pub id: String,
    pub target: TargetId,
    pub path: PathBuf,
    pub kind: EntryKind,
    pub bytes: u64,
    pub risk: Risk,
    /// 距最后一次变动多少天；无法得知时为 `None`。
    pub age_days: Option<u64>,
    pub note: String,
}

/// 计划里对单项采取的动作。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Action {
    /// 移入废纸篓（可恢复）。M2 才真正执行。
    MoveToTrash,
    /// 仅当目录为空时删除。
    RemoveIfEmpty,
}

/// 计划中被选中的一项。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SelectedItem {
    pub finding_id: String,
    pub action: Action,
    pub risk: Risk,
}

/// 未被选中及原因。审计与 UI 解释都靠它。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SkipNote {
    pub path: PathBuf,
    pub reason: String,
}

/// “智能投放”的决策留痕：为什么是这个档位。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DispatchTrace {
    /// `user` 表示用户显式指定，`auto` 表示策略选档。
    pub chosen_by: String,
    pub panel: Panel,
    pub min_bytes: u64,
    pub min_age_days: u64,
    pub reasons: Vec<String>,
}

/// 一次扫描的总体统计。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScanStats {
    pub targets_scanned: u64,
    pub files: u64,
    pub dirs: u64,
    pub bytes: u64,
    pub elapsed_ms: u64,
    pub walker: WalkerKind,
    /// 因时间预算提前收尾时为 true，结果不完整。
    pub partial: bool,
    pub unreadable_dirs: u64,
    pub warnings: Vec<String>,
}

/// 清理计划：扫描结果 + 选择结果 + 决策留痕。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Plan {
    pub schema_version: u32,
    pub panel: Panel,
    pub generated_at_unix: u64,
    /// 全部候选项（含未被选中的），供 UI 渲染开关。
    pub findings: Vec<Finding>,
    pub selected: Vec<SelectedItem>,
    pub skipped: Vec<SkipNote>,
    pub reclaimable_bytes: u64,
    pub dispatch: DispatchTrace,
    pub scan: ScanStats,
}

impl Plan {
    /// 预计可回收空间的 MiB 数（向下取整），给人类输出用。
    #[must_use]
    pub fn reclaimable_mib(&self) -> u64 {
        self.reclaimable_bytes / (1024 * 1024)
    }
}

/// 计划中的单项操作，只用于展示。M1 绝不执行。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Operation {
    pub finding_id: String,
    pub path: PathBuf,
    pub action: Action,
    pub bytes: u64,
    pub description: String,
}
