//! 孤立残留公共组件与开发者工具链白名单。

use super::matching::{normalize_name, strip_known_suffixes};

/// 公共运行时与系统组件白名单（大小写不敏感）。
const NATIVE_COMPONENTS: &[&str] = &[
    "addressbook",
    "accounts",
    "assistant",
    "biome",
    "callhistorydb",
    "callhistorytransactions",
    "clouddocs",
    "coredata",
    "dock",
    "fileprovider",
    "geoservices",
    "icloud",
    "knowledge",
    "knowledgeagent",
    "mail",
    "messages",
    "metadata",
    "mobiledocuments",
    "passes",
    "safari",
    "syncservices",
    ".globalpreferences",
    "loginwindow",
    "pbs",
    "systempreferences",
    "icdd",
    "imagent",
    "mobilesync",
    "crashreporter",
    "diagnosticreports",
    "cloudkit",
];

/// 由深度清理管理的开发者工具链缓存目录。
const TOOLCHAIN_COMPONENTS: &[&str] = &[
    "gobuild",
    "pnpm",
    "msplaywright",
    "puppeteer",
    "cypress",
    "pip",
    "npm",
    "yarn",
    "cargo",
    "rustup",
    "uv",
    "huggingface",
    "nodegyp",
    "typescript",
    "cocoapods",
    "gradle",
    "maven",
    "homebrew",
];

/// 系统、公共运行时与开发者工具链白名单。
pub(super) fn is_public_component(name: &str) -> bool {
    let normalized = normalize_name(&strip_known_suffixes(name));

    if NATIVE_COMPONENTS.contains(&normalized.as_str())
        || TOOLCHAIN_COMPONENTS.contains(&normalized.as_str())
        || normalized == "apple"
    {
        return true;
    }
    if normalized == "com.apple"
        || normalized.starts_with("com.apple.")
        || normalized.starts_with("group.com.apple.")
    {
        return true;
    }
    if normalized == "rinse" || normalized.starts_with("com.rinse.") {
        return true;
    }
    if matches!(
        normalized.as_str(),
        "cef" | "qt" | "electron" | "homebrew" | "rosetta"
    ) {
        return true;
    }
    normalized == "org.qtproject" || normalized.starts_with("org.qtproject.")
}
