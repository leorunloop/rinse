//! 查询某个路径当前是否被进程占用（`libproc`，只读）。
//!
//! 为什么需要它：文件「可重建」与「此刻能安全移走」是两件事。
//! 浏览器正在写自己的缓存目录时把它移进废纸篓，轻则失败，重则让应用出错。
//!
//! 做法分两种，边界都是同一个 `touches` 判据：
//! - 逐条查询：枚举所有进程 → 取其打开的文件描述符 → 把 `proc_fdinfo` 里能拿到的路径与目标路径比对；
//! - 批次查询：[`LibprocUsageSnapshot`] 只枚举一次全机进程与 fd，之后每条都是纯内存比对。
//!   执行器按整批共享一份快照，因此清理 N 项不再等于全机扫描 N 遍。
//!
//! 已知局限（刻意接受）：
//! - 只比对**已经打开**的描述符。进程若在执行瞬间打开目标，仍可能漏掉——
//!   这正是执行器把它放在最后一道、且「查不清就跳过」的原因。
//! - 无权限读取的进程被直接略过，不做猜测。
//! - 不展开目标目录内部的子文件：那需要遍历整棵子树再逐个比对，
//!   代价远超收益（目录被打开本身已能覆盖绝大多数情形）。

use std::collections::BTreeMap;
use std::ffi::CStr;
use std::path::{Path, PathBuf};

use rinse_core::PathUsageProbe;

/// `PROC_PIDLISTFDS`：列出进程持有的文件描述符。
const PROC_PIDLISTFDS: libc::c_int = 1;
/// `PROC_PIDFDVNODEPATHINFO`：取某个 fd 对应的 vnode 路径。
const PROC_PIDFDVNODEPATHINFO: libc::c_int = 2;
/// `PROX_FDTYPE_VNODE`：普通文件 / 目录类型的 fd。
const PROX_FDTYPE_VNODE: u32 = 1;
/// `MAXPATHLEN`。
const MAXPATHLEN: usize = 1024;

/// `proc_fdinfo`：一个文件描述符的类型与编号。
#[repr(C)]
#[derive(Clone, Copy)]
struct ProcFdInfo {
    proc_fd: i32,
    proc_fdtype: u32,
}

/// `struct vnode_fdinfowithpath`（总长 1200 字节）。
///
/// 布局按 SDK 的 `sys/proc_info.h` 精确对齐（`offsetof` 实测）：
/// `pfi`（`proc_fileinfo`，24 字节）→ `vip_vi`（`vnode_info`，152 字节）→
/// `vip_path`（偏移 176，1024 字节）。
///
/// 前两段我们只按字节占位、不解读字段：`proc_pidinfo` 要求调用方给足整块缓冲，
/// 而路径固定在最后，所以只需要保证偏移正确。
#[repr(C)]
struct VnodeInfoPath {
    /// `struct proc_fileinfo`（偏移 0，24 字节）。
    pfi: [u8; 24],
    /// `struct vnode_info`（偏移 24，152 字节）。
    vnode_info: [u8; 152],
    /// `vip_path`：内核写入的 NUL 结尾绝对路径（偏移 176 起，即 `24 + 152`，1024 字节）。
    vip_path: [u8; MAXPATHLEN],
}

unsafe extern "C" {
    fn proc_listpids(
        type_: u32,
        typeinfo: u32,
        buffer: *mut libc::c_void,
        buffersize: libc::c_int,
    ) -> libc::c_int;
    fn proc_pidinfo(
        pid: libc::c_int,
        flavor: libc::c_int,
        arg: u64,
        buffer: *mut libc::c_void,
        buffersize: libc::c_int,
    ) -> libc::c_int;
    fn proc_name(pid: libc::c_int, buffer: *mut libc::c_void, buffersize: u32) -> libc::c_int;
    /// 按 fd 查询信息。注意不是 `proc_pidinfo`：
    /// 后者传 fd 号当 arg 在 macOS 26+ 上只返回 232 字节的旧结构，路径字段是垃圾。
    fn proc_pidfdinfo(
        pid: libc::c_int,
        fd: libc::c_int,
        flavor: libc::c_int,
        buffer: *mut libc::c_void,
        buffersize: libc::c_int,
    ) -> libc::c_int;
}

/// `PROC_ALL_PIDS`。
const PROC_ALL_PIDS: u32 = 1;

/// 真实实现：经由 `libproc` 枚举进程与文件描述符。
#[derive(Debug, Clone, Copy, Default)]
pub struct LibprocUsageProbe;

/// 批次快照：一次扫描的结果，之后所有查询都是纯内存比对。
///
/// 表按归一化路径的字典序排序，值是持有该路径的进程名（已去重排序）。
/// 查询只匹配**目标自身或目标之下的打开路径**，绝不向上查祖先：
/// 几乎每个进程都开着 `/`、`/var`，把它们算进来会让所有条目都被判成占用。
pub struct LibprocUsageSnapshot {
    /// `(归一化路径, 进程名)`，按路径升序；查询靠二分定位再顺序扫描前缀区间。
    holders: Vec<(PathBuf, Vec<String>)>,
}

impl LibprocUsageSnapshot {
    /// 枚举全机进程与它们的 vnode 路径，构一份快照。
    fn capture() -> Result<Self, String> {
        let pids = all_pids()?;
        // `BTreeMap` 边合并同路径的进程名、边保持排序，省掉额外一次排序。
        let mut merged: BTreeMap<PathBuf, Vec<String>> = BTreeMap::new();

        for pid in pids {
            if pid <= 0 {
                continue;
            }
            let Some(opened) = opened_paths(pid) else {
                continue;
            };
            if opened.is_empty() {
                continue;
            }
            let name = process_name(pid);
            for path in opened {
                merged
                    .entry(canonical_prefix(&path))
                    .or_default()
                    .push(name.clone());
            }
        }

        let mut holders: Vec<(PathBuf, Vec<String>)> = Vec::with_capacity(merged.len());
        for (path, mut names) in merged {
            names.sort();
            names.dedup();
            holders.push((path, names));
        }
        Ok(Self { holders })
    }
}

impl PathUsageProbe for LibprocUsageSnapshot {
    /// 纯内存查询：命中的判据与逐条实现完全一致——**只认目标自身或目标之下**。
    ///
    /// 绝不做「向上找祖先」：几乎每个进程都开着 `/`、`/var`、`/private` 这类祖先目录，
    /// 把它们算进来会让每一条都被判成「被占用」，护栏直接变成「什么都清不掉」。
    /// 快照版第一次实现时正是踩了这个坑，被 FFI 端到端测试当场抓住。
    fn processes_using(&self, path: &Path) -> Result<Vec<String>, String> {
        let target = canonical_prefix(&rinse_core::scope::normalize_lexical(path));
        // 有序表里「以 target 为前缀」的键构成一段连续区间：二分定位起点，
        // 之后顺序扫描即可。复杂度从 O(F) 降到 O(log F + k)。
        let start = self
            .holders
            .partition_point(|(held, _)| held.as_path() < target.as_path());
        // 前缀区间的上界是 `target + "/"`：同前缀兄弟（如 `/a/b-c`、`/a/b.c`）
        // 按字节序排在 `/a/b/` 之前，不能一遇到不命中就停，要跳过它们再继续。
        let mut boundary = target.as_os_str().to_os_string();
        boundary.push("/");

        let mut found: Vec<String> = Vec::new();
        for (held, names) in &self.holders[start..] {
            if !touches_normalized(&target, held) {
                if held.as_os_str() >= boundary.as_os_str() {
                    // 已越过前缀区间上界，后面的键不会再有命中。
                    break;
                }
                continue;
            }
            for name in names {
                if !found.contains(name) {
                    found.push(name.clone());
                }
            }
        }

        found.sort();
        Ok(found)
    }
}

impl PathUsageProbe for LibprocUsageProbe {
    fn processes_using(&self, path: &Path) -> Result<Vec<String>, String> {
        let target = canonical_prefix(&rinse_core::scope::normalize_lexical(path));
        let pids = all_pids()?;

        let mut users: Vec<String> = Vec::new();
        for pid in pids {
            if pid <= 0 {
                continue;
            }
            let Some(opened) = opened_paths(pid) else {
                // 读不到的进程（多半是别的用户的或系统守护进程）直接略过：
                // 它们也不大可能占用 `$HOME` 下的用户缓存。
                continue;
            };
            if opened.iter().any(|open| touches(&target, open)) {
                let name = process_name(pid);
                if !users.contains(&name) {
                    users.push(name);
                }
            }
        }
        users.sort();
        Ok(users)
    }

    /// 拍一份快照：整批清理只扫一次全机进程。
    fn snapshot(&self) -> Result<Option<Box<dyn PathUsageProbe + '_>>, String> {
        Ok(Some(Box::new(LibprocUsageSnapshot::capture()?)))
    }
}

/// 打开路径是否落在目标之内（目标自身，或目标之下的项）。
///
/// 双向都看：应用可能打开目标目录本身，也可能打开它里面的某个文件。
fn touches(target: &Path, opened: &Path) -> bool {
    let opened = canonical_prefix(opened);
    touches_normalized(target, &opened)
}

/// 双方都已归一化时的命中判据：快照查询走这条，避免逐条重复归一化。
///
/// 只认「打开的是目标本身或目标之下的东西」。
///
/// 反方向（进程持有目标的某个**父目录**句柄）**不算**命中：几乎每个进程都开着
/// `/`、`/var`、`/private` 这类祖先目录，把它算进来会让每一条都被判成「被占用」，
/// 护栏直接失效。真正的父子竞争交给批次内去重处理。
fn touches_normalized(target: &Path, opened: &Path) -> bool {
    opened == target || opened.starts_with(target)
}

/// 把 macOS 的 `/private` 别名补回去。
///
/// 内核报告 fd 路径时给出的是真实路径（`/private/var/folders/...`），
/// 而用户与扫描结果用的是符号链接形式（`/var/folders/...`）。两者指向同一处，
/// 但字符串前缀比较会失败——这是本护栏第一次上线时漏报的直接原因。
///
/// 只处理这两个系统级别名，不动用户数据：`realpath` 会对每个 fd 发起一次系统调用，
/// 在几百个 fd × 几百个进程的量级上代价明显。
fn canonical_prefix(path: &Path) -> PathBuf {
    const ALIASES: [(&str, &str); 3] = [
        ("/var/", "/private/var/"),
        ("/tmp/", "/private/tmp/"),
        ("/etc/", "/private/etc/"),
    ];
    let text = path.to_string_lossy();
    for (from, to) in ALIASES {
        if let Some(rest) = text.strip_prefix(from) {
            return PathBuf::from(format!("{to}{rest}"));
        }
    }
    path.to_path_buf()
}

/// 枚举系统中的全部 pid。
fn all_pids() -> Result<Vec<i32>, String> {
    // 先问一次需要多大缓冲；kernel 返回的是字节数。
    // SAFETY: 传空缓冲与 0 长度是 `proc_listpids` 支持的探测用法，只返回所需字节数。
    let needed = unsafe { proc_listpids(PROC_ALL_PIDS, 0, std::ptr::null_mut(), 0) };
    if needed <= 0 {
        return Err("无法枚举进程列表".to_owned());
    }

    let count = usize::try_from(needed).map_err(|_| "进程数溢出".to_owned())?;
    let mut buffer: Vec<u8> = vec![0; count + count / 4];
    // SAFETY: `buffer` 可写且长度按上一次调用报出的需求（再加余量）分配；
    // 返回值为写入的字节数，负数表示失败。
    let written = unsafe {
        proc_listpids(
            PROC_ALL_PIDS,
            0,
            buffer.as_mut_ptr().cast(),
            libc::c_int::try_from(buffer.len()).map_err(|_| "缓冲过大".to_owned())?,
        )
    };
    if written <= 0 {
        return Err("无法枚举进程列表".to_owned());
    }

    let bytes = usize::try_from(written).map_err(|_| "进程数溢出".to_owned())?;
    let pid_size = std::mem::size_of::<i32>();
    let mut pids = Vec::with_capacity(bytes / pid_size);
    for chunk in buffer[..bytes].chunks_exact(pid_size) {
        let mut raw = [0_u8; 4];
        raw.copy_from_slice(chunk);
        pids.push(i32::from_ne_bytes(raw));
    }
    Ok(pids)
}

/// 取某个进程打开的文件与目录路径；无权限或进程已退出时返回 `None`。
fn opened_paths(pid: i32) -> Option<Vec<PathBuf>> {
    let fd_size = libc::c_int::try_from(std::mem::size_of::<ProcFdInfo>()).ok()?;

    // SAFETY: 探测所需缓冲大小，空指针 + 0 长度是受支持的用法。
    let needed = unsafe { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, std::ptr::null_mut(), 0) };
    if needed <= 0 {
        return None;
    }
    let mut buffer = vec![0_u8; usize::try_from(needed).ok()? + usize::try_from(fd_size).ok()? * 4];
    // SAFETY: 缓冲按上报大小分配且可写。
    let written = unsafe {
        proc_pidinfo(
            pid,
            PROC_PIDLISTFDS,
            0,
            buffer.as_mut_ptr().cast(),
            libc::c_int::try_from(buffer.len()).ok()?,
        )
    };
    if written <= 0 {
        return None;
    }

    let count = usize::try_from(written).ok()? / usize::try_from(fd_size).ok()?;
    let mut paths = Vec::with_capacity(count);
    for index in 0..count {
        let offset = index * usize::try_from(fd_size).ok()?;
        let mut raw = [0_u8; 8];
        raw.copy_from_slice(buffer.get(offset..offset + 8)?);
        let fd = i32::from_ne_bytes([raw[0], raw[1], raw[2], raw[3]]);
        let fd_type = u32::from_ne_bytes([raw[4], raw[5], raw[6], raw[7]]);
        if fd_type != PROX_FDTYPE_VNODE {
            continue;
        }
        if let Some(path) = fd_path(pid, fd) {
            paths.push(path);
        }
    }
    Some(paths)
}

/// 取单个 fd 对应的 vnode 路径。
fn fd_path(pid: i32, fd: i32) -> Option<PathBuf> {
    let mut info = VnodeInfoPath {
        pfi: [0; 24],
        vnode_info: [0; 152],
        vip_path: [0; MAXPATHLEN],
    };
    // SAFETY: `info` 是按 libproc 期望布局分配的可写结构体；大小由我们自己给出。
    // `proc_pidfdinfo` 的 fd 是独立参数，不是 `arg`。
    let written = unsafe {
        proc_pidfdinfo(
            pid,
            fd,
            PROC_PIDFDVNODEPATHINFO,
            (&raw mut info).cast(),
            libc::c_int::try_from(std::mem::size_of::<VnodeInfoPath>()).ok()?,
        )
    };
    if written <= 0 {
        return None;
    }
    // SAFETY: `vip_path` 是内核写入的 NUL 结尾字符串，上面已确认调用成功。
    let c_path = unsafe { CStr::from_ptr(info.vip_path.as_ptr().cast()) };
    let path = c_path.to_str().ok()?;
    if path.is_empty() {
        None
    } else {
        Some(PathBuf::from(path))
    }
}

/// 取进程名（拿不到时用 pid 兜底，至少让用户知道是哪个进程）。
fn process_name(pid: i32) -> String {
    let mut buffer = [0_u8; 256];
    // SAFETY: 缓冲可写，长度由我们给出；返回写入字节数，<=0 表示失败。
    let written = unsafe { proc_name(pid, buffer.as_mut_ptr().cast(), 256) };
    if written > 0 {
        // SAFETY: `proc_name` 写入的是 NUL 结尾字符串。
        let name = unsafe { CStr::from_ptr(buffer.as_ptr().cast()) }
            .to_string_lossy()
            .into_owned();
        if !name.is_empty() {
            return name;
        }
    }
    format!("pid {pid}")
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `/private` 别名必须补回：内核报告的 fd 路径是真实路径，
    /// 而扫描结果用的是符号链接形式。这条曾经导致整个护栏静默失效。
    #[test]
    fn canonical_prefix_resolves_system_aliases() {
        assert_eq!(
            canonical_prefix(Path::new("/var/folders/x/busy.bin")),
            PathBuf::from("/private/var/folders/x/busy.bin")
        );
        assert_eq!(
            canonical_prefix(Path::new("/tmp/a")),
            PathBuf::from("/private/tmp/a")
        );
        // 用户目录保持原样，不受影响。
        assert_eq!(
            canonical_prefix(Path::new("/Users/alice/Library/Caches/Google")),
            PathBuf::from("/Users/alice/Library/Caches/Google")
        );
    }

    /// 结构体布局必须与内核 ABI 严格一致。
    ///
    /// 这两个数字不是「随手记下来的」：`vip_path` 的偏移曾被我算成 192（多算了 16 字节），
    /// 导致路径从字符串中间开始读，护栏静默失效。用 `offset_of!` 把它钉死，
    /// 任何字段增删都会在这里立刻炸出来，而不是变成运行时的静默错误。
    #[test]
    fn vnode_info_path_layout_matches_kernel_abi() {
        assert_eq!(
            std::mem::offset_of!(VnodeInfoPath, vip_path),
            176,
            "vip_path 偏移应为 24（proc_fileinfo）+ 152（vnode_info）"
        );
        assert_eq!(
            std::mem::size_of::<VnodeInfoPath>(),
            1200,
            "整块结构应为 176 + 1024，与 PROC_PIDFDVNODEPATHINFO_SIZE 一致"
        );
    }

    /// 快照查询绝不能因为「进程开着 `/` 或 `/var`」就判定目标被占用。
    ///
    /// 这条是回归护栏：快照版第一次实现时用 `ancestors()` 向上遍历，
    /// 结果临时目录里的每个目标都命中二十几个进程，清理变成「什么都清不掉」。
    #[test]
    fn snapshot_ignores_ancestor_holders() {
        let holders = vec![
            (PathBuf::from("/"), vec!["launchd".to_owned()]),
            (PathBuf::from("/private/var"), vec!["Finder".to_owned()]),
            (
                PathBuf::from("/private/var/folders/x/Caches/Google/data.bin"),
                vec!["Google Chrome".to_owned()],
            ),
        ];
        let snapshot = LibprocUsageSnapshot { holders };

        // 目标自身之下有持有者：命中。
        let hit = snapshot
            .processes_using(Path::new("/var/folders/x/Caches/Google"))
            .expect("查询应成功");
        assert_eq!(hit, vec!["Google Chrome".to_owned()]);

        // 兄弟目录：不命中，且绝不因为开着 `/var` 而误报。
        let miss = snapshot
            .processes_using(Path::new("/var/folders/x/Caches/Codex"))
            .expect("查询应成功");
        assert!(miss.is_empty(), "不该命中祖先目录的持有者：{miss:?}");
    }

    /// 二分 + 前缀区间只能命中「目标自身或目标之下」，不能把同前缀的兄弟误算进来。
    ///
    /// 表里刻意放了 `/a/b-c` 与 `/a/b.c`：它们按字节序排在 `/a/b/` 之前，
    /// 若「第一个不命中就 break」，真正的子路径 `/a/b/c` 会被整段漏掉。
    #[test]
    fn snapshot_prefix_range_has_no_false_positive() {
        let holders = vec![
            (PathBuf::from("/a/b"), vec!["exact".to_owned()]),
            (PathBuf::from("/a/b-c"), vec!["dash".to_owned()]),
            (PathBuf::from("/a/b.c"), vec!["dot".to_owned()]),
            (PathBuf::from("/a/b/c"), vec!["child".to_owned()]),
            (PathBuf::from("/a/b2"), vec!["lookalike".to_owned()]),
            (PathBuf::from("/a/bb"), vec!["sibling".to_owned()]),
        ];
        let snapshot = LibprocUsageSnapshot { holders };

        // 目标自身与真子路径都命中，按进程名排序；同前缀兄弟绝不能混进来。
        let hit = snapshot
            .processes_using(Path::new("/a/b"))
            .expect("查询应成功");
        assert_eq!(hit, vec!["child".to_owned(), "exact".to_owned()]);

        // 子路径只命中它自己那一段。
        let child = snapshot
            .processes_using(Path::new("/a/b/c"))
            .expect("查询应成功");
        assert_eq!(child, vec!["child".to_owned()]);

        // 不在表里的更深路径在区间之外：查到越过上界就停。
        let deeper = snapshot
            .processes_using(Path::new("/a/b/c/d"))
            .expect("查询应成功");
        assert!(deeper.is_empty(), "不该越界命中：{deeper:?}");
    }

    /// 只有「目标本身或目标之下」才算命中。
    ///
    /// 反方向（进程持有祖先目录）绝不能算：几乎每个进程都开着 `/` 与 `/private`，
    /// 算进来会让每一条都被判成占用，护栏直接失效。
    #[test]
    fn touches_ignores_ancestor_directories() {
        let target = Path::new("/private/var/cache/Google");
        assert!(touches(target, Path::new("/private/var/cache/Google")));
        assert!(touches(
            target,
            Path::new("/private/var/cache/Google/Cache/a.bin")
        ));
        assert!(!touches(target, Path::new("/private/var")));
        assert!(!touches(target, Path::new("/")));
        assert!(!touches(target, Path::new("/private/var/cache/Codex")));
    }
}
