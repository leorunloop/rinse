//! `apply` 与 `rollback` 共用的安全校验。
//!
//! 这些检查是写路径的全部护栏，任何一条去掉都会让某类误删重新变得可能。
//! 每个函数都只回答「能不能动」，判断依据写在自己的文档里。

use std::path::{Path, PathBuf};

use crate::apply::ApplySkipCode;
use crate::model::Risk;
use crate::scope;

/// 批次 id 允许的字符集上限长度。批次 id 会直接拼进文件名，必须收紧。
const MAX_BATCH_ID_LEN: usize = 128;

/// 批次 id 是否安全。
///
/// 只允许 ASCII 字母、数字、`-`、`_`：批次 id 会被拼成
/// `<dir>/<batch_id>.json`，允许 `/` 或 `.` 就等于允许 `../` 穿越出 journal 目录。
#[must_use]
pub fn is_valid_batch_id(batch_id: &str) -> bool {
    !batch_id.is_empty()
        && batch_id.len() <= MAX_BATCH_ID_LEN
        && batch_id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// 废纸篓目录：`$HOME/.Trash`。
#[must_use]
pub fn trash_dir(home: &Path) -> PathBuf {
    home.join(".Trash")
}

/// 归一化后的废纸篓目录。
#[must_use]
pub fn sanitized_trash_dir(home: &Path) -> PathBuf {
    scope::normalize_lexical(&trash_dir(home))
}

/// 路径是否严格落在废纸篓之内（不等于废纸篓自身）。
///
/// 接受两处：`$HOME/.Trash`，以及**真实用户废纸篓** `~/.Trash`。
/// 后者不是冗余：系统 `trashItem` 永远把文件放进用户的废纸篓，而不是扫描根下的
/// 同名目录——测试夹具的 home 是临时目录，落点却在真实 `~/.Trash` 里。
/// 判据始终是「落点位于某个 `.Trash` 目录之下」，因此仍然拦得住伪造的越界路径。
#[must_use]
pub fn is_inside_trash(home: &Path, trashed_path: &Path) -> bool {
    let normalized = scope::normalize_lexical(trashed_path);
    if inside(&sanitized_trash_dir(home), &normalized) {
        return true;
    }
    match std::env::var_os("HOME") {
        Some(real_home) => inside(&trash_dir(Path::new(&real_home)), &normalized),
        None => false,
    }
}

fn inside(trash: &Path, normalized: &Path) -> bool {
    let trash = scope::normalize_lexical(trash);
    normalized != trash && normalized.starts_with(&trash)
}

/// 一条跳过说明：结构化分类 + 给人看的文案 + 需要用户处理的对象。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SkipReason {
    /// 机器可读的分类；界面按它聚合，不解析 [`Self::reason`]。
    pub code: ApplySkipCode,
    /// 占用目标的进程名（已排序去重）；只有 [`ApplySkipCode::InUse`] 可能非空。
    pub blocking_processes: Vec<String>,
    /// 给人看的逐条原因。
    pub reason: String,
}

impl SkipReason {
    /// 不带进程名单的跳过。
    fn new(code: ApplySkipCode, reason: String) -> Self {
        Self {
            code,
            blocking_processes: Vec::new(),
            reason,
        }
    }

    /// 占用探测本身失败（不是「确认被占用」）：错误文本原样保留给人看。
    pub(crate) fn probe_failed(reason: String) -> Self {
        Self::new(ApplySkipCode::ProbeFailed, reason)
    }
}

/// 单条待执行项的校验结论。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ItemCheck {
    /// 可以执行。
    Ready(PathBuf),
    /// 跳过，附带结构化分类与给人看的原因。
    Skip(SkipReason),
}

/// 执行前的**风险与允许域**校验（5 项里的第 1、2 项）。
///
/// `allow_caution` 为 `false` 时 `Caution` 与 `High` 都会被拒；`High` 无论如何都拒。
/// 返回归一化后的路径，后续检查与执行都用这一份，避免两条路径各判一次。
#[must_use]
pub fn check_risk_and_scope(
    home: &Path,
    path: &Path,
    risk: Risk,
    allow_caution: bool,
) -> ItemCheck {
    match risk {
        Risk::High => {
            return ItemCheck::Skip(SkipReason::new(
                ApplySkipCode::RiskDenied,
                "高风险项永不参与清理".to_owned(),
            ));
        }
        Risk::Caution if !allow_caution => {
            return ItemCheck::Skip(SkipReason::new(
                ApplySkipCode::RiskDenied,
                "本批次未授权清理谨慎项".to_owned(),
            ));
        }
        Risk::Safe | Risk::Caution => {}
    }
    match scope::ensure_under_home(home, path) {
        Ok(normalized) => ItemCheck::Ready(normalized),
        Err(err) => ItemCheck::Skip(SkipReason::new(
            ApplySkipCode::OutOfScope,
            format!("越出允许域：{err}"),
        )),
    }
}

/// 第 3 项：`lstat` 复验——必须存在，且**本身不是符号链接**。
///
/// 用 `symlink_metadata` 而不是 `metadata`：后者会跟随链接，攻击者把目标换成
/// 指向别处的 symlink 时，跟随就会删掉链接指向的东西。
#[must_use]
pub fn check_exists_and_not_symlink(path: &Path) -> ItemCheck {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() => ItemCheck::Skip(SkipReason::new(
            ApplySkipCode::Symlink,
            "目标已变成符号链接，拒绝跟随".to_owned(),
        )),
        Ok(_) => ItemCheck::Ready(path.to_path_buf()),
        Err(err) => ItemCheck::Skip(SkipReason::new(
            ApplySkipCode::Missing,
            format!("目标已不存在或无法读取：{err}"),
        )),
    }
}

/// 第 4 项：同设备边界——目标与 `$HOME` 必须在同一个卷上。
///
/// 跨卷意味着外接盘被挂进了 `$HOME`，把外接盘上的目录移进内置盘废纸篓会变成
/// 一次跨设备复制，既慢又可能半途失败。
#[cfg(unix)]
#[must_use]
pub fn check_same_device(home: &Path, path: &Path) -> ItemCheck {
    use std::os::unix::fs::MetadataExt;

    let home_dev = match std::fs::metadata(home) {
        Ok(meta) => meta.dev(),
        Err(err) => {
            return ItemCheck::Skip(SkipReason::new(
                ApplySkipCode::CrossDevice,
                format!("无法读取 $HOME 所在设备：{err}"),
            ));
        }
    };
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.dev() != home_dev => ItemCheck::Skip(SkipReason::new(
            ApplySkipCode::CrossDevice,
            "目标位于其他卷（可能是外接盘），拒绝移出".to_owned(),
        )),
        Ok(_) => ItemCheck::Ready(path.to_path_buf()),
        Err(err) => ItemCheck::Skip(SkipReason::new(
            ApplySkipCode::Missing,
            format!("目标已不存在或无法读取：{err}"),
        )),
    }
}

/// 非 Unix 平台的占位实现：没有 `devid` 概念，只复验存在性。
#[cfg(not(unix))]
#[must_use]
pub fn check_same_device(_home: &Path, path: &Path) -> ItemCheck {
    check_exists_and_not_symlink(path)
}

/// 第 6 项：目标当前没有被进程占用。
///
/// 这一项防的不是恶意竞态，而是最常见的现实情形：用户正在用浏览器，
/// 却在清理它的缓存目录。移走正在被写的文件轻则失败，重则让应用出错。
///
/// 判据交给 [`crate::write_ports::PathUsageProbe`]；这里只负责把结果翻译成
/// 「跳过 + 原因」，并在原因里点名是哪个进程，方便用户先退出再重试。
#[must_use]
pub fn check_not_in_use(path: &Path, processes: Result<Vec<String>, String>) -> ItemCheck {
    match processes {
        Ok(names) if names.is_empty() => ItemCheck::Ready(path.to_path_buf()),
        Ok(mut names) => {
            // 契约承诺名单是排序去重的：探针实现可能来自任意来源，在这里收口一次。
            names.sort();
            names.dedup();
            let reason = format!("有进程正在使用（{}），请先退出后重试", names.join("、"));
            ItemCheck::Skip(SkipReason {
                code: ApplySkipCode::InUse,
                blocking_processes: names,
                reason,
            })
        }
        // 查不清就不动：宁可少清一项，也不要冒险移走可能正在被写的目录。
        Err(err) => ItemCheck::Skip(SkipReason::new(
            ApplySkipCode::ProbeFailed,
            format!("无法确认是否被占用，保守跳过：{err}"),
        )),
    }
}

/// 第 5 项：批次内去重与父子嵌套。
///
/// `seen` 是已接受项归一化后的路径。父目录已经在批次里时，子路径会被父目录一并移走，
/// 再单独处理它就是处理一个不存在的路径，所以直接跳过。
#[must_use]
pub fn check_within_batch(seen: &[PathBuf], path: &Path) -> ItemCheck {
    for accepted in seen {
        if accepted == path {
            return ItemCheck::Skip(SkipReason::new(
                ApplySkipCode::DuplicateOrNested,
                "与批次内已有条目重复".to_owned(),
            ));
        }
        // 归一化路径逐段比较：`/a/b`.starts_with(`/a`) 为真且不等，即父子关系。
        if path.starts_with(accepted) {
            return ItemCheck::Skip(SkipReason::new(
                ApplySkipCode::DuplicateOrNested,
                format!(
                    "父目录 {} 已在本批次移出，子路径一并跳过",
                    accepted.display()
                ),
            ));
        }
    }
    ItemCheck::Ready(path.to_path_buf())
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    #[test]
    fn cross_device_target_is_skipped() {
        let home = std::env::temp_dir();
        let check = check_same_device(&home, Path::new("/dev/null"));
        match check {
            ItemCheck::Skip(skip) => assert_eq!(skip.code, ApplySkipCode::CrossDevice),
            ItemCheck::Ready(_) => panic!("/dev 与临时目录不应在同一设备"),
        }
    }
}
