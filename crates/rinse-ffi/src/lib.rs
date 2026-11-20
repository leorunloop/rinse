//! Rinse 的 C ABI：M3 的 SwiftUI 壳只经由 JSON 字符串调用 Rust，不链接 Rust 类型。
//!
//! 五个入口：
//!
//! - [`rinse_abi_version`]：函数签名与调用约定的版本（当前 2）；
//! - [`rinse_scan_json`]：同步执行一次 scan → plan，返回 `Plan` JSON 堆字符串，失败返回空指针；
//! - [`rinse_status_json`]：瞬时系统读数（CPU 恒为 `null`）；
//! - [`rinse_sample_json`]：带 CPU 的读数，供桌面端按 1 Hz 轮询；
//! - [`rinse_string_free`]：释放上面返回的字符串（Rust 分配、Rust 释放，不能用 `free`）。
//!
//! 边界约定：
//!
//! - 跨语言只传 UTF-8 JSON 字符串，`schema_version = 2`，与 `rinse plan --json` 完全一致；
//! - 不做业务判断：扫描每次都从请求里重新构造；唯一的全局状态是 CPU 采样器
//!   （见 [`CPU_SAMPLER`]），它只影响 `sample` 的 `cpu` 字段；
//! - 同步阻塞：一次扫描可能跑数十秒，调用方必须放到后台队列；
//! - 失败只用空指针 + stderr 日志表达，不做部分输出。
//!
//! 线程安全：可并发调用；返回的字符串互相独立，可在任意线程释放，但同一指针只能释放一次。
//! CPU 采样器由 `Mutex` 保护，并发调用的结果会按调用顺序配对。

// FFI 边界本质上就是 unsafe（解引用 C 指针、转移堆字符串所有权）。
// `rinse-core` 已 `#![forbid(unsafe_code)]`，风险被收窄到本 crate 的这一层。
#![allow(unsafe_code)]

use std::ffi::{CStr, CString, c_char};
use std::panic;
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::Mutex;
use std::time::Duration;

use rinse_ai::{DispatchPolicy, HeuristicPolicy};
use rinse_core::{CpuStat, DispatchTrace, Panel, PlanConfig, WalkOptions, Walker, build, scan};
use rinse_macos::{
    CpuSampler, fast_walk::FastWalker, portable_walk::PortableWalker, stats, targets,
};
use serde::Deserialize;

/// 本 crate 的 C ABI 版本。
///
/// 只描述函数签名与调用约定，与 JSON 里的 [`rinse_core::SCHEMA_VERSION`] **独立演进**：
/// 加字段、改字段、删字段都只升 `schema_version`（v2 的 `status` 就是这种），
/// 只有增删导出函数或改参数/返回值才递增这个常量。
///
/// `2`：新增 [`rinse_sample_json`]（CPU 采样入口）。
pub const ABI_VERSION: u32 = 2;

/// `rinse_scan_json` 的请求。除 `home` 外全部可省略。
#[derive(Debug, Deserialize)]
struct ScanRequest {
    /// 扫描根，必须绝对路径；扫描结果只会落在它之内。
    home: PathBuf,
    #[serde(default)]
    panel: PanelArg,
    #[serde(default)]
    walker: WalkerArg,
    /// 整次扫描的总预算（秒）；省略表示不限制。
    ///
    /// `rinse_core::scanner` 按已用时间为每个目标递减分配剩余额度，用尽即停止
    /// 后续目标并置 `partial = true`（本请求的 `max_seconds` 不是每目标各给一份）。
    #[serde(default)]
    max_seconds: Option<u64>,
}

/// 请求里的面板；`auto` 表示交给 [`HeuristicPolicy`] 选档。
#[derive(Debug, Default, Clone, Copy, Deserialize)]
#[serde(rename_all = "snake_case")]
enum PanelArg {
    Quick,
    Standard,
    Heavy,
    Delicate,
    #[default]
    Auto,
}

impl PanelArg {
    /// 显式档位返回 `Some`；`auto` 返回 `None`，由策略层决定。
    const fn explicit(self) -> Option<Panel> {
        match self {
            Self::Quick => Some(Panel::Quick),
            Self::Standard => Some(Panel::Standard),
            Self::Heavy => Some(Panel::Heavy),
            Self::Delicate => Some(Panel::Delicate),
            Self::Auto => None,
        }
    }
}

/// 请求里的遍历器；默认 `fast`（`getattrlistbulk`），`portable` 用于对照与兼容。
#[derive(Debug, Default, Clone, Copy, Deserialize)]
#[serde(rename_all = "snake_case")]
enum WalkerArg {
    #[default]
    Fast,
    Portable,
}

/// FFI 内部错误：只用来记录 stderr，对外一律是空指针。
#[derive(Debug, thiserror::Error)]
enum FfiError {
    #[error("请求 JSON 非法：{0}")]
    Request(serde_json::Error),
    #[error("home 必须是绝对路径：{0}")]
    Home(PathBuf),
    #[error("响应序列化失败：{0}")]
    Serialize(serde_json::Error),
}

/// 请求文本 → `Plan` JSON。纯 Rust 部分，便于单测与复用。
fn scan_to_json(request_json: &str) -> Result<String, FfiError> {
    let request: ScanRequest = serde_json::from_str(request_json).map_err(FfiError::Request)?;
    if request.home.as_os_str().is_empty() || !request.home.is_absolute() {
        return Err(FfiError::Home(request.home));
    }

    let (panel, dispatch) = choose_panel(&request);
    let walker: Box<dyn Walker> = match request.walker {
        WalkerArg::Fast => Box::new(FastWalker::new(false)),
        // 平台层冻结签名给的是 `PortableWalker::default()`；它当前是 unit struct，
        // clippy 会建议直接写 `PortableWalker`，但这里以契约为准。
        #[allow(clippy::default_constructed_unit_structs)]
        WalkerArg::Portable => Box::new(PortableWalker::default()),
    };
    let walk_options = WalkOptions {
        max_seconds: request.max_seconds,
        ..WalkOptions::default()
    };

    let targets = targets::targets_for(&request.home);
    let outcome = scan(&targets, walker.as_ref(), panel, &walk_options);
    let plan = build(
        &request.home,
        outcome.findings,
        &PlanConfig::for_panel(panel),
        dispatch,
        outcome.stats,
    );
    serde_json::to_string(&plan).map_err(FfiError::Serialize)
}

/// 面板 + 决策留痕：显式档位记 `user`，`auto` 记 `auto`（状态读取失败则退回标准洗）。
fn choose_panel(request: &ScanRequest) -> (Panel, DispatchTrace) {
    if let Some(panel) = request.panel.explicit() {
        return (panel, user_trace(panel));
    }
    match stats::status_for(&request.home) {
        Ok(status) => {
            let decision = HeuristicPolicy.decide(&status.disk, &status.memory);
            let trace = DispatchTrace {
                chosen_by: "auto".to_owned(),
                panel: decision.panel,
                min_bytes: decision.min_bytes,
                min_age_days: decision.min_age_days,
                reasons: decision.reasons,
            };
            (decision.panel, trace)
        }
        Err(err) => {
            eprintln!("rinse-ffi: 读取系统状态失败（{err}），退回标准洗");
            (Panel::Standard, fallback_trace())
        }
    }
}

/// 用户显式指定档位的留痕。
fn user_trace(panel: Panel) -> DispatchTrace {
    let cfg = PlanConfig::for_panel(panel);
    DispatchTrace {
        chosen_by: "user".to_owned(),
        panel,
        min_bytes: cfg.min_bytes,
        min_age_days: cfg.min_age_days,
        reasons: vec!["用户指定档位".to_owned()],
    }
}

/// `auto` 选档失败时的保守退路：标准洗，阈值与 [`PlanConfig::for_panel`] 一致。
fn fallback_trace() -> DispatchTrace {
    let cfg = PlanConfig::for_panel(Panel::Standard);
    DispatchTrace {
        chosen_by: "auto".to_owned(),
        panel: Panel::Standard,
        min_bytes: cfg.min_bytes,
        min_age_days: cfg.min_age_days,
        reasons: vec!["无法读取系统状态，退回标准洗".to_owned()],
    }
}

/// 返回本库的 C ABI 版本（当前 2）。不会失败。
#[unsafe(no_mangle)]
pub extern "C" fn rinse_abi_version() -> u32 {
    ABI_VERSION
}

/// 同步执行一次扫描 + 计划，返回 `Plan` JSON；失败返回空指针。
///
/// # Safety
///
/// `request_json` 必须满足下列之一：
///
/// - 空指针（调用方用空指针表达“没有请求”，本函数直接返回空指针）；
/// - 指向一段有效、只读、以 NUL 结尾的 UTF-8 字节，且该内存在本调用结束前保持有效。
///
/// 违反上述契约（悬垂/非 UTF-8/未终止）会导致未定义行为。返回的指针非空时，
/// 必须用 [`rinse_string_free`] 释放，不能 `free()`，也不能重复释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_scan_json(request_json: *const c_char) -> *mut c_char {
    if request_json.is_null() {
        eprintln!("rinse-ffi: request_json 为空指针");
        return ptr::null_mut();
    }
    // SAFETY: 调用方契约保证 request_json 非空、以 NUL 结尾且在本调用期间有效。
    let Ok(text) = (unsafe { CStr::from_ptr(request_json) }).to_str() else {
        eprintln!("rinse-ffi: 请求不是合法的 UTF-8");
        return ptr::null_mut();
    };

    // 绝不让 Rust 的 panic 跨过 C 边界（那属于未定义行为）。
    let result = panic::catch_unwind(|| scan_to_json(text));
    let json = match result {
        Ok(Ok(json)) => json,
        Ok(Err(err)) => {
            eprintln!("rinse-ffi: {err}");
            return ptr::null_mut();
        }
        Err(_) => {
            eprintln!("rinse-ffi: 内部 panic，已在本层拦截");
            return ptr::null_mut();
        }
    };

    match CString::new(json) {
        // `.into_raw()` 把所有权交给调用方；与 `rinse_string_free` 的 `CString::from_raw` 配对。
        Ok(c_string) => c_string.into_raw(),
        Err(_) => {
            eprintln!("rinse-ffi: 响应包含 NUL 字节");
            ptr::null_mut()
        }
    }
}

/// CPU 采样窗口：桌面端按 1 Hz 轮询，因此窗口按 1 秒算。
const SAMPLE_WINDOW: Duration = Duration::from_millis(1000);

/// 进程内的 CPU 采样状态。
///
/// CPU 使用率必须由两次累计 tick 求差得到，所以这里要保存上一份 tick。
/// 这是本 crate 唯一的全局可变状态：只影响 [`rinse_sample_json`] 的 `cpu` 字段，
/// 不参与扫描、选档或任何判断。首次调用没有基准，返回 `cpu: null`（不编造百分比）。
static CPU_SAMPLER: Mutex<Option<CpuSampler>> = Mutex::new(None);

/// 解析可选的 `home` 参数：空指针或空字符串表示当前用户的 home。
///
/// 非法输入（非 UTF-8、不是绝对路径）返回 `None`，错误写 stderr。
fn home_from_c(home: *const c_char) -> Option<PathBuf> {
    let resolved = if home.is_null() {
        rinse_macos::paths::home()
    } else {
        // SAFETY: 调用方契约保证 home 非空、以 NUL 结尾且在本调用期间有效。
        let Ok(text) = (unsafe { CStr::from_ptr(home) }).to_str() else {
            eprintln!("rinse-ffi: home 不是合法的 UTF-8");
            return None;
        };
        if text.is_empty() {
            rinse_macos::paths::home()
        } else {
            PathBuf::from(text)
        }
    };
    if !resolved.is_absolute() {
        eprintln!("rinse-ffi: home 必须是绝对路径：{}", resolved.display());
        return None;
    }
    Some(resolved)
}

/// 采集一次状态并序列化；`cpu` 由调用方决定（瞬时读数为 `None`）。
fn status_to_json(home: &Path, cpu: Option<CpuStat>) -> Result<String, String> {
    let mut report = stats::status_for(home).map_err(|err| format!("读取系统状态失败：{err}"))?;
    report.cpu = cpu;
    serde_json::to_string(&report).map_err(|err| format!("状态序列化失败：{err}"))
}

/// 从进程内采样器取一次 CPU 使用率。
///
/// 首次调用、窗口内 tick 未增长、或距上次调用超过 3 倍窗口（睡眠/挂起）时返回 `None`，
/// 由界面显示「—」，**不显示 0%**。
fn sample_cpu() -> Option<CpuStat> {
    let mut guard = match CPU_SAMPLER.lock() {
        Ok(guard) => guard,
        // 锁被 poison 不影响内部状态的一致性（只是上一份 tick），继续用。
        Err(poisoned) => poisoned.into_inner(),
    };
    let sampler = guard.get_or_insert_with(|| CpuSampler::new(SAMPLE_WINDOW));
    match sampler.sample() {
        Ok(cpu) => cpu,
        Err(err) => {
            eprintln!("rinse-ffi: CPU 采样失败：{err}");
            None
        }
    }
}

/// 读取一次系统状态（磁盘 / 内存 / swap / 完全磁盘访问），返回 `StatusReport` JSON。
///
/// 这是**瞬时**读数：`cpu` 恒为 `null`（未采样不等于 0%）。需要 CPU 用
/// [`rinse_sample_json`]。
///
/// # Safety
///
/// `home` 必须是空指针，或指向一段有效、只读、以 NUL 结尾的 UTF-8 字节，且该内存
/// 在本调用结束前保持有效。空指针表示“用当前用户的 home”（`RINSE_HOME` 优先，
/// 其次 `$HOME`）。返回非空时必须用 [`rinse_string_free`] 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_status_json(home: *const c_char) -> *mut c_char {
    let Some(home) = home_from_c(home) else {
        return ptr::null_mut();
    };
    let result = panic::catch_unwind(|| status_to_json(&home, None));
    match result {
        Ok(Ok(json)) => json_into_c(json),
        Ok(Err(err)) => {
            eprintln!("rinse-ffi: {err}");
            ptr::null_mut()
        }
        Err(_) => {
            eprintln!("rinse-ffi: 内部 panic，已在本层拦截");
            ptr::null_mut()
        }
    }
}

/// 读取一次系统状态，**并带上 CPU 使用率**（桌面端 1 Hz 轮询用）。
///
/// 与 [`rinse_status_json`] 的差别只有 `cpu` 字段：
///
/// - 第一次调用：`cpu: null`（没有上一份 tick 基准）；
/// - 之后每次调用：返回「距上次调用」这段窗口内的 CPU 使用率；
/// - 调用间隔超过 3 倍窗口（默认 3 秒）视为睡眠/挂起，该次样本丢弃、`cpu: null`。
///
/// 两次调用之间建议间隔 1 秒：macOS 的 tick 是 100 Hz/核，窗口过短会让量化误差变大。
/// 本函数不阻塞（只读 tick，不 sleep），调用方自己控制节奏，因此不能放在主线程做
/// 忙轮询。
///
/// # Safety
///
/// 同 [`rinse_status_json`]：`home` 是空指针或以 NUL 结尾的合法 UTF-8 C 字符串；
/// 返回非空时必须用 [`rinse_string_free`] 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_sample_json(home: *const c_char) -> *mut c_char {
    let Some(home) = home_from_c(home) else {
        return ptr::null_mut();
    };
    let result = panic::catch_unwind(|| status_to_json(&home, sample_cpu()));
    match result {
        Ok(Ok(json)) => json_into_c(json),
        Ok(Err(err)) => {
            eprintln!("rinse-ffi: {err}");
            ptr::null_mut()
        }
        Err(_) => {
            eprintln!("rinse-ffi: 内部 panic，已在本层拦截");
            ptr::null_mut()
        }
    }
}

/// JSON 文本 → 由 Rust 持有、交给 C 的堆字符串；含 NUL 时返回空指针。
fn json_into_c(json: String) -> *mut c_char {
    match CString::new(json) {
        Ok(c_string) => c_string.into_raw(),
        Err(_) => {
            eprintln!("rinse-ffi: 响应包含 NUL 字节");
            ptr::null_mut()
        }
    }
}

/// 释放 [`rinse_scan_json`] / [`rinse_status_json`] / [`rinse_sample_json`] 返回的字符串。
/// 对空指针是安全的空操作。
///
/// # Safety
///
/// `s` 必须是 [`rinse_scan_json`] / [`rinse_status_json`] 返回且尚未释放的指针，或空指针。
/// 同一指针只能释放一次；释放后不得再使用。传入其他来源的指针是未定义行为
/// （Rust 与 C 的分配器不保证相同，不能混用 `free()`）。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_string_free(s: *mut c_char) {
    if s.is_null() {
        return;
    }
    // SAFETY: 调用方契约保证 s 来自 CString::into_raw()（即上面的返回值）且只释放一次。
    unsafe { drop(CString::from_raw(s)) };
}
