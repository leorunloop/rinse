//! CoreFoundation 的卷容量查询（只读），用来拿「含可清除空间」的可用量。
//!
//! 为什么需要它：`statfs` 的 `f_bavail` 只回答「现在真能写进去多少」，
//! 而 Finder 显示的是把可清除空间也算进来的数字。macOS 的 `volumeAvailableCapacityForImportantUsage`
//! 就是后者，本机实测两者相差 6.5 GB（见 `docs/phase1-system-scan-analysis.md` §2.4）。
//!
//! 这里直接调 CoreFoundation 的 C API，不引入 objc 绑定 crate：
//! `CFURL` 的 create/copy 规则是显式的「谁创建谁释放」，比 ObjC 消息更可控。
//! 唯一需要 ObjC runtime 的地方是 autorelease pool——`CFURLCopyResourcePropertyForKey`
//! 内部会创建临时对象，1 Hz 轮询必须给它们一个池子，否则会缓慢泄漏。

use std::ffi::c_void;
use std::path::Path;

/// `CFAllocatorRef` / `CFTypeRef` / `CFURLRef` / `CFStringRef` 在 ABI 上都是指针。
type CFRef = *const c_void;

/// CoreFoundation 的 `Boolean` 是 `unsigned char`。
type CFBoolean = u8;

/// `CFNumberType::kCFNumberSInt64Type`。
const CF_NUMBER_SINT64_TYPE: i32 = 4;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    /// `CFStringRef` 全局符号：卷的「重要用途可用容量」键（macOS 10.13+）。
    static kCFURLVolumeAvailableCapacityForImportantUsageKey: CFRef;

    fn CFURLCreateFromFileSystemRepresentation(
        allocator: CFRef,
        buffer: *const u8,
        buffer_length: isize,
        is_directory: CFBoolean,
    ) -> CFRef;

    fn CFURLCopyResourcePropertyForKey(
        url: CFRef,
        key: CFRef,
        property_value_out: *mut CFRef,
        error_out: *mut CFRef,
    ) -> CFBoolean;

    fn CFNumberGetValue(number: CFRef, the_number_type: i32, value_ptr: *mut c_void) -> CFBoolean;

    fn CFRelease(cf: CFRef);
}

#[link(name = "objc")]
unsafe extern "C" {
    fn objc_autoreleasePoolPush() -> *mut c_void;
    fn objc_autoreleasePoolPop(context: *mut c_void);
}

/// 返回 `path` 所在卷的「重要用途可用容量」（含可清除空间）。
///
/// 任何一步失败都返回 `None`，由调用方退回 `statfs` 的 `f_bavail`：
/// 宁可少报可清除空间，也不能让整份状态报告失败。
pub fn important_available_bytes(path: &Path) -> Option<u64> {
    use std::os::unix::ffi::OsStrExt;

    let bytes = path.as_os_str().as_bytes();
    let length = isize::try_from(bytes.len()).ok()?;
    // SAFETY: 以下全是 CoreFoundation 的只读查询：
    // - `bytes` 在本次调用期间有效，长度按字节数传入；
    // - create/copy 出来的对象归本函数所有，用 CFRelease 释放；
    // - `value` 先由 CFURLCopyResourcePropertyForKey 写入，确认非空后才交给 CFNumberGetValue；
    // - autorelease pool 在本线程内 push/pop 成对出现。
    unsafe {
        let pool = objc_autoreleasePoolPush();
        let url = CFURLCreateFromFileSystemRepresentation(
            std::ptr::null(),
            bytes.as_ptr(),
            length,
            0, // 卷路径本身不是目录（指 statfs("/") 这类挂载点，按文件路径处理即可）
        );
        let mut result = None;
        if !url.is_null() {
            let key = kCFURLVolumeAvailableCapacityForImportantUsageKey;
            let mut value: CFRef = std::ptr::null();
            let copied =
                CFURLCopyResourcePropertyForKey(url, key, &mut value, std::ptr::null_mut());
            CFRelease(url);
            if copied != 0 && !value.is_null() {
                let mut capacity = 0_i64;
                let ok = CFNumberGetValue(
                    value,
                    CF_NUMBER_SINT64_TYPE,
                    (&raw mut capacity).cast::<c_void>(),
                );
                CFRelease(value);
                if ok != 0 && capacity >= 0 {
                    result = Some(capacity as u64);
                }
            }
        }
        objc_autoreleasePoolPop(pool);
        result
    }
}
