//! 系统废纸篓：`NSFileManager` 的 `trashItemAtURL:resultingItemURL:error:` 与 `moveItemAtURL:toURL:error:`。
//!
//! 为什么不用 `unlink` / `remove_dir_all`：永久删除不可恢复。整个清理功能能被信任的前提，
//! 是用户随时能从 Finder 里把东西拖回来，所以写路径只能走系统废纸篓 API。
//!
//! 这里只做两件事，都用 Objective-C 运行时调用：
//! 1. [`move_to_trash`]：移入废纸篓，并**精确取回实际落点**（系统遇到重名会自动加后缀，
//!    提前拼 `~/.Trash/<name>` 猜是错的）；
//! 2. [`restore_from_trash`]：把落点原子移回原路径。
//!
//! 全部调用都在显式 `NSAutoreleasePool` 里进行：这个模块会被扫描结果页的后台队列调用，
//! 没有 pool 就会把 ObjC 对象漏到线程退出。

use std::ffi::{CString, c_char, c_void};
use std::path::{Path, PathBuf};

use rinse_core::TrashMover;

use crate::cf;

/// `NSString`/`NSURL`/`NSError` 的统一指针别名（都是 ObjC 对象）。
type Obj = *mut c_void;

/// ObjC 的 `BOOL`（arm64 上是 `signed char`）。
type ObjcBool = i8;

#[link(name = "Foundation", kind = "framework")]
unsafe extern "C" {}

unsafe extern "C" {
    /// 取类对象。
    fn objc_getClass(name: *const c_char) -> Obj;
    /// 取方法 selector。
    fn sel_registerName(name: *const c_char) -> Obj;
    /// 创建自动释放池，返回值要交给 [`objc_autoreleasePoolPop`]。
    fn objc_autoreleasePoolPush() -> Obj;
    /// 销毁自动释放池。
    fn objc_autoreleasePoolPop(pool: Obj);
    /// 消息发送的唯一入口。必须按实际签名 transmute 后调用。
    fn objc_msgSend();
}

/// `+[NSURL fileURLWithPath:]` 的签名：类方法，一个 `NSString`。
type MsgSendClassUrl = unsafe extern "C" fn(Obj, Obj, Obj) -> Obj;
/// `-[NSFileManager trashItemAtURL:resultingItemURL:error:]`。
type MsgSendTrash = unsafe extern "C" fn(Obj, Obj, Obj, *mut Obj, *mut Obj) -> ObjcBool;
/// `-[NSFileManager moveItemAtURL:toURL:error:]`。
type MsgSendMove = unsafe extern "C" fn(Obj, Obj, Obj, Obj, *mut Obj) -> ObjcBool;
/// `-[NSURL path]`。
type MsgSendUrlToPath = unsafe extern "C" fn(Obj, Obj) -> Obj;
/// `-[NSString UTF8String]`。
type MsgSendToCStr = unsafe extern "C" fn(Obj, Obj) -> *const c_char;
/// `+[NSFileManager defaultManager]`。
type MsgSendClassSelf = unsafe extern "C" fn(Obj, Obj) -> Obj;

/// 取 selector。
fn sel(name: &str) -> Obj {
    let Ok(c_name) = CString::new(name) else {
        return std::ptr::null_mut();
    };
    // SAFETY: `c_name` 是以 NUL 结尾的合法 C 字符串，selector 名在整个进程生命周期内有效。
    unsafe { sel_registerName(c_name.as_ptr()) }
}

/// 取类对象。
fn class(name: &str) -> Obj {
    let Ok(c_name) = CString::new(name) else {
        return std::ptr::null_mut();
    };
    // SAFETY: 同上；`objc_getClass` 返回进程内稳定的类对象。
    unsafe { objc_getClass(c_name.as_ptr()) }
}

/// 把 Rust 路径变成 `NSURL`（file URL）。
///
/// 返回的对象由当前自动释放池持有，调用方不需要（也不能）手动释放。
fn file_url(path: &Path) -> Result<Obj, String> {
    use std::os::unix::ffi::OsStrExt;

    let bytes = path.as_os_str().as_bytes();
    let c_path = CString::new(bytes).map_err(|_| format!("路径含 NUL 字节：{}", path.display()))?;

    // 复用 `cf` 模块的封装：CFString 与 NSString 是 toll-free bridged，可直接当 NSString 用。
    // 持有 `OwnedCF`：CFString 是 Create Rule 的 +1 所有权，不受自动释放池管理，
    // 靠这个守卫在 `file_url` 返回时自动 `CFRelease`，否则每次移入/回滚都泄漏一个。
    let ns_string = cf::cf_string_from_bytes(&c_path)
        .ok_or_else(|| format!("无法构造字符串：{}", path.display()))?;

    let url_class = class("NSURL");
    let file_url_sel = sel("fileURLWithPath:");
    if url_class.is_null() || file_url_sel.is_null() {
        return Err("Objective-C 运行时不可用（NSURL）".to_owned());
    }

    // SAFETY: 签名与 `+[NSURL fileURLWithPath:]` 一致（类对象、SEL、NSString 参数）。
    let msg: MsgSendClassUrl = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
    // SAFETY: `msg` 已按上面的签名转换；`url_class`/`file_url_sel` 均非空，`ns_string` 由
    // `OwnedCF` 守卫持有、在此调用期间有效（toll-free bridged 到 NSString）。
    let url = unsafe { msg(url_class, file_url_sel, ns_string.0.cast_mut()) };
    if url.is_null() {
        return Err(format!("无法构造文件 URL：{}", path.display()));
    }
    Ok(url)
}

/// 读 `-[NSURL path]` 得到 Rust 路径。
fn url_path(url: Obj) -> Result<PathBuf, String> {
    use std::os::unix::ffi::OsStrExt;

    let path_sel = sel("path");
    let utf8_sel = sel("UTF8String");
    if path_sel.is_null() || utf8_sel.is_null() {
        return Err("Objective-C 运行时不可用（NSURL.path）".to_owned());
    }

    // SAFETY: `-[NSURL path]` 无参数、返回 NSString。
    let msg_path: MsgSendUrlToPath = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
    // SAFETY: 签名与 `-[NSURL path]` 一致（无参数、返回 NSString）。
    let ns_path = unsafe { msg_path(url, path_sel) };
    if ns_path.is_null() {
        return Err("结果 URL 没有 path".to_owned());
    }

    // SAFETY: `-[NSString UTF8String]` 返回一个由该 NSString 拥有的 NUL 结尾缓冲，
    // 在 `ns_path` 存活期间有效；本函数立即复制成 PathBuf，不保留指针。
    let msg_cstr: MsgSendToCStr = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
    // SAFETY: 签名与 `-[NSString UTF8String]` 一致；返回值在 `ns_path` 存活期间有效，
    // 本函数立即复制成 PathBuf，不保留该指针。
    let raw = unsafe { msg_cstr(ns_path, utf8_sel) };
    if raw.is_null() {
        return Err("结果路径无法编码为 UTF-8".to_owned());
    }
    // SAFETY: 上一行已确认为非空、NUL 结尾。
    let bytes = unsafe { std::ffi::CStr::from_ptr(raw) }.to_bytes();
    Ok(PathBuf::from(std::ffi::OsStr::from_bytes(bytes)))
}

/// 读取 `-[NSError localizedDescription]`，失败时给出可读的系统原因。
///
/// 之前 `error` 出参传 `NULL`，用户只看到「系统拒绝移入废纸篓」这一句，
/// 分不清是权限不足、文件被占用还是别的。系统给的原因比我们猜的准得多。
fn error_description(ns_error: Obj) -> Option<String> {
    if ns_error.is_null() {
        return None;
    }
    let desc_sel = sel("localizedDescription");
    let utf8_sel = sel("UTF8String");
    if desc_sel.is_null() || utf8_sel.is_null() {
        return None;
    }

    // SAFETY: 签名与 `-[NSError localizedDescription]` 一致（无参数、返回 NSString）。
    let msg_desc: MsgSendUrlToPath = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
    // SAFETY: `msg_desc` 已按上述签名转换；`ns_error` 由调用方确认为非空 ObjC 对象。
    let description = unsafe { msg_desc(ns_error, desc_sel) };
    if description.is_null() {
        return None;
    }

    // SAFETY: 签名与 `-[NSString UTF8String]` 一致；返回值在 `description` 存活期间有效。
    let msg_cstr: MsgSendToCStr = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
    // SAFETY: `msg_cstr` 已按上述签名转换；`description` 已确认为非空 NSString。
    let raw = unsafe { msg_cstr(description, utf8_sel) };
    if raw.is_null() {
        return None;
    }
    // SAFETY: 上一行已确认为非空、NUL 结尾。
    let text = unsafe { std::ffi::CStr::from_ptr(raw) }
        .to_string_lossy()
        .into_owned();
    if text.is_empty() { None } else { Some(text) }
}

/// 取 `+[NSFileManager defaultManager]`。
fn default_manager() -> Result<Obj, String> {
    let manager_class = class("NSFileManager");
    let default_sel = sel("defaultManager");
    if manager_class.is_null() || default_sel.is_null() {
        return Err("Objective-C 运行时不可用（NSFileManager）".to_owned());
    }
    // SAFETY: 签名与 `+[NSFileManager defaultManager]` 一致（类对象、SEL）。
    let msg: MsgSendClassSelf = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
    // SAFETY: 签名与 `+[NSFileManager defaultManager]` 一致（类对象、SEL）。
    let manager = unsafe { msg(manager_class, default_sel) };
    if manager.is_null() {
        Err("无法取得 NSFileManager".to_owned())
    } else {
        Ok(manager)
    }
}

/// 真实实现：系统废纸篓 + 原子移回。
#[derive(Debug, Clone, Copy, Default)]
pub struct FileSystemTrashMover;

impl TrashMover for FileSystemTrashMover {
    fn move_to_trash(&self, path: &Path) -> Result<PathBuf, String> {
        // SAFETY: `objc_autoreleasePoolPush` 必须与 `objc_autoreleasePoolPop` 成对；
        // 下面所有 ObjC 调用都在这个 pool 的生命周期内，`_pool` 在手写守卫里成对弹出。
        let _pool = AutoReleasePool::new();

        let manager = default_manager()?;
        let url = file_url(path)?;
        let trash_sel = sel("trashItemAtURL:resultingItemURL:error:");
        if trash_sel.is_null() {
            return Err("Objective-C 运行时不可用（trashItemAtURL）".to_owned());
        }

        let mut resulting: Obj = std::ptr::null_mut();
        let mut ns_error: Obj = std::ptr::null_mut();
        // SAFETY: 签名与 `-[NSFileManager trashItemAtURL:resultingItemURL:error:]` 一致。
        let msg: MsgSendTrash = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
        // SAFETY: 签名与 `-[NSFileManager trashItemAtURL:resultingItemURL:error:]` 一致；
        // `resulting` 与 `ns_error` 都是有效的出参槽位，失败时由后者取系统原因。
        let ok = unsafe {
            msg(
                manager,
                trash_sel,
                url,
                (&raw mut resulting),
                (&raw mut ns_error),
            )
        };
        if ok == 0 {
            let detail = error_description(ns_error).unwrap_or_else(|| "系统未提供原因".to_owned());
            return Err(format!(
                "系统拒绝移入废纸篓（{detail}）：{}",
                path.display()
            ));
        }
        if resulting.is_null() {
            return Err("系统未返回废纸篓落点".to_owned());
        }
        url_path(resulting)
    }

    fn restore_from_trash(&self, trashed_path: &Path, original_path: &Path) -> Result<(), String> {
        let _pool = AutoReleasePool::new();

        // 目标父目录可能已在清理时一并消失；先补出来，否则 moveItem 会失败。
        if let Some(parent) = original_path.parent() {
            std::fs::create_dir_all(parent)
                .map_err(|err| format!("无法创建目标父目录 {}：{err}", parent.display()))?;
        }
        // 调用方已保证原路径不存在；这里再挡一次，绝不给覆盖留机会。
        if std::fs::symlink_metadata(original_path).is_ok() {
            return Err(format!(
                "原路径已存在，拒绝覆盖：{}",
                original_path.display()
            ));
        }

        let manager = default_manager()?;
        let from = file_url(trashed_path)?;
        let to = file_url(original_path)?;
        let move_sel = sel("moveItemAtURL:toURL:error:");
        if move_sel.is_null() {
            return Err("Objective-C 运行时不可用（moveItemAtURL）".to_owned());
        }

        // SAFETY: 签名与 `-[NSFileManager moveItemAtURL:toURL:error:]` 一致；
        // `ns_error` 是有效的出参槽位，失败时由它取系统给出的拒绝原因。
        let msg: MsgSendMove = unsafe { std::mem::transmute(objc_msgSend as *const ()) };
        let mut ns_error: Obj = std::ptr::null_mut();
        // SAFETY: 签名与 `-[NSFileManager moveItemAtURL:toURL:error:]` 一致；
        // `ns_error` 是有效的出参槽位。
        let ok = unsafe { msg(manager, move_sel, from, to, (&raw mut ns_error)) };
        if ok == 0 {
            let detail = error_description(ns_error).unwrap_or_else(|| "系统未提供原因".to_owned());
            return Err(format!(
                "系统拒绝移回（{detail}）{}：{}",
                trashed_path.display(),
                original_path.display()
            ));
        }
        Ok(())
    }
}

/// 自动释放池守卫：构造即 push，析构即 pop。
struct AutoReleasePool(Obj);

impl AutoReleasePool {
    fn new() -> Self {
        // SAFETY: push 返回的 token 必须交给同一个线程的 pop。
        Self(unsafe { objc_autoreleasePoolPush() })
    }
}

impl Drop for AutoReleasePool {
    fn drop(&mut self) {
        // SAFETY: `self.0` 来自本线程的 `objc_autoreleasePoolPush`，且只在此处弹出一次。
        unsafe { objc_autoreleasePoolPop(self.0) };
    }
}
