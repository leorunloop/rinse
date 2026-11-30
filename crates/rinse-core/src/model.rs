//! 领域模型：`Plan` 这份 JSON 契约及其共用枚举的唯一定义处。
//!
//! JSON 键一律英文 + snake_case；加字段不升 `SCHEMA_VERSION`，改名、删除、改类型
//! 或改字段语义必须升。

use std::fmt;
use std::path::PathBuf;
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
        .map_or(0, |elapsed| elapsed.as_secs())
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
    /// 全部档位，按从轻到重再到轻柔洗的声明顺序。
    pub const ALL: [Self; 4] = [Self::Quick, Self::Standard, Self::Heavy, Self::Delicate];

    /// JSON 与命令行里的写法（与 serde 的 snake_case 一致，由测试锁定）。
    #[must_use]
    pub const fn id(self) -> &'static str {
        match self {
            Self::Quick => "quick",
            Self::Standard => "standard",
            Self::Heavy => "heavy",
            Self::Delicate => "delicate",
        }
    }
}

impl fmt::Display for Panel {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.id())
    }
}

/// 一个候选项属于哪类垃圾。决定档位过滤与展示文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EntryKind {
    /// 应用缓存：按定义可重建。
    Cache,
    /// 日志与崩溃报告。
    Log,
    /// 窗口恢复状态。
    SavedState,
    /// Xcode 派生数据（构建产物与索引）。
    DerivedData,
    /// Xcode 归档（含 dSYM）。
    Archive,
    /// 真机调试的符号缓存。
    DeviceSupport,
    /// 废纸篓内容。
    Trash,
    /// 大文件（M2 的独立面板，M1 不产出）。
    LargeFile,
    /// 卸载残留（M2 的写路径，M1 不产出）。
    UninstallResidue,
    /// 以上都不是。
    Other,
}

impl EntryKind {
    /// JSON 里的写法（与 serde 的 snake_case 一致，由测试锁定）。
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
    /// JSON 里的写法（与 serde 的 snake_case 一致，由测试锁定）。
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

/// 完全磁盘访问（FDA）状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FdaState {
    /// 受保护目录读得到。
    Granted,
    /// 读取受保护目录被系统拒绝。
    Denied,
    /// 用来探测的目录都不存在，无从判断。
    Unknown,
}

/// 内存压力等级。
///
/// macOS 官方**只按等级**报告内存压力（`kern.memorystatus_vm_pressure_level`），
/// 不提供「压力百分比」。因此这里不存百分比：`Unknown` 表示这次没读到内核等级，
/// 调用方不得用自算公式冒充。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PressureLevel {
    /// 内核等级 1。
    Normal,
    /// 内核等级 2。
    Warning,
    /// 内核等级 4 及以上。
    Critical,
    /// 没读到内核等级。也是默认值：没采集过就不能假设「正常」。
    #[default]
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
    /// 由字符串构造。
    #[must_use]
    pub fn new(id: impl Into<String>) -> Self {
        Self(id.into())
    }

    /// 标识的字符串形式。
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
    /// 它来自哪个扫描目标。
    pub target: TargetId,
    /// 绝对路径。
    pub path: PathBuf,
    /// 垃圾类型，继承自扫描目标。
    pub kind: EntryKind,
    /// 这一项（文件，或整棵子树）的总字节数。
    pub bytes: u64,
    /// 风险等级，继承自扫描目标。
    pub risk: Risk,
    /// 距最后一次变动多少天；无法得知时为 `None`。
    pub age_days: Option<u64>,
    /// 给人看的补充说明：子项是「N 个文件」，目标根自身是目标表里的说明。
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
    /// 对应 [`Finding::id`]。
    pub finding_id: String,
    /// 将对它采取的动作。
    pub action: Action,
    /// 冗余带上风险等级，界面不必回查 `findings` 就能标色。
    pub risk: Risk,
}

/// 未被选中及原因。审计与 UI 解释都靠它。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SkipNote {
    /// 被跳过的候选路径。
    pub path: PathBuf,
    /// 给人看的原因。消费方不得解析这句话做逻辑。
    pub reason: String,
}

/// 这次的档位是谁选的。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ChosenBy {
    /// 用户显式指定。
    User,
    /// 策略按系统状态选档。
    Auto,
}

impl ChosenBy {
    /// JSON 里的写法（与 serde 的 snake_case 一致，由测试锁定）。
    #[must_use]
    pub const fn id(self) -> &'static str {
        match self {
            Self::User => "user",
            Self::Auto => "auto",
        }
    }
}

/// “智能投放”的决策留痕：为什么是这个档位。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DispatchTrace {
    /// 档位是用户指定的还是策略选的。
    pub chosen_by: ChosenBy,
    /// 最终生效的档位。
    pub panel: Panel,
    /// 本次生效的最小字节阈值。
    pub min_bytes: u64,
    /// 本次生效的最少未变动天数；0 表示不限制。
    pub min_age_days: u64,
    /// 给人看的选档理由，至少一条。
    pub reasons: Vec<String>,
}

/// 一次扫描的总体统计。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScanStats {
    /// 实际遍历完成的目标数。
    pub targets_scanned: u64,
    /// 各目标的文件数之和。
    pub files: u64,
    /// 各目标的目录数之和。
    pub dirs: u64,
    /// 各目标的字节数之和。
    pub bytes: u64,
    /// 各目标遍历耗时之和（毫秒）。
    pub elapsed_ms: u64,
    /// 用的是哪个遍历实现。
    pub walker: WalkerKind,
    /// 因时间预算提前收尾时为 true，结果不完整。
    pub partial: bool,
    /// 读不到的目录数。单独计数，不置 `partial`。
    pub unreadable_dirs: u64,
    /// 给人看的告警，形如「目标 id：原因」。
    pub warnings: Vec<String>,
}

/// 清理计划：扫描结果 + 选择结果 + 决策留痕。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Plan {
    /// 恒为 [`SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 本次生效的档位。
    pub panel: Panel,
    /// 计划生成时间（Unix 秒）。
    pub generated_at_unix: u64,
    /// 全部候选项（含未被选中的），供 UI 渲染开关。
    pub findings: Vec<Finding>,
    /// 本档位会处理的项。
    pub selected: Vec<SelectedItem>,
    /// 未入选的项与原因；与 `selected` 合起来覆盖全部候选。
    pub skipped: Vec<SkipNote>,
    /// 入选项的字节之和；嵌套去重后不重复计数。
    pub reclaimable_bytes: u64,
    /// 选档留痕。
    pub dispatch: DispatchTrace,
    /// 扫描统计。
    pub scan: ScanStats,
}

/// 计划中的单项操作，只用于展示。M1 绝不执行。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Operation {
    /// 对应 [`Finding::id`]。
    pub finding_id: String,
    /// 操作对象的绝对路径。
    pub path: PathBuf,
    /// 要执行的动作。
    pub action: Action,
    /// 预计回收的字节数。
    pub bytes: u64,
    /// 给人看的一句话描述。
    pub description: String,
}
