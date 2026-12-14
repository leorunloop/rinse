//! 空间透视的纯领域内核：模型、Arena 树、切片与保护规则。

pub mod duplicates;
pub mod model;
pub mod protect;
pub mod slice;
pub mod snapshots;
pub mod tree;

pub use duplicates::{
    SpaceDuplicateCandidate, SpaceDuplicateGroup, SpaceDuplicateHashGroup, SpaceDuplicatePage,
    SpaceDuplicateProgress, SpaceDuplicateSnapshot, SpaceDuplicateStage, SpaceDuplicateStatus,
    build_duplicate_page, enforce_keep_one_guard,
};
pub use model::{
    SpaceApplyCandidate, SpaceApplyReport, SpaceApplyRequest, SpaceBreadcrumbItem,
    SpaceChildrenPage, SpaceEntryDto, SpaceGuideTarget, SpaceNode, SpaceNodeKind, SpacePruneResult,
    SpaceScanProgress, SpaceScanScope, SpaceScanSnapshot, SpaceScanStartResponse, SpaceScanStatus,
    SpaceSessionFreeResponse, SpaceSliceKind, SpaceSlicePage, SpaceSliceQuery, SpaceSortBy,
    SpaceTagFlags, SpaceVolumeSummary,
};
pub use protect::{ProtectedMatch, guide_for_path, protected_match};
pub use slice::{
    DEFAULT_LARGE_FILE_BYTES, DEFAULT_STALE_DAYS, DEFAULT_STALE_MIN_BYTES, query_slice,
};
pub use snapshots::{
    SpaceApfsSnapshot, SpaceInsightReport, SpaceLocalTimestamp, SpaceSnapshotKind,
    SpaceSnapshotReport, parse_local_timestamp, parse_timestamp, time_machine_timestamp,
};
pub use tree::SpaceTree;
