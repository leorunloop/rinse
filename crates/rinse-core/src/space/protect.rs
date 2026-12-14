//! 受保护路径与轻量语义标签规则。
//!
//! 这里只做词法比较与名称匹配：不 `stat`、不打开文件、不跟随符号链接。

use std::borrow::Cow;
use std::path::{Path, PathBuf};

use super::model::{SpaceGuideTarget, SpaceNodeKind, SpaceTagFlags};

/// APFS 数据卷的挂载根；扫描 FullDisk 时实际根目录会落在它上面。
const DATA_VOLUME_ROOT: &str = "/System/Volumes/Data";

/// 受保护路径的判定结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProtectedMatch {
    /// 给人看的原因。
    pub reason: String,
    /// 可选的引导目标。
    pub guide: Option<SpaceGuideTarget>,
}

/// 判断路径是否受保护，并给出原因与引导目标。
///
/// `home` 是当前用户的 home；`path` 与 `home` 都应当是绝对路径。
#[must_use]
pub fn protected_match(path: &Path, home: &Path) -> Option<ProtectedMatch> {
    if path == Path::new(DATA_VOLUME_ROOT) {
        return None;
    }
    let policy = policy_path(path);
    let path = policy.as_ref();
    if path == Path::new("/") {
        return Some(protected("系统根目录", None));
    }
    for root in ["/System", "/usr", "/bin", "/sbin", "/Library"] {
        if under(path, Path::new(root)) {
            return Some(protected("macOS 系统目录", None));
        }
    }
    if under(path, Path::new("/Applications")) {
        return Some(protected("应用程序目录", Some(SpaceGuideTarget::Uninstall)));
    }
    if path == home {
        return Some(protected("用户主目录", None));
    }

    let library = home.join("Library");
    if path == library {
        return Some(protected("用户资源库根目录", None));
    }
    for name in [
        "Keychains",
        "Preferences",
        "Application Support",
        "Containers",
        "Group Containers",
        "Mail",
        "Messages",
    ] {
        if under(path, &library.join(name)) {
            return Some(protected("用户资源库核心目录", None));
        }
    }
    if under(path, &library.join("Caches")) {
        return Some(ProtectedMatch {
            reason: "缓存目录，建议在清理页处理".to_owned(),
            guide: Some(SpaceGuideTarget::Clean),
        });
    }
    None
}

/// 根据路径给出引导目标；不判断是否受保护。
#[must_use]
pub fn guide_for_path(path: &Path, home: &Path) -> Option<SpaceGuideTarget> {
    if path == Path::new(DATA_VOLUME_ROOT) {
        return None;
    }
    let policy = policy_path(path);
    let path = policy.as_ref();
    if under(path, Path::new("/Applications")) {
        return Some(SpaceGuideTarget::Uninstall);
    }
    if under(path, &home.join("Library").join("Caches")) {
        return Some(SpaceGuideTarget::Clean);
    }
    None
}

/// 名称是否命中构建产物目录。
#[must_use]
pub fn is_build_artifact_name(name: &str) -> bool {
    matches!(
        name,
        "node_modules"
            | "target"
            | ".venv"
            | "venv"
            | "DerivedData"
            | ".gradle"
            | "Pods"
            | "__pycache__"
            | ".next"
            | ".nuxt"
            | "dist"
            | "build"
    )
}

/// 名称/扩展名是否命中安装包与归档。
#[must_use]
pub fn is_installer_archive_name(name: &str) -> bool {
    extension_is(
        name,
        &[
            "dmg", "pkg", "mpkg", "iso", "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar",
        ],
    )
}

/// 名称/扩展名是否命中媒体与工程文件。
#[must_use]
pub fn is_media_project_name(name: &str) -> bool {
    extension_is(
        name,
        &[
            "mp4", "mov", "mkv", "avi", "prores", "wav", "psd", "aep", "prproj", "blend",
        ],
    )
}

/// 名称/扩展名是否命中模型与镜像文件。
#[must_use]
pub fn is_model_image_name(name: &str) -> bool {
    extension_is(
        name,
        &["gguf", "safetensors", "bin", "qcow2", "vmdk", "img"],
    )
}

/// 根据名称与目录形态推导语义标签。
#[must_use]
pub fn semantic_tags(name: &str, kind: SpaceNodeKind) -> SpaceTagFlags {
    let mut tags = SpaceTagFlags::empty();
    if kind == SpaceNodeKind::Dir && is_build_artifact_name(name) {
        tags = tags.union(SpaceTagFlags::BUILD_ARTIFACT);
    }
    if is_installer_archive_name(name) {
        tags = tags.union(SpaceTagFlags::INSTALLER_ARCHIVE);
    }
    if is_media_project_name(name) {
        tags = tags.union(SpaceTagFlags::MEDIA_PROJECT);
    }
    if is_model_image_name(name) {
        tags = tags.union(SpaceTagFlags::MODEL_IMAGE);
    }
    tags
}

/// 是否是已知 macOS Bundle 后缀（大小写不敏感）。
#[must_use]
pub fn is_bundle_name(name: &str) -> bool {
    extension_is(
        name,
        &[
            "app",
            "photoslibrary",
            "xcodeproj",
            "xcworkspace",
            "vmwarevm",
            "fcpbundle",
            "logicx",
            "band",
            "playground",
        ],
    )
}

fn protected(reason: &str, guide: Option<SpaceGuideTarget>) -> ProtectedMatch {
    ProtectedMatch {
        reason: reason.to_owned(),
        guide,
    }
}

fn under(path: &Path, root: &Path) -> bool {
    path == root || path.starts_with(root)
}

/// 把数据卷上的绝对路径映射回系统卷视角，复用同一套保护规则。
fn policy_path(path: &Path) -> Cow<'_, Path> {
    if let Ok(relative) = path.strip_prefix(DATA_VOLUME_ROOT) {
        Cow::Owned(Path::new("/").join(relative))
    } else {
        Cow::Borrowed(path)
    }
}

fn extension_is(name: &str, extensions: &[&str]) -> bool {
    let lower = name.to_ascii_lowercase();
    let Some((_, extension)) = lower.rsplit_once('.') else {
        return false;
    };
    extensions.contains(&extension)
}

/// 将相对路径拼接为绝对路径；仅用于测试与调用方便利。
#[must_use]
pub fn join_home(home: &Path, relative: &str) -> PathBuf {
    home.join(relative)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn home() -> PathBuf {
        PathBuf::from("/Users/alice")
    }

    #[test]
    fn protects_system_and_core_library_roots() {
        for path in [
            "/",
            "/System/Library",
            "/usr/local",
            "/Applications/Safari.app",
            "/Users/alice",
            "/Users/alice/Library",
            "/Users/alice/Library/Keychains/login.keychain-db",
        ] {
            assert!(
                protected_match(Path::new(path), &home()).is_some(),
                "{path} 应受保护"
            );
        }
    }

    #[test]
    fn caches_is_protected_with_clean_guide() {
        let path = home().join("Library/Caches/com.example");
        let matched = protected_match(&path, &home()).expect("缓存应有引导");
        assert!(!matched.reason.is_empty());
        assert_eq!(matched.guide, Some(SpaceGuideTarget::Clean));
        assert!(!matched.reason.contains("系统"));
    }

    #[test]
    fn data_volume_paths_reuse_protection_rules() {
        let data = Path::new(DATA_VOLUME_ROOT);
        assert!(protected_match(data, &home()).is_none());
        assert!(protected_match(&data.join("Library"), &home()).is_some());
        assert!(protected_match(&data.join("Users/alice/Documents"), &home()).is_none());
        assert_eq!(
            protected_match(&data.join("Applications/Example.app"), &home())
                .and_then(|matched| matched.guide),
            Some(SpaceGuideTarget::Uninstall)
        );
        assert_eq!(
            guide_for_path(
                &data.join("Users/alice/Library/Caches/com.example"),
                &home()
            ),
            Some(SpaceGuideTarget::Clean)
        );
    }

    #[test]
    fn applications_guides_to_uninstall() {
        let matched =
            protected_match(Path::new("/Applications/Example.app"), &home()).expect("应用目录");
        assert_eq!(matched.guide, Some(SpaceGuideTarget::Uninstall));
    }

    #[test]
    fn semantic_tags_cover_the_four_families() {
        assert!(
            semantic_tags("node_modules", SpaceNodeKind::Dir)
                .contains(SpaceTagFlags::BUILD_ARTIFACT)
        );
        assert!(
            semantic_tags("archive.DMG", SpaceNodeKind::File)
                .contains(SpaceTagFlags::INSTALLER_ARCHIVE)
        );
        assert!(
            semantic_tags("clip.MOV", SpaceNodeKind::File).contains(SpaceTagFlags::MEDIA_PROJECT)
        );
        assert!(
            semantic_tags("weights.GGUF", SpaceNodeKind::File).contains(SpaceTagFlags::MODEL_IMAGE)
        );
    }

    #[test]
    fn bundle_suffixes_are_case_insensitive() {
        for name in [
            "X.app",
            "Photos.PHOTOSLIBRARY",
            "Demo.xcodeproj",
            "Deck.fcpbundle",
            "Song.logicx",
            "Band.band",
        ] {
            assert!(is_bundle_name(name), "{name} 应是 bundle");
        }
        assert!(!is_bundle_name("notes.txt"));
    }
}
