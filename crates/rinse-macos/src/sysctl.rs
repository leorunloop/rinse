//! `sysctlbyname(3)` 的类型化只读封装：按名字读一个定长值或 UTF-8 字符串。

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
// SAFETY: `xsw_usage` 是 `#[repr(C)]`，字段全是整数，没有填充字节。
unsafe impl SysctlValue for libc::xsw_usage {}
// SAFETY: `timeval` 在 macOS 上由 `i64` + `i32` 构成，只用来读取 `tv_sec`。
unsafe impl SysctlValue for libc::timeval {}

/// 读取名为 `name` 的 sysctl，要求内核返回的长度恰好等于 `T` 的大小。
pub(crate) fn read<T: SysctlValue>(name: &'static CStr) -> Result<T, PlatformError> {
    let mut value = MaybeUninit::<T>::zeroed();
    let mut size = size_of::<T>();
    // SAFETY: `name` 是 NUL 结尾的 C 字符串；`value` 指向 `size` 字节的可写内存。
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

/// 读取变长字符串类型的 sysctl（如 `hw.model`、`machdep.cpu.brand_string`），取不到返回 `None`。
pub(crate) fn read_string(name: &'static CStr) -> Option<String> {
    let mut size: usize = 0;
    // SAFETY: 传空指针探测长度，内核通过 `size` 返回所需字节数。
    let probe = unsafe {
        libc::sysctlbyname(
            name.as_ptr(),
            std::ptr::null_mut(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if probe != 0 || size == 0 {
        return None;
    }
    let mut buf = vec![0_u8; size];
    // SAFETY: `buf` 已分配 `size` 字节，`sysctlbyname` 至多写入 `size` 字节。
    let rc = unsafe {
        libc::sysctlbyname(
            name.as_ptr(),
            buf.as_mut_ptr().cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc != 0 || size == 0 {
        return None;
    }
    buf.truncate(size);
    while buf.last() == Some(&0) {
        buf.pop();
    }
    let text = String::from_utf8_lossy(&buf).trim().to_owned();
    if text.is_empty() { None } else { Some(text) }
}

/// sysctl 名字都是 ASCII 字面量；万一不是 UTF-8，错误文案里给一个占位符。
fn printable(name: &'static CStr) -> &'static str {
    name.to_str().unwrap_or("<非 UTF-8 名称>")
}
