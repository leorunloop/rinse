//! CoreFoundation 的卷容量查询（只读），用来拿「含可清除空间」的可用量。
//!
//! 为什么需要它：`statfs` 的 `f_bavail` 只回答「现在真能写进去多少」，
//! 而 Finder 显示的是把可清除空间也算进来的数字。macOS 的 `volumeAvailableCapacityForImportantUsage`
//! 就是后者；两者之差是可清除空间（口径与对账见 `docs/phase1-system-scan-analysis.md` §2.4）。
//!
//! 这里直接声明用到的几个 CoreFoundation C 函数，没有用绑定 crate：`core-foundation-sys`
//! 没有导出这个资源键和 `CFURLCopyResourcePropertyForKey`，`objc2-core-foundation` 导出了，
//! 但为这一处查询要多带五个依赖（评估记录见 `docs/dependencies.md`）。
//! 唯一需要 ObjC runtime 的地方是 autorelease pool——`CFURLCopyResourcePropertyForKey`
//! 内部会创建临时对象，1 Hz 轮询必须给它们一个池子，否则会缓慢泄漏。

use std::ffi::c_void;
use std::os::unix::ffi::OsStrExt;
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
    let bytes = path.as_os_str().as_bytes();
    let length = isize::try_from(bytes.len()).ok()?;
    // SAFETY: 以下全是 CoreFoundation 的只读查询：
    // - `bytes` 在本次调用期间有效，长度按字节数传入；
    // - create/copy 出来的对象归本函数所有，用 CFRelease 释放；
    // - `value` 先由 CFURLCopyResourcePropertyForKey 写入，确认非空后才交给 CFNumberGetValue；
    // - autorelease pool 在本线程内 push/pop 成对出现。
    unsafe {
        let pool = objc_autoreleasePoolPush();
        // 这个路径只用来定位它所在的卷；按「非目录」创建 URL 只是不在末尾补斜杠。
        let url =
            CFURLCreateFromFileSystemRepresentation(std::ptr::null(), bytes.as_ptr(), length, 0);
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
                if ok != 0 {
                    // 负数不是合法容量，按「读不到」处理。
                    result = u64::try_from(capacity).ok();
                }
            }
        }
        objc_autoreleasePoolPop(pool);
        result
    }
}
