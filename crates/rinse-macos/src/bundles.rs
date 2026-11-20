//! 应用包元数据：读取 `.app/Contents/Info.plist`。
//!
//! 只读取指定 `.app` 的 plist，不遍历应用包内部，也不读取任何其他文件。

use std::path::{Path, PathBuf};

use plist::Value;

use crate::PlatformError;

/// 一个应用包的元数据。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BundleInfo {
    /// `CFBundleIdentifier`，卸载残留匹配的唯一依据。
    pub id: String,
    /// 展示名：`CFBundleDisplayName` > `CFBundleName` > `.app` 文件名。
    pub name: String,
    /// 版本：`CFBundleShortVersionString` > `CFBundleVersion`，都没有时为空串。
    pub version: String,
    /// 传入的 `.app` 路径（原样返回，便于报告里指回应用本体）。
    pub path: PathBuf,
}

/// 读取并校验一个 `.app` 包。
///
/// 失败情形：
/// - 缺 `Contents/Info.plist` → [`PlatformError::NotABundle`]；
/// - plist 存在但无法解析 → [`PlatformError::Plist`]；
/// - plist 不是字典或没有非空的 `CFBundleIdentifier` → [`PlatformError::NotABundle`]
///   （没有 id 就无法做精确残留匹配，宁可报错也不猜）。
pub fn bundle_info(app: &Path) -> Result<BundleInfo, PlatformError> {
    let plist_path = app.join("Contents").join("Info.plist");
    if !plist_path.is_file() {
        return Err(PlatformError::NotABundle {
            path: app.to_path_buf(),
        });
    }

    let value = Value::from_file(&plist_path).map_err(|source| PlatformError::Plist {
        path: plist_path.clone(),
        source,
    })?;
    let Some(dictionary) = value.as_dictionary() else {
        return Err(PlatformError::NotABundle {
            path: app.to_path_buf(),
        });
    };

    let Some(id) = first_non_empty(dictionary, &["CFBundleIdentifier"]) else {
        return Err(PlatformError::NotABundle {
            path: app.to_path_buf(),
        });
    };
    let name = first_non_empty(dictionary, &["CFBundleDisplayName", "CFBundleName"])
        .unwrap_or_else(|| {
            app.file_stem()
                .map(|stem| stem.to_string_lossy().into_owned())
                .unwrap_or_else(|| id.clone())
        });
    let version = first_non_empty(
        dictionary,
        &["CFBundleShortVersionString", "CFBundleVersion"],
    )
    .unwrap_or_default();

    Ok(BundleInfo {
        id,
        name,
        version,
        path: app.to_path_buf(),
    })
}

/// 按优先级取第一个非空字符串。
fn first_non_empty(dictionary: &plist::Dictionary, keys: &[&str]) -> Option<String> {
    keys.iter()
        .filter_map(|key| dictionary.get(key).and_then(Value::as_string))
        .map(str::trim)
        .find(|value| !value.is_empty())
        .map(ToOwned::to_owned)
}
