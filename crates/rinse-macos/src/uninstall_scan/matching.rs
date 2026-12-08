//! 残留命中的强/弱关联判定：强关联只认 Bundle ID / App Group，弱关联才用名称与厂商。

use rinse_core::{InstalledApp, MatchConfidence, UninstallCategory};

use crate::bundles::BundleSignals;

/// 名称匹配时忽略的泛化可执行名，避免把 `Helper`、`Updater` 这类目录算到某个应用头上。
const GENERIC_NAMES: &[&str] = &[
    "helper",
    "updater",
    "launcher",
    "crashpad",
    "shipit",
    "electron",
    "framework",
];

/// 一次卸载匹配用到的全部指纹。
#[derive(Debug, Clone)]
pub(crate) struct MatchSignals {
    /// 主 Bundle ID 在前，子 Bundle ID 在后。
    pub(crate) bundle_ids: Vec<String>,
    /// Entitlements 声明的 App Group。
    pub(crate) app_groups: Vec<String>,
    /// 规范化后的展示名/可执行名/包名。
    pub(crate) names: Vec<String>,
    /// 反向域名第二段（`com.google.Chrome` → `google`）。
    pub(crate) vendor: Option<String>,
    /// 同厂商是否还有别的已安装应用（有则不产出厂商顶层目录）。
    pub(crate) vendor_has_other: bool,
}

impl MatchSignals {
    /// 从应用包信号与已安装列表构建指纹。
    #[must_use]
    pub(crate) fn new(
        signals: &BundleSignals,
        app: &InstalledApp,
        installed_bundle_ids: &[String],
    ) -> Self {
        let mut bundle_ids = vec![app.bundle_id.clone()];
        bundle_ids.extend(signals.child_bundle_ids.iter().cloned());
        bundle_ids.sort();
        bundle_ids.dedup();

        let mut names = Vec::new();
        for name in [
            app.name.as_str(),
            signals.executable.as_str(),
            app.path
                .file_stem()
                .and_then(|stem| stem.to_str())
                .unwrap_or_default(),
        ] {
            let normalized = normalize_name(name);
            if normalized.len() > 3
                && !GENERIC_NAMES.contains(&normalized.as_str())
                && !names.contains(&normalized)
            {
                names.push(normalized);
            }
        }

        let vendor = vendor_token(&app.bundle_id);
        let vendor_has_other = vendor.as_ref().is_some_and(|token| {
            installed_bundle_ids.iter().any(|other| {
                *other != app.bundle_id && vendor_token(other).as_deref() == Some(token.as_str())
            })
        });

        Self {
            bundle_ids,
            app_groups: signals.app_groups.clone(),
            names,
            vendor,
            vendor_has_other,
        }
    }

    /// 判断一个目录项是否属于该应用；返回置信度与命中依据。
    pub(crate) fn match_entry(
        &self,
        category: UninstallCategory,
        entry_name: &str,
    ) -> Option<(MatchConfidence, String)> {
        let stem = strip_known_suffixes(entry_name);

        if let Some(id) = self
            .bundle_ids
            .iter()
            .find(|id| bundle_id_matches(&stem, id, category))
        {
            return Some((
                MatchConfidence::Exact,
                format!("Bundle ID 精确匹配（{id}）"),
            ));
        }

        if let Some(group) = self
            .app_groups
            .iter()
            .find(|group| app_group_matches(&stem, group))
        {
            return Some((
                MatchConfidence::Exact,
                format!("Entitlements 声明的 App Group（{group}）"),
            ));
        }

        if category == UninstallCategory::GroupContainers
            && let Some(id) = self
                .bundle_ids
                .iter()
                .find(|id| stem.ends_with(&format!(".{id}")))
        {
            return Some((
                MatchConfidence::Exact,
                format!("Group Containers 归属（{id}）"),
            ));
        }

        if self.vendor_matches(&stem, category) {
            let vendor = self.vendor.as_deref().unwrap_or_default();
            return Some((
                MatchConfidence::Heuristic,
                format!("厂商共享目录（{vendor}），建议确认"),
            ));
        }

        let normalized = normalize_name(&stem);
        if self.names.contains(&normalized) {
            return Some((
                MatchConfidence::Heuristic,
                "按应用名匹配，建议确认".to_owned(),
            ));
        }

        None
    }

    /// 厂商顶层目录只在没有同厂商其他活跃应用时才作为弱关联产出。
    fn vendor_matches(&self, stem: &str, category: UninstallCategory) -> bool {
        if self.vendor_has_other {
            return false;
        }
        let Some(vendor) = self.vendor.as_deref() else {
            return false;
        };
        let vendor_categories = matches!(
            category,
            UninstallCategory::ApplicationSupport
                | UninstallCategory::Caches
                | UninstallCategory::Preferences
                | UninstallCategory::Logs
                | UninstallCategory::SystemApplicationSupport
                | UninstallCategory::SystemCaches
                | UninstallCategory::SystemPreferences
                | UninstallCategory::SystemLogs
        );
        vendor_categories && normalize_name(stem) == normalize_name(vendor)
    }
}

/// 主/子 Bundle ID 匹配：相等，或以 `id.` 开头；Group Containers 额外允许 `<TeamID>.<id>`。
fn bundle_id_matches(stem: &str, id: &str, category: UninstallCategory) -> bool {
    if stem == id || stem.starts_with(&format!("{id}.")) {
        return true;
    }
    if category == UninstallCategory::GroupContainers {
        return stem == format!("group.{id}") || stem.ends_with(&format!(".{id}"));
    }
    false
}

/// App Group 匹配：组名本身，或 TeamID 前缀后的组名。
fn app_group_matches(stem: &str, group: &str) -> bool {
    stem == group || stem.ends_with(&format!(".{group}")) || stem == format!("group.{group}")
}

/// 去掉常见文件名后缀，得到用于匹配的主干。
pub(crate) fn strip_known_suffixes(name: &str) -> String {
    let mut stem = name;
    for suffix in [
        ".plist",
        ".savedState",
        ".binarycookies",
        ".service",
        ".qlgenerator",
        ".prefpane",
        ".systemextension",
        ".db-wal",
        ".db-shm",
        ".db",
        ".log",
    ] {
        if let Some(stripped) = stem.strip_suffix(suffix) {
            stem = stripped;
        }
    }
    stem.to_owned()
}

/// 小写并去掉空格/连字符，保留点号（反向域名仍有意义）。
pub(crate) fn normalize_name(name: &str) -> String {
    name.trim()
        .trim_end_matches(".app")
        .chars()
        .filter(|ch| ch.is_alphanumeric() || *ch == '.')
        .flat_map(char::to_lowercase)
        .collect()
}

/// 反向域名第二段；不足两段时返回 `None`。
pub(crate) fn vendor_token(bundle_id: &str) -> Option<String> {
    let mut parts = bundle_id.split('.');
    let _tld = parts.next()?;
    let vendor = parts.next()?;
    (!vendor.is_empty()).then(|| vendor.to_ascii_lowercase())
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;
    use rinse_core::AppSource;

    fn signals(app_groups: Vec<String>) -> BundleSignals {
        BundleSignals {
            info: crate::bundles::BundleInfo {
                id: "com.example.demo".to_owned(),
                name: "Demo".to_owned(),
                version: "1.0".to_owned(),
                path: PathBuf::from("/Applications/Demo.app"),
            },
            executable: "Demo".to_owned(),
            child_bundle_ids: Vec::new(),
            app_groups,
            source: AppSource::Direct,
            has_official_uninstaller: false,
            has_system_extension: false,
        }
    }

    fn app() -> InstalledApp {
        InstalledApp {
            name: "Demo".to_owned(),
            bundle_id: "com.example.demo".to_owned(),
            version: "1.0".to_owned(),
            path: PathBuf::from("/Applications/Demo.app"),
            bundle_bytes: 0,
            source: AppSource::Direct,
            last_used_unix: None,
            has_official_uninstaller: false,
            has_system_extension: false,
        }
    }

    #[test]
    fn declared_app_groups_are_exact_matches() {
        let matching = MatchSignals::new(
            &signals(vec!["TEAMID.com.example.shared".to_owned()]),
            &app(),
            &[],
        );
        let (confidence, reason) = matching
            .match_entry(
                UninstallCategory::GroupContainers,
                "TEAMID.com.example.shared",
            )
            .expect("App Group 应精确命中");
        assert_eq!(confidence, MatchConfidence::Exact);
        assert!(reason.contains("App Group"));
    }

    #[test]
    fn short_and_generic_names_do_not_trigger_heuristics() {
        let mut short = signals(Vec::new());
        short.info.name = "QQ".to_owned();
        short.executable = "QQ".to_owned();
        let matching = MatchSignals::new(&short, &app(), &[]);
        assert!(
            matching
                .match_entry(UninstallCategory::Caches, "QQ")
                .is_none(),
            "≤3 字符名称不得启用模糊匹配"
        );
    }
}
