//! 把用户配置的排除路径映射到空间页 DTO 的保护态。

use std::path::PathBuf;

use rinse_core::space::SpaceEntryDto;

/// 将命中的条目改为受保护，并写入精确原因。
///
/// 空间树本身不携带用户配置；配置只在查询边界叠加，避免影响扫描索引。
pub(super) fn mark_excluded_entries(entries: &mut [SpaceEntryDto], excluded_paths: &[PathBuf]) {
    for entry in entries {
        if !rinse_core::is_path_excluded(std::path::Path::new(&entry.path), excluded_paths) {
            continue;
        }
        entry.protected = true;
        entry.protected_reason = Some("已在排除列表中".to_owned());
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use rinse_core::space::{SpaceEntryDto, SpaceNodeKind};

    use super::mark_excluded_entries;

    fn entry(path: &str) -> SpaceEntryDto {
        SpaceEntryDto {
            id: 1,
            parent_id: 0,
            name: path.to_owned(),
            path: path.to_owned(),
            kind: SpaceNodeKind::Dir,
            tags: rinse_core::space::SpaceTagFlags::empty(),
            alloc_bytes: 0,
            logical_bytes: 0,
            item_count: 0,
            modified_unix: 0,
            share_ratio: 0.0,
            protected: false,
            protected_reason: None,
            guide: None,
        }
    }

    #[test]
    fn marks_excluded_descendants_with_precise_reason() {
        let mut entries = vec![
            entry("/Users/me/Downloads/Archive"),
            entry("/Users/me/Downloads"),
            entry("/Users/me/Documents"),
        ];
        mark_excluded_entries(&mut entries, &[PathBuf::from("/Users/me/Downloads")]);
        assert!(entries[0].protected);
        assert!(entries[1].protected);
        assert!(!entries[2].protected);
        assert_eq!(
            entries[0].protected_reason.as_deref(),
            Some("已在排除列表中")
        );
    }
}
