//! `.pkg` 安装回执读取：只读 `/private/var/db/receipts`，纯 Rust 解析，不调用 `pkgutil`。
//!
//! 回执 plist 提供 `PackageIdentifier` / `InstallLocation` 等元信息；
//! 同名的 `.bom` 记录安装时释放的文件路径。BOM 是 Apple 的私有二进制格式，
//! 这里采用**保守的字符串抽取**：识别绝对路径（`/` 开头）与相对路径（`./` 开头，
//! 按 `InstallLocation` 拼接归一化），过滤含 `..` 或控制字符的噪声；
//! 解析不到时优雅降级为空列表，绝不让整次扫描失败。

use std::path::{Component, Path, PathBuf};

use plist::Value;

/// 一条 `.pkg` 回执。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PkgReceipt {
    /// `PackageIdentifier`。
    pub pkg_id: String,
    /// `PackageVersion`；读不到时为空串。
    pub version: String,
    /// `InstallLocation`（可能是相对卷的路径）。
    pub install_location: Option<PathBuf>,
    /// 回执 plist 的绝对路径。
    pub plist_path: PathBuf,
    /// 同名的 `.bom` 路径（若存在）。
    pub bom_path: Option<PathBuf>,
    /// 从 BOM 抽出的绝对路径（可能为空 = 优雅降级）。
    pub paths: Vec<PathBuf>,
}

/// 读取一个 receipt 目录下的全部回执；不存在或不可读时返回空列表。
#[must_use]
pub fn read_receipts(receipts_dir: &Path) -> Vec<PkgReceipt> {
    let Ok(entries) = std::fs::read_dir(receipts_dir) else {
        return Vec::new();
    };
    let mut receipts = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().is_none_or(|ext| ext != "plist") {
            continue;
        }
        if let Some(receipt) = read_one_receipt(&path) {
            receipts.push(receipt);
        }
    }
    receipts.sort_by(|left, right| left.pkg_id.cmp(&right.pkg_id));
    receipts
}

/// 读取单个回执 plist 与同名 BOM。
fn read_one_receipt(plist_path: &Path) -> Option<PkgReceipt> {
    let value = Value::from_file(plist_path).ok()?;
    let dictionary = value.as_dictionary()?;
    let pkg_id = dictionary
        .get("PackageIdentifier")
        .and_then(Value::as_string)
        .map(str::trim)
        .filter(|id| !id.is_empty())
        .map(ToOwned::to_owned)
        .or_else(|| {
            plist_path
                .file_stem()
                .map(|stem| stem.to_string_lossy().into_owned())
        })?;
    let version = dictionary
        .get("PackageVersion")
        .and_then(Value::as_string)
        .unwrap_or_default()
        .to_owned();
    let install_location = dictionary
        .get("InstallLocation")
        .and_then(Value::as_string)
        .map(PathBuf::from);

    let bom_path = plist_path.with_extension("bom");
    let bom_path = bom_path.is_file().then_some(bom_path);
    let paths = bom_path
        .as_deref()
        .and_then(|path| std::fs::read(path).ok())
        .map(|bytes| parse_bom_paths(&bytes, install_location.as_deref()))
        .unwrap_or_default();

    Some(PkgReceipt {
        pkg_id,
        version,
        install_location,
        plist_path: plist_path.to_path_buf(),
        bom_path,
        paths,
    })
}

/// 从 BOM 字节中抽取路径字符串。
///
/// 真实 BOM 里常见两种写法：
/// - 绝对路径 `/Applications/Foo.app`；
/// - 相对安装位置的 `./Applications/Foo.app`。
///
/// 相对路径按 `install_location`（默认 `/`）拼接后词法归一化；
/// 含 `..`、控制字符或明显非路径的串直接丢弃。
#[must_use]
pub fn parse_bom_paths(bytes: &[u8], install_location: Option<&Path>) -> Vec<PathBuf> {
    let mut paths = Vec::new();
    for chunk in bytes.split(|byte| *byte == 0) {
        if chunk.len() < 2 || paths.len() >= 4096 {
            continue;
        }
        let Ok(text) = std::str::from_utf8(chunk) else {
            continue;
        };
        let Some(path) = normalize_bom_path(text, install_location) else {
            continue;
        };
        if !paths.contains(&path) {
            paths.push(path);
        }
    }
    paths
}

/// 把一条 BOM 字符串变成安全绝对路径。
fn normalize_bom_path(text: &str, install_location: Option<&Path>) -> Option<PathBuf> {
    let text = text.trim();
    if text.is_empty() || text.chars().any(|ch| ch.is_control() || ch == '\u{FFFD}') {
        return None;
    }
    let is_relative = text.starts_with("./");
    let raw = if is_relative {
        text.strip_prefix("./")?
    } else if text.starts_with('/') {
        text
    } else {
        return None;
    };
    if raw.is_empty() {
        return None;
    }
    let candidate = Path::new(raw);
    if candidate
        .components()
        .any(|component| matches!(component, Component::ParentDir))
    {
        return None;
    }

    let path = if is_relative {
        let base = install_location
            .filter(|base| base.is_absolute())
            .unwrap_or_else(|| Path::new("/"));
        base.join(raw)
    } else {
        PathBuf::from(raw)
    };
    let normalized = rinse_core::scope::normalize_lexical(&path);
    normalized.is_absolute().then_some(normalized)
}

/// 按主/子 Bundle ID 与应用路径筛选出关联回执。
#[must_use]
pub fn matching_receipts(
    receipts: &[PkgReceipt],
    bundle_ids: &[String],
    app_path: &Path,
) -> Vec<PkgReceipt> {
    receipts
        .iter()
        .filter(|receipt| {
            receipt_matches_id(receipt, bundle_ids) || receipt_matches_path(receipt, app_path)
        })
        .cloned()
        .collect()
}

/// 回执 ID 是否与任一主/子 Bundle ID 匹配（按点分段，避免 `com.foo` 命中 `com.foobar`）。
fn receipt_matches_id(receipt: &PkgReceipt, bundle_ids: &[String]) -> bool {
    bundle_ids.iter().any(|id| {
        receipt.pkg_id == *id
            || receipt.pkg_id.starts_with(&format!("{id}."))
            || receipt.pkg_id.ends_with(&format!(".{id}"))
    })
}

/// BOM 路径是否指向应用本体（或其内部）。
fn receipt_matches_path(receipt: &PkgReceipt, app_path: &Path) -> bool {
    receipt
        .paths
        .iter()
        .any(|path| path == app_path || path.starts_with(app_path))
}
