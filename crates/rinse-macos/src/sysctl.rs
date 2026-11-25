//! `sysctlbyname(3)` 的类型化只读封装：按名字读一个定长值。
//!
//! 手写而不用 `sysctl` crate 的理由见 `docs/工程规范/002-依赖与自研记录.md`：这里只读三个定长 key，
//! 而那个 crate 在长度不符时直接 `assert!`，放进 FFI 调用链等于把错误变成崩溃。

use std::ffi::CStr;
use std::io;
use std::mem::MaybeUninit;

use crate::PlatformError;

/// 可以直接由 `sysctlbyname` 填充的值类型。
///
/// # Safety
///
/// 实现者必须是「任意比特模式都合法」的定长类型（整数，或只含整数字段且没有填充的
/// `#[repr(C)]` 结构体）：[`read`] 会把内核写出的原始字节直接当成 `Self`。
pub(crate) unsafe trait SysctlValue: Copy {}

// SAFETY: 整数的任意比特模式都是合法值。
unsafe impl SysctlValue for u64 {}
// SAFETY: 整数的任意比特模式都是合法值。
unsafe impl SysctlValue for i32 {}
// SAFETY: `xsw_usage` 是 `#[repr(C)]`，字段全是整数（3 × u64 + 页大小 + encrypted 标志），
// 没有填充字节。
unsafe impl SysctlValue for libc::xsw_usage {}

/// 读取名为 `name` 的 sysctl，要求内核返回的长度恰好等于 `T` 的大小。
///
/// 长度不符按错误返回而不是硬读：内核换了结构体布局时，这里是第一个发现的地方。
pub(crate) fn read<T: SysctlValue>(name: &'static CStr) -> Result<T, PlatformError> {
    let mut value = MaybeUninit::<T>::zeroed();
    let mut size = size_of::<T>();
    // SAFETY: `name` 是 NUL 结尾的 C 字符串；`value` 指向 `size` 字节的可写内存，
    // 内核最多写入 `size` 字节，并把实际长度回写到 `size`。
    let rc = unsafe {
        libc::sysctlbyname(
            name.as_ptr(),
            value.as_mut_ptr().cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc != 0 {
        return Err(PlatformError::Sysctl {
            name: printable(name),
            source: io::Error::last_os_error(),
        });
    }
    if size != size_of::<T>() {
        return Err(PlatformError::SysctlSize {
            name: printable(name),
            actual: size,
        });
    }
    // SAFETY: 缓冲区已全零初始化，`T: SysctlValue` 保证任意比特模式都是合法的 `T`。
    Ok(unsafe { value.assume_init() })
}

/// sysctl 名字都是 ASCII 字面量；万一不是 UTF-8，错误文案里给一个占位符。
fn printable(name: &'static CStr) -> &'static str {
    name.to_str().unwrap_or("<非 UTF-8 名称>")
}
