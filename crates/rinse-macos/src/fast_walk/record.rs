//! `getattrlistbulk` 的请求规格与返回记录的解析。
//!
//! # 属性区布局
//!
//! 三个容易弄错的地方（都在真机上用 C 探针逐字节核对过），解析以此为准：
//!
//! 1. **`ATTR_CMN_RETURNED_ATTRS` 是必需属性**：不请求它内核直接返回 `EINVAL`；请求后内核
//!    总是把它（`attribute_set_t`，5 × `u32`）放在第一个属性位；
//! 2. **`attrreference_t.attr_dataoffset` 相对该 attrreference 自身**，不是相对记录起点；
//! 3. **文件属性按属性位序排布**：`ATTR_FILE_LINKCOUNT` 在 `ATTR_FILE_TOTALSIZE` 之前。
//!
//! 一条记录的完整排布：
//!
//! | 内容 | 类型 | 字节 |
//! |---|---|---|
//! | 记录长度（包含自身） | `u32` | 4 |
//! | `ATTR_CMN_RETURNED_ATTRS` | `attribute_set_t` | 20 |
//! | `ATTR_CMN_NAME` | `attrreference_t` | 8 |
//! | `ATTR_CMN_DEVID` | `dev_t` | 4 |
//! | `ATTR_CMN_OBJTYPE` | `fsobj_type_t` | 4 |
//! | `ATTR_CMN_MODTIME` | `timespec` | 16 |
//! | `ATTR_CMN_FLAGS` | `u32` | 4 |
//! | `ATTR_CMN_FILEID` | `u64` | 8 |
//! | `ATTR_FILE_LINKCOUNT` | `u32` | 4 |
//! | `ATTR_FILE_TOTALSIZE` | `off_t` | 8 |
//! | `ATTR_FILE_ALLOCSIZE` | `off_t` | 8 |
//! | 名称数据（NUL 结尾） | 字节串 | 变长 |
//!
//! 所有属性一律 4 字节对齐（包括 64 位类型），因此解析时不做任何填充计算。
//! 目录条目没有文件属性，所以每个属性是否存在都要看记录自带的 returned-attrs 位图。

/// 记录头：`u32` 长度 + `attribute_set_t`（5 × `u32`）。
const RECORD_HEADER_LEN: usize = 24;

/// `attribute_set_t.commonattr` 在记录里的偏移。
const RETURNED_COMMON_OFFSET: usize = 4;

/// `attribute_set_t.fileattr` 在记录里的偏移。
const RETURNED_FILE_OFFSET: usize = 16;

/// `attrreference_t`：`i32` 数据偏移 + `u32` 数据长度。
const ATTR_REFERENCE_LEN: usize = 8;

/// `timespec`：`i64` 秒 + `i64` 纳秒；这里只取秒。
const TIMESPEC_LEN: usize = 16;

/// `sys/vnode.h` 的 `enum vtype` 里参与统计的三个取值（libc 没有导出这些常量）。
const VREG: u32 = 1;
const VDIR: u32 = 2;
const VLNK: u32 = 5;

/// 目录条目的类型，只区分遍历关心的几种。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum ObjectKind {
    /// 普通文件。
    Regular,
    /// 目录。
    Directory,
    /// 符号链接。
    Symlink,
    /// socket / fifo / 设备文件等，不参与空间统计。
    Other,
}

impl ObjectKind {
    fn from_vtype(vtype: u32) -> Self {
        match vtype {
            VREG => Self::Regular,
            VDIR => Self::Directory,
            VLNK => Self::Symlink,
            _ => Self::Other,
        }
    }
}

/// 一条解析后的目录条目。
#[derive(Debug)]
pub(crate) struct EntryRecord<'a> {
    /// 条目名（不含结尾的 NUL）。原始字节，不保证是 UTF-8。
    pub(crate) name: &'a [u8],
    pub(crate) kind: ObjectKind,
    /// 所在设备号，表示法与 `MetadataExt::dev` 一致。
    pub(crate) device: u64,
    pub(crate) file_id: u64,
    pub(crate) link_count: u32,
    /// 所有 fork 的逻辑大小之和。内核按有符号数返回。
    pub(crate) total_size: i64,
    /// 真实物理分配字节数；目录没有该属性时为 0。
    pub(crate) alloc_size: i64,
    /// 是否为 iCloud / FileProvider 云端占位（`SF_DATALESS`）。
    pub(crate) is_dataless: bool,
    /// 是否带 BSD `UF_HIDDEN`。
    pub(crate) is_hidden: bool,
    pub(crate) modified_unix: Option<u64>,
}

/// 向内核请求的属性集合。
pub(crate) fn requested_attributes() -> libc::attrlist {
    libc::attrlist {
        bitmapcount: libc::ATTR_BIT_MAP_COUNT,
        reserved: 0,
        commonattr: libc::ATTR_CMN_RETURNED_ATTRS
            | libc::ATTR_CMN_NAME
            | libc::ATTR_CMN_DEVID
            | libc::ATTR_CMN_OBJTYPE
            // 没有修改时间就算不出 `age_days`，强力洗的年龄闸门会把所有谨慎项都跳过。
            | libc::ATTR_CMN_MODTIME
            | libc::ATTR_CMN_FILEID
            | libc::ATTR_CMN_FLAGS,
        volattr: 0,
        dirattr: 0,
        fileattr: libc::ATTR_FILE_LINKCOUNT | libc::ATTR_FILE_TOTALSIZE | libc::ATTR_FILE_ALLOCSIZE,
        forkattr: 0,
    }
}

/// 从缓冲区开头切出一条记录并解析，返回它和剩余的缓冲区。
///
/// 返回 `None` 表示布局不符合预期（长度越界、缺名字等），调用方按「读不完」处理。
pub(crate) fn split_first(buf: &[u8]) -> Option<(EntryRecord<'_>, &[u8])> {
    let len = usize::try_from(read_u32(buf, 0)?).ok()?;
    if len < RECORD_HEADER_LEN {
        return None;
    }
    let (record, rest) = buf.split_at_checked(len)?;
    Some((parse_record(record)?, rest))
}

/// 解析一条完整的记录（`record` 恰好是这条记录的全部字节）。
fn parse_record(record: &[u8]) -> Option<EntryRecord<'_>> {
    let common = read_u32(record, RETURNED_COMMON_OFFSET)?;
    let file = read_u32(record, RETURNED_FILE_OFFSET)?;
    let mut offset = RECORD_HEADER_LEN;

    let mut name: Option<&[u8]> = None;
    if common & libc::ATTR_CMN_NAME != 0 {
        name = Some(read_name(record, offset)?);
        offset += ATTR_REFERENCE_LEN;
    }

    let mut device = 0_u64;
    if common & libc::ATTR_CMN_DEVID != 0 {
        device = device_from_raw(read_i32(record, offset)?);
        offset += size_of::<i32>();
    }

    let mut kind = ObjectKind::Other;
    if common & libc::ATTR_CMN_OBJTYPE != 0 {
        kind = ObjectKind::from_vtype(read_u32(record, offset)?);
        offset += size_of::<u32>();
    }

    let mut modified_unix = None;
    if common & libc::ATTR_CMN_MODTIME != 0 {
        // 早于 epoch 或为 0 的时间戳当作「不知道」。
        modified_unix = u64::try_from(read_i64(record, offset)?)
            .ok()
            .filter(|seconds| *seconds > 0);
        offset += TIMESPEC_LEN;
    }

    let mut flags = 0_u32;
    if common & libc::ATTR_CMN_FLAGS != 0 {
        flags = read_u32(record, offset)?;
        offset += size_of::<u32>();
    }

    let mut file_id = 0_u64;
    if common & libc::ATTR_CMN_FILEID != 0 {
        file_id = read_u64(record, offset)?;
        offset += size_of::<u64>();
    }

    let mut link_count = 0_u32;
    if file & libc::ATTR_FILE_LINKCOUNT != 0 {
        link_count = read_u32(record, offset)?;
        offset += size_of::<u32>();
    }

    let mut total_size = 0_i64;
    if file & libc::ATTR_FILE_TOTALSIZE != 0 {
        total_size = read_i64(record, offset)?;
        offset += size_of::<i64>();
    }

    let mut alloc_size = 0_i64;
    if file & libc::ATTR_FILE_ALLOCSIZE != 0 {
        alloc_size = read_i64(record, offset)?;
    }

    Some(EntryRecord {
        name: name?,
        kind,
        device,
        file_id,
        link_count,
        total_size,
        alloc_size,
        is_dataless: flags & 0x4000_0000 != 0,
        is_hidden: flags & libc::UF_HIDDEN != 0,
        modified_unix,
    })
}

/// 读出 `reference_offset` 处的 `attrreference_t` 指向的条目名（去掉结尾的 NUL）。
fn read_name(record: &[u8], reference_offset: usize) -> Option<&[u8]> {
    let data_offset = isize::try_from(read_i32(record, reference_offset)?).ok()?;
    let length = usize::try_from(read_u32(record, reference_offset + size_of::<i32>())?).ok()?;
    if length == 0 {
        return None;
    }
    // 偏移相对 attrreference 自身，不是相对记录起点。
    let start = reference_offset.checked_add_signed(data_offset)?;
    let bytes = record.get(start..start.checked_add(length)?)?;
    Some(bytes.strip_suffix(b"\0").unwrap_or(bytes))
}

/// `dev_t`（`i32`）→ 与 `MetadataExt::dev` 相同的表示。
///
/// 标准库把 `st_dev` 按符号扩展成 `u64`；这里用同样的换算，
/// 条目的设备号才能和根目录的设备号直接比较。
fn device_from_raw(raw: i32) -> u64 {
    i64::from(raw).cast_unsigned()
}

fn read_bytes<const N: usize>(buf: &[u8], offset: usize) -> Option<[u8; N]> {
    buf.get(offset..offset.checked_add(N)?)?.try_into().ok()
}

fn read_u32(buf: &[u8], offset: usize) -> Option<u32> {
    read_bytes(buf, offset).map(u32::from_ne_bytes)
}

fn read_i32(buf: &[u8], offset: usize) -> Option<i32> {
    read_bytes(buf, offset).map(i32::from_ne_bytes)
}

fn read_u64(buf: &[u8], offset: usize) -> Option<u64> {
    read_bytes(buf, offset).map(u64::from_ne_bytes)
}

fn read_i64(buf: &[u8], offset: usize) -> Option<i64> {
    read_bytes(buf, offset).map(i64::from_ne_bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 按内核的排布手工拼一条记录：`file_attrs` 为 `None` 时模拟目录条目（没有文件属性）。
    fn encode_record(
        name: &[u8],
        vtype: u32,
        file_attrs: Option<(u32, i64, i64)>,
        flags: Option<u32>,
    ) -> Vec<u8> {
        let mut common = libc::ATTR_CMN_NAME
            | libc::ATTR_CMN_DEVID
            | libc::ATTR_CMN_OBJTYPE
            | libc::ATTR_CMN_MODTIME
            | libc::ATTR_CMN_FILEID;
        if flags.is_some() {
            common |= libc::ATTR_CMN_FLAGS;
        }
        let file = if file_attrs.is_some() {
            libc::ATTR_FILE_LINKCOUNT | libc::ATTR_FILE_TOTALSIZE | libc::ATTR_FILE_ALLOCSIZE
        } else {
            0
        };

        let mut body: Vec<u8> = Vec::new();
        // attribute_set_t：common / vol / dir / file / fork。
        for word in [common, 0, 0, file, 0] {
            body.extend_from_slice(&word.to_ne_bytes());
        }
        // 名字引用稍后回填：先占位，记下它在 body 里的位置。
        let reference_at = body.len();
        body.extend_from_slice(&[0_u8; ATTR_REFERENCE_LEN]);
        body.extend_from_slice(&7_i32.to_ne_bytes()); // devid
        body.extend_from_slice(&vtype.to_ne_bytes());
        body.extend_from_slice(&1_700_000_000_i64.to_ne_bytes()); // mtime 秒
        body.extend_from_slice(&0_i64.to_ne_bytes()); // mtime 纳秒
        if let Some(flags) = flags {
            body.extend_from_slice(&flags.to_ne_bytes());
        }
        body.extend_from_slice(&42_u64.to_ne_bytes()); // fileid
        if let Some((link_count, total_size, alloc_size)) = file_attrs {
            body.extend_from_slice(&link_count.to_ne_bytes());
            body.extend_from_slice(&total_size.to_ne_bytes());
            body.extend_from_slice(&alloc_size.to_ne_bytes());
        }
        let name_at = body.len();
        body.extend_from_slice(name);
        body.push(0);

        let data_offset = i32::try_from(name_at - reference_at).expect("偏移很小");
        let name_len = u32::try_from(name.len() + 1).expect("名字很短");
        body[reference_at..reference_at + 4].copy_from_slice(&data_offset.to_ne_bytes());
        body[reference_at + 4..reference_at + 8].copy_from_slice(&name_len.to_ne_bytes());

        let total_len = u32::try_from(body.len() + 4).expect("记录很短");
        let mut record = total_len.to_ne_bytes().to_vec();
        record.extend_from_slice(&body);
        record
    }

    #[test]
    fn file_record_yields_every_requested_attribute() {
        let buf = encode_record(
            b"blob.bin",
            VREG,
            Some((2, 4096, 8192)),
            Some(0x4000_0000 | libc::UF_HIDDEN),
        );
        let (entry, rest) = split_first(&buf).expect("合法记录必须能解析");

        assert!(rest.is_empty());
        assert_eq!(entry.name, b"blob.bin");
        assert_eq!(entry.kind, ObjectKind::Regular);
        assert_eq!(entry.device, 7);
        assert_eq!(entry.file_id, 42);
        assert_eq!(entry.link_count, 2);
        assert_eq!(entry.total_size, 4096);
        assert_eq!(entry.alloc_size, 8192);
        assert!(entry.is_dataless);
        assert!(entry.is_hidden);
        assert_eq!(entry.modified_unix, Some(1_700_000_000));
    }

    #[test]
    fn directory_record_has_no_file_attributes() {
        let buf = encode_record(b"sub", VDIR, None, Some(libc::UF_HIDDEN));
        let (entry, _) = split_first(&buf).expect("合法记录必须能解析");

        assert_eq!(entry.kind, ObjectKind::Directory);
        assert_eq!(entry.link_count, 0);
        assert_eq!(entry.total_size, 0);
        assert_eq!(entry.alloc_size, 0);
        assert!(entry.is_hidden);
        assert!(!entry.is_dataless);
    }

    #[test]
    fn records_are_consumed_one_at_a_time() {
        let mut buf = encode_record(b"first", VREG, Some((1, 10, 10)), None);
        buf.extend(encode_record(b"second", VLNK, Some((1, 20, 20)), None));

        let (first, rest) = split_first(&buf).expect("第一条");
        let (second, rest) = split_first(rest).expect("第二条");
        assert_eq!(first.name, b"first");
        assert_eq!(second.name, b"second");
        assert_eq!(second.kind, ObjectKind::Symlink);
        assert!(rest.is_empty());
    }

    #[test]
    fn malformed_records_are_rejected_instead_of_misread() {
        let valid = encode_record(b"blob.bin", VREG, Some((1, 10, 10)), None);

        // 声明的长度超出缓冲区。
        assert!(split_first(&valid[..valid.len() - 1]).is_none());
        // 声明的长度比记录头还短。
        let mut too_short = valid.clone();
        too_short[..4].copy_from_slice(&8_u32.to_ne_bytes());
        assert!(split_first(&too_short).is_none());
        // 缓冲区连长度字段都放不下。
        assert!(split_first(&[0_u8; 3]).is_none());
    }

    #[test]
    fn negative_device_ids_keep_the_std_representation() {
        // 与 `st_dev as u64` 的符号扩展一致。
        assert_eq!(device_from_raw(16_777_233), 16_777_233);
        assert_eq!(device_from_raw(-1), u64::MAX);
    }
}
