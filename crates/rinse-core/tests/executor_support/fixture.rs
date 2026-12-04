//! 执行器测试共用的夹具：内存废纸篓、内存 journal、临时 home 与构造请求的帮手。
//!
//! 用 `#[path]` 引入到两个测试文件里，避免同一份假实现抄两遍。

#![expect(
    clippy::expect_used,
    reason = "测试里前置条件不成立就没有继续的意义：直接 panic 并说明卡在哪一步"
)]
#![expect(
    dead_code,
    reason = "共用夹具模块按测试二进制各编译一次，单个文件不会用到全部帮手"
)]

use std::cell::RefCell;
use std::collections::HashMap;
use std::path::{Path, PathBuf};

use rinse_core::executor::FixedClock;
use rinse_core::{
    ApplyItem, ApplyRequest, CleanAction, JournalRecord, JournalStore, Risk, TrashMover,
};

/// 内存探针：默认「没有进程占用」，可注入特定路径的占用者。
pub(crate) struct FakeProbe {
    in_use: Vec<(PathBuf, Vec<String>)>,
    /// 为 `true` 时所有查询都以错误返回，模拟「查不清」。
    fail: bool,
}

impl FakeProbe {
    /// 默认：什么都没被占用。
    pub(crate) fn idle() -> Self {
        Self {
            in_use: Vec::new(),
            fail: false,
        }
    }

    /// 指定路径被 `names` 占用。
    pub(crate) fn with_users(path: &Path, names: &[&str]) -> Self {
        Self {
            in_use: vec![(
                path.to_path_buf(),
                names.iter().map(|n| (*n).to_owned()).collect(),
            )],
            fail: false,
        }
    }

    /// 查询一律失败，用来验证「查不清就跳过」。
    pub(crate) fn failing() -> Self {
        Self {
            in_use: Vec::new(),
            fail: true,
        }
    }
}

/// 可计数的快照探针：记录 `snapshot()` 被调用几次，用来钉住「整批只拍一次」。
pub(crate) struct CountingProbe {
    inner: FakeProbe,
    snapshot_calls: std::sync::Arc<std::sync::atomic::AtomicUsize>,
    per_item_calls: std::sync::Arc<std::sync::atomic::AtomicUsize>,
}

impl CountingProbe {
    pub(crate) fn idle() -> Self {
        Self {
            inner: FakeProbe::idle(),
            snapshot_calls: Default::default(),
            per_item_calls: Default::default(),
        }
    }

    pub(crate) fn snapshot_count(&self) -> usize {
        self.snapshot_calls
            .load(std::sync::atomic::Ordering::Relaxed)
    }

    pub(crate) fn per_item_count(&self) -> usize {
        self.per_item_calls
            .load(std::sync::atomic::Ordering::Relaxed)
    }
}

/// 快照本身也计数，代表「真正扫了一次全机进程」。
struct CountingSnapshot {
    per_item_calls: std::sync::Arc<std::sync::atomic::AtomicUsize>,
}

impl rinse_core::PathUsageProbe for CountingSnapshot {
    fn processes_using(&self, _path: &Path) -> Result<Vec<String>, String> {
        self.per_item_calls
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        Ok(Vec::new())
    }
}

impl rinse_core::PathUsageProbe for CountingProbe {
    fn processes_using(&self, _path: &Path) -> Result<Vec<String>, String> {
        // 不应被调用：有快照时执行器走快照。
        panic!("有快照能力时不该逐条查询底层探针");
    }

    fn snapshot(&self) -> Result<Option<Box<dyn rinse_core::PathUsageProbe + '_>>, String> {
        self.snapshot_calls
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        Ok(Some(Box::new(CountingSnapshot {
            per_item_calls: self.per_item_calls.clone(),
        })))
    }
}

impl rinse_core::PathUsageProbe for FakeProbe {
    fn processes_using(&self, path: &Path) -> Result<Vec<String>, String> {
        if self.fail {
            return Err("模拟的查询失败".to_owned());
        }
        Ok(self
            .in_use
            .iter()
            .find(|(p, _)| p == path)
            .map(|(_, names)| names.clone())
            .unwrap_or_default())
    }
}

/// 内存废纸篓：「移入」= 把路径记进一个 `Trash` 子目录名映射，不真删文件。
///
/// 但**真实文件要真的不见**，否则「原路径已存在」这类校验测不出来，
/// 所以这里用 `std::fs::rename` 把它挪进夹具自己的 `.Trash` 里——测试代码允许写盘。
pub(crate) struct MemoryTrash {
    home: PathBuf,
    /// 失败注入：命中这些路径时 move 返回错误。
    fail_on: RefCell<Vec<PathBuf>>,
    /// 记录被移出的次数，用来断言「journal 失败时零文件被移动」。
    moved: RefCell<Vec<PathBuf>>,
    /// 记录被放回的次数，用来断言「被拦下的条目没有走到真正的移动」。
    restored: RefCell<Vec<PathBuf>>,
}

impl MemoryTrash {
    pub(crate) fn new(home: &Path) -> Self {
        Self {
            home: home.to_path_buf(),
            fail_on: RefCell::new(Vec::new()),
            moved: RefCell::new(Vec::new()),
            restored: RefCell::new(Vec::new()),
        }
    }

    pub(crate) fn failing(home: &Path, paths: &[PathBuf]) -> Self {
        let trash = Self::new(home);
        *trash.fail_on.borrow_mut() = paths.to_vec();
        trash
    }

    pub(crate) fn moved_count(&self) -> usize {
        self.moved.borrow().len()
    }

    /// 记录 `restore_from_trash` 被调用过几次。
    pub(crate) fn restore_count(&self) -> usize {
        self.restored.borrow().len()
    }
}

impl TrashMover for MemoryTrash {
    fn move_to_trash(&self, path: &Path) -> Result<PathBuf, String> {
        if self.fail_on.borrow().contains(&path.to_path_buf()) {
            return Err("模拟的系统拒绝".to_owned());
        }
        let trash_dir = self.home.join(".Trash");
        std::fs::create_dir_all(&trash_dir).map_err(|e| e.to_string())?;
        let name = path.file_name().ok_or("没有文件名")?.to_owned();
        let dest = trash_dir.join(name);
        std::fs::rename(path, &dest).map_err(|e| e.to_string())?;
        self.moved.borrow_mut().push(path.to_path_buf());
        Ok(dest)
    }

    fn restore_from_trash(&self, trashed_path: &Path, original_path: &Path) -> Result<(), String> {
        self.restored.borrow_mut().push(original_path.to_path_buf());
        if let Some(parent) = original_path.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        if original_path.exists() {
            return Err("原路径已存在".to_owned());
        }
        std::fs::rename(trashed_path, original_path).map_err(|e| e.to_string())
    }
}

/// 内存 journal：可注入首次/第 N 次写入失败。
#[derive(Default)]
pub(crate) struct MemoryJournals {
    batches: RefCell<HashMap<String, JournalRecord>>,
    writes: RefCell<usize>,
    /// 第几次写入失败（1 起算）；`0` 表示从不失败。
    fail_on_write: usize,
}

impl MemoryJournals {
    pub(crate) fn new() -> Self {
        Self::default()
    }

    pub(crate) fn failing_at(write_number: usize) -> Self {
        Self {
            fail_on_write: write_number,
            ..Self::new()
        }
    }

    pub(crate) fn write_count(&self) -> usize {
        *self.writes.borrow()
    }

    pub(crate) fn batch(&self, batch_id: &str) -> Option<JournalRecord> {
        self.batches.borrow().get(batch_id).cloned()
    }
}

impl JournalStore for MemoryJournals {
    fn write_batch(&self, home: &Path, record: &JournalRecord) -> Result<PathBuf, String> {
        let attempt = {
            let mut writes = self.writes.borrow_mut();
            *writes += 1;
            *writes
        };
        if self.fail_on_write != 0 && attempt == self.fail_on_write {
            return Err("模拟的落盘失败".to_owned());
        }
        self.batches
            .borrow_mut()
            .insert(record.batch_id.clone(), record.clone());
        Ok(home.join("journal.json"))
    }

    fn read_batch(&self, _home: &Path, batch_id: &str) -> Result<JournalRecord, String> {
        self.batches
            .borrow()
            .get(batch_id)
            .cloned()
            .ok_or_else(|| format!("没有批次 {batch_id}"))
    }
}

pub(crate) fn temp_home() -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "rinse-executor-{}-{:?}",
        std::process::id(),
        std::thread::current().id()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("创建临时 home");
    dir
}

pub(crate) fn make_file(dir: &Path, name: &str) -> PathBuf {
    let path = dir.join(name);
    std::fs::create_dir_all(path.parent().expect("父目录")).expect("建目录");
    std::fs::write(&path, b"payload").expect("写文件");
    path
}

pub(crate) fn item(path: &Path, risk: Risk) -> ApplyItem {
    ApplyItem {
        finding_id: format!("id-{}", path.display()),
        path: path.to_path_buf(),
        bytes: 7,
        risk,
        action: CleanAction::MoveToTrash,
    }
}

pub(crate) fn request(home: &Path, items: Vec<ApplyItem>, allow_caution: bool) -> ApplyRequest {
    ApplyRequest {
        home: home.to_path_buf(),
        scope_label: "全部".to_owned(),
        allow_caution,
        items,
    }
}

pub(crate) fn clock() -> FixedClock {
    FixedClock(1_796_290_805)
}
