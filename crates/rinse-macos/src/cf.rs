//! CoreFoundation 与 IOKit 基础只读绑定，供 `disk_io` 与 `power` 共用。

use std::ffi::{CStr, c_void};

/// CoreFoundation 对象指针别名。
pub(crate) type CFRef = *const c_void;
/// CoreFoundation `Boolean`（`unsigned char`）。
pub(crate) type CFBoolean = u8;
/// CoreFoundation UTF-8 编码常量。
pub(crate) const CF_STRING_ENCODING_UTF8: u32 = 0x0800_0100;
/// `kCFNumberSInt64Type`。
pub(crate) const CF_NUMBER_SINT64_TYPE: i32 = 4;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    pub(crate) fn CFRelease(cf: CFRef);
    pub(crate) fn CFGetTypeID(cf: CFRef) -> usize;
    pub(crate) fn CFBooleanGetTypeID() -> usize;
    pub(crate) fn CFBooleanGetValue(boolean: CFRef) -> CFBoolean;
    pub(crate) fn CFNumberGetTypeID() -> usize;
    pub(crate) fn CFNumberGetValue(
        number: CFRef,
        the_number_type: i32,
        value_ptr: *mut c_void,
    ) -> CFBoolean;
    pub(crate) fn CFStringGetTypeID() -> usize;
    pub(crate) fn CFStringCreateWithCString(
        alloc: CFRef,
        c_str: *const libc::c_char,
        encoding: u32,
    ) -> CFRef;
    pub(crate) fn CFStringGetCString(
        the_string: CFRef,
        buffer: *mut libc::c_char,
        buffer_size: isize,
        encoding: u32,
    ) -> CFBoolean;
    pub(crate) fn CFDictionaryGetValue(the_dict: CFRef, key: CFRef) -> CFRef;
    pub(crate) fn CFArrayGetCount(the_array: CFRef) -> isize;
    pub(crate) fn CFArrayGetValueAtIndex(the_array: CFRef, idx: isize) -> CFRef;
}

/// 持有必须 `CFRelease` 的 CoreFoundation 对象，离开作用域自动释放。
pub(crate) struct OwnedCF(pub(crate) CFRef);

impl Drop for OwnedCF {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: `self.0` 是通过 Create/Copy 规则获得的非空 CF 对象，成对释放一次。
            unsafe { CFRelease(self.0) };
        }
    }
}

/// 构造 `CFString`（UTF-8）。
pub(crate) fn cf_string(name: &'static CStr) -> Option<OwnedCF> {
    // SAFETY: `name` 是静态 NUL 结尾 ASCII/UTF-8 字面量。
    let raw = unsafe {
        CFStringCreateWithCString(std::ptr::null(), name.as_ptr(), CF_STRING_ENCODING_UTF8)
    };
    if raw.is_null() {
        None
    } else {
        Some(OwnedCF(raw))
    }
}

/// 用一段以 NUL 结尾的字节构造 `CFString`（toll-free bridged 到 `NSString`）。
///
/// 返回 [`OwnedCF`] 而不是裸指针：`CFStringCreateWithCString` 遵循 CoreFoundation
/// 的 Create Rule（返回 +1 所有权），**不受 `NSAutoreleasePool` 管理**。
/// 裸指针一旦离开作用域就永久泄漏，所以所有权必须由 `OwnedCF::drop` 兜住。
///
/// 需要传给 ObjC 方法时用 `ns_string.0`（`NSString` 与 `CFString` 是 toll-free bridged）。
pub(crate) fn cf_string_from_bytes(bytes: &std::ffi::CStr) -> Option<OwnedCF> {
    // SAFETY: `bytes` 是以 NUL 结尾的合法 C 字符串；`alloc = NULL` 用默认分配器。
    let raw = unsafe {
        CFStringCreateWithCString(std::ptr::null(), bytes.as_ptr(), CF_STRING_ENCODING_UTF8)
    };
    if raw.is_null() {
        None
    } else {
        Some(OwnedCF(raw))
    }
}

/// 从 `CFDictionary` 中读取给定键的值（`Get` 规则，不拥有引用）。
pub(crate) fn dict_get(dict: CFRef, key_name: &'static CStr) -> Option<CFRef> {
    if dict.is_null() {
        return None;
    }
    let key = cf_string(key_name)?;
    // SAFETY: `dict` 与 `key.0` 均非空有效。
    let val = unsafe { CFDictionaryGetValue(dict, key.0) };
    if val.is_null() { None } else { Some(val) }
}

/// 从 `CFDictionary` 中读取非负 `i64` 数值。
pub(crate) fn dict_u64(dict: CFRef, key_name: &'static CStr) -> Option<u64> {
    let val = dict_get(dict, key_name)?;
    cf_to_u64(val)
}

/// 把未知 `CFRef` 解析为非负 `u64`。
pub(crate) fn cf_to_u64(val: CFRef) -> Option<u64> {
    if val.is_null() {
        return None;
    }
    // SAFETY: 先核对 `CFGetTypeID` 为 `CFNumberGetTypeID()` 再调用 `CFNumberGetValue`。
    unsafe {
        if CFGetTypeID(val) != CFNumberGetTypeID() {
            return None;
        }
        let mut out = 0_i64;
        if CFNumberGetValue(val, CF_NUMBER_SINT64_TYPE, (&raw mut out).cast()) != 0 {
            u64::try_from(out).ok()
        } else {
            None
        }
    }
}

/// 从 `CFDictionary` 中读取 `CFBoolean`。
pub(crate) fn dict_bool(dict: CFRef, key_name: &'static CStr) -> Option<bool> {
    let val = dict_get(dict, key_name)?;
    // SAFETY: 先核对 `CFGetTypeID` 为 `CFBooleanGetTypeID()`。
    unsafe {
        if CFGetTypeID(val) == CFBooleanGetTypeID() {
            Some(CFBooleanGetValue(val) != 0)
        } else {
            None
        }
    }
}

/// 从 `CFDictionary` 中读取 `CFString`。
pub(crate) fn dict_string(dict: CFRef, key_name: &'static CStr) -> Option<String> {
    let val = dict_get(dict, key_name)?;
    let mut buf = [0_u8; 256];
    // SAFETY: 核对为 `CFStringGetTypeID()` 后复制到 256 字节栈缓冲。
    let ok = unsafe {
        if CFGetTypeID(val) != CFStringGetTypeID() {
            return None;
        }
        CFStringGetCString(
            val,
            buf.as_mut_ptr().cast(),
            isize::try_from(buf.len()).ok()?,
            CF_STRING_ENCODING_UTF8,
        ) != 0
    };
    if !ok {
        return None;
    }
    let len = buf.iter().position(|b| *b == 0).unwrap_or(buf.len());
    Some(String::from_utf8_lossy(&buf[..len]).into_owned())
}
