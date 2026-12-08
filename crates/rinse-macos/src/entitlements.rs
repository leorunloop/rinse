//! 代码签名 Entitlements 读取：只取 `com.apple.security.application-groups`。
//!
//! 走 macOS `Security.framework` 的 C API，不调用任何外部命令：
//! `SecStaticCodeCreateWithPath` → `SecCodeCopySigningInformation` → 读
//! `kSecCodeInfoEntitlementsDict`。未签名、读取失败或无该字段时静默返回空列表——
//! Entitlements 只是增强信号，不应让整次卸载扫描失败。

use std::ffi::CString;
use std::path::Path;

use crate::cf::{self, CF_STRING_ENCODING_UTF8, CFRef, OwnedCF};

/// `kSecCSDefaultFlags`。
const SEC_CS_DEFAULT_FLAGS: u32 = 0;
/// `kCFURLPOSIXPathStyle`。
const CF_URL_POSIX_PATH_STYLE: i32 = 0;
/// `CFStringGetCString` 的缓冲长度；App Group 标识不会接近这个长度。
const ENTITLEMENT_STRING_BUFFER: usize = 1024;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFURLCreateWithFileSystemPath(
        allocator: CFRef,
        file_path: CFRef,
        path_style: i32,
        is_directory: u8,
    ) -> CFRef;
    fn CFArrayGetTypeID() -> usize;
    fn CFDictionaryGetTypeID() -> usize;
}

#[link(name = "Security", kind = "framework")]
unsafe extern "C" {
    fn SecStaticCodeCreateWithPath(path: CFRef, flags: u32, code: *mut CFRef) -> i32;
    fn SecCodeCopySigningInformation(code: CFRef, flags: u32, info: *mut CFRef) -> i32;
    static kSecCodeInfoEntitlementsDict: CFRef;
}

/// 读取应用包声明的 App Group 列表；失败一律返回空列表。
#[must_use]
pub fn application_groups(app: &Path) -> Vec<String> {
    let Some(info) = signing_info(app) else {
        return Vec::new();
    };

    // SAFETY: `info.0` 已确认为非空；先核对类型再取字典值。
    unsafe {
        if cf::CFGetTypeID(info.0) != CFDictionaryGetTypeID() {
            return Vec::new();
        }
    }
    // SAFETY: `kSecCodeInfoEntitlementsDict` 是 Security.framework 导出的 CFString 键；
    // `info.0` 已确认是 CFDictionary。返回的是 Get 规则借用值，有效期由 `info` 持有。
    let entitlements = unsafe { cf::CFDictionaryGetValue(info.0, kSecCodeInfoEntitlementsDict) };
    if entitlements.is_null() {
        return Vec::new();
    }
    // SAFETY: 同上，核对取出的值确实是字典。
    unsafe {
        if cf::CFGetTypeID(entitlements) != CFDictionaryGetTypeID() {
            return Vec::new();
        }
    }
    // `info` 在本函数结束前始终存活，借用值在此期间有效。
    app_groups_from_entitlements(entitlements)
}

/// 取签名信息字典（Copy 规则，由 [`OwnedCF`] 释放）。
fn signing_info(app: &Path) -> Option<OwnedCF> {
    use std::os::unix::ffi::OsStrExt;

    let c_path = CString::new(app.as_os_str().as_bytes()).ok()?;
    let path_string = cf::cf_string_from_bytes(&c_path)?;

    // SAFETY: `path_string` 是本地持有、非空的 CFString；`CFURLCreateWithFileSystemPath`
    // 接受 POSIX 路径并返回 Create 规则的新 CFURL，随后由 `OwnedCF` 成对释放。
    let url = unsafe {
        CFURLCreateWithFileSystemPath(std::ptr::null(), path_string.0, CF_URL_POSIX_PATH_STYLE, 1)
    };
    if url.is_null() {
        return None;
    }
    let url = OwnedCF(url);

    let mut code: CFRef = std::ptr::null();
    // SAFETY: `url.0` 是有效 CFURL；`code` 是有效的出参槽位。
    let code_status =
        unsafe { SecStaticCodeCreateWithPath(url.0, SEC_CS_DEFAULT_FLAGS, &raw mut code) };
    if code_status != 0 || code.is_null() {
        return None;
    }
    let code = OwnedCF(code);

    let mut info: CFRef = std::ptr::null();
    // SAFETY: `code.0` 是有效的静态代码对象；`info` 是有效的出参槽位。
    let info_status =
        unsafe { SecCodeCopySigningInformation(code.0, SEC_CS_DEFAULT_FLAGS, &raw mut info) };
    if info_status != 0 || info.is_null() {
        return None;
    }
    let info = OwnedCF(info);

    Some(info)
}

/// 从 entitlements 字典中读取 App Group 数组。
fn app_groups_from_entitlements(entitlements: CFRef) -> Vec<String> {
    let Some(value) = cf::dict_get(entitlements, c"com.apple.security.application-groups") else {
        return Vec::new();
    };
    // SAFETY: `value` 来自 CFDictionaryGetValue，先核对为 CFArray。
    unsafe {
        if cf::CFGetTypeID(value) != CFArrayGetTypeID() {
            return Vec::new();
        }
    }

    // SAFETY: 已确认是 CFArray；逐个按下标取值并复制为 Rust 字符串。
    let count = unsafe { cf::CFArrayGetCount(value) };
    let mut groups = Vec::new();
    for index in 0..count {
        // SAFETY: `index` 在 [0, count) 内。
        let item = unsafe { cf::CFArrayGetValueAtIndex(value, index) };
        if let Some(group) = copy_cf_string(item)
            && !groups.contains(&group)
        {
            groups.push(group);
        }
    }
    groups
}

/// 把 `CFString` 复制为 Rust `String`；类型不符或编码失败时返回 `None`。
fn copy_cf_string(value: CFRef) -> Option<String> {
    if value.is_null() {
        return None;
    }
    // SAFETY: 先核对类型再读取。
    unsafe {
        if cf::CFGetTypeID(value) != cf::CFStringGetTypeID() {
            return None;
        }
    }
    let mut buffer = [0_u8; ENTITLEMENT_STRING_BUFFER];
    // SAFETY: 缓冲区可写，长度与编码常量由 CoreFoundation 约定提供。
    let ok = unsafe {
        cf::CFStringGetCString(
            value,
            buffer.as_mut_ptr().cast(),
            isize::try_from(buffer.len()).ok()?,
            CF_STRING_ENCODING_UTF8,
        )
    };
    if ok == 0 {
        return None;
    }
    let len = buffer.iter().position(|byte| *byte == 0)?;
    let text = String::from_utf8_lossy(&buffer[..len]).trim().to_owned();
    if text.is_empty() { None } else { Some(text) }
}
