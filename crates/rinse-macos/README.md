# rinse-macos

Rinse 的 macOS 平台层：**路径解析、M1 目标表、两套目录遍历、系统状态采集、应用包元数据、卸载残留探测**。

这一层是唯一允许出现 `unsafe` 的地方（`getattrlistbulk` / `statfs` / `host_statistics64` / `sysctlbyname`），
所有 `unsafe` 块都带 `// SAFETY:` 注释；`rinse-core` 保持 `#![forbid(unsafe_code)]`。
**本 crate 只读**：没有任何删除、改名或写用户文件的代码路径。

## 公开 API

```rust
// 路径
rinse_macos::paths::home() -> PathBuf                     // RINSE_HOME > $HOME > /
rinse_macos::paths::library_subpath(&home, "Caches")      // home/Library/Caches

// 目标表（11 个 id；pkg-manager-caches 展开 3 条、app-support-caches 按实际目录展开 N 条）
rinse_macos::targets::targets_for(&home) -> Vec<TargetSpec>

// 遍历（都实现 rinse_core::Walker）
rinse_macos::fast_walk::FastWalker::new(progress: bool)   // getattrlistbulk + rayon
rinse_macos::fast_walk::FastWalker::default()             // progress = false
rinse_macos::portable_walk::PortableWalker::default()     // walkdir 参考实现（oracle）

// 状态（v2 口径：CPU tick 差分 / 内存四分解 / 磁盘双可用量）
rinse_macos::stats::status_for(&home) -> Result<StatusReport, PlatformError>       // 瞬时，cpu = None
rinse_macos::stats::status_with_cpu(&home, window) -> Result<StatusReport, _>      // 阻塞采样，最少 500 ms
rinse_macos::stats::memory_report() -> Result<MemoryReport, PlatformError>

// CPU 原始计数与增量采样器（供 1 Hz 轮询用）
rinse_macos::cpu::cpu_ticks() -> Result<CpuTicks, PlatformError>
rinse_macos::cpu::cpu_snapshot(window) -> Result<CpuStat, PlatformError>
rinse_macos::cpu::CpuSampler::new(window).sample() -> Result<Option<CpuStat>, _>  // 首次返回 None

// 卷容量（CoreFoundation important-usage，含可清除空间）
rinse_macos::volume::important_available_bytes(path) -> Option<u64>

// 应用包 / 卸载残留
rinse_macos::bundles::bundle_info(&app) -> Result<BundleInfo, PlatformError>
rinse_macos::uninstall::residue_candidates(bundle_id, &home) -> Vec<UninstallCandidate>
rinse_macos::uninstall::uninstall_report_for_id(bundle_id, &home) -> UninstallReport
rinse_macos::uninstall::uninstall_report_for_app(&app, &home) -> Result<UninstallReport, PlatformError>

// 错误
rinse_macos::PlatformError { Io / NotABundle / Plist / Other }
```

顶层也 re-export 了 `home` / `targets_for` / `FastWalker` / `PortableWalker` / `status_for` /
`status_with_cpu` / `CpuSampler` / `cpu_snapshot` / `cpu_ticks` / `memory_report` / `BundleInfo` /
`bundle_info` / `residue_candidates` / `uninstall_report_for_*`。

## 读数对账

```bash
cargo run -q -p rinse-macos --example system-stats   # 人读版：每个数字 + 机器可读键值行
python3 scripts/verify-system-stats.py               # 自动对账 vm_stat / df / diskutil（超差退出码非 0）
```

口径、实测差值与容差见 `docs/phase1-stats-verification.md`。

## 目录结构

| 文件 | 职责 |
|---|---|
| `paths.rs` | `home()`（`RINSE_HOME` 优先）、`library_subpath()` |
| `targets.rs` | 11 个 M1 目标（id / 路径 / `EntryKind` / `Risk` / 面板），不存在的路径不报错 |
| `fast_walk.rs` | `open` + `getattrlistbulk(2)` + rayon，逐字节解析属性区 |
| `portable_walk.rs` | `walkdir` 参考实现，语义与快实现逐条对齐 |
| `walk_common.rs` | 两个 walker 共享的聚合结构、时间口径、warnings 上限 |
| `stats.rs` | `statfs` + CoreFoundation 可用量 / `host_statistics64` 四分解 / 内核压力等级 / `sysctl vm.swapusage` / FDA 探测 |
| `cpu.rs` | `host_statistics(HOST_CPU_LOAD_INFO)` tick 差分（`kern.cp_time` 在 macOS 27 已不存在） |
| `volume.rs` | CoreFoundation 的 `volumeAvailableCapacityForImportantUsage`（带 autorelease pool） |
| `bundles.rs` | 读 `Contents/Info.plist` 的 `CFBundleIdentifier` / 名字 / 版本 |
| `uninstall.rs` | 按 bundle id 在 `$HOME` 内 8 类位置做精确名字匹配（只读） |

## walker 语义（两个实现必须一致）

1. 不跟随符号链接：`VLNK` 条目跳过，不计 `files` / `bytes`；
2. `nlink > 1` 的文件按 `(devid, fileid)`（portable 用 `(dev, inode)`）去重，只计一次；
3. 子项目 `devid` 与根不同即停止下降（外接盘、网络卷、磁盘镜像不进统计）；
4. `max_seconds` 到点停止提交新目录，已完成部分照常返回，`partial = true`（CLI/FFI 会展示给用户）。
   注意 `rinse scan --max-seconds` 是**整次扫描的总预算**，由 core 在目标之间递减分配；
   每个 walker 每次 `walk` 收到的只是「本次目标剩余额度」；
5. 不可读目录记入 `unreadable_dirs`，最多 20 条明细进 `warnings`，其余汇总成一行；
6. `children` 按路径排序后返回，保证同样输入产出同样 JSON；根层 `children` 的 `bytes` 之和等于总量；
7. `max_depth` 与 `walkdir::WalkDir::max_depth` 对齐：根是深度 0，`max_depth = 0` 只返回根。

## 快遍历：`getattrlistbulk` 的属性区（实测逐字节验证）

任务卡里的布局描述与内核实际行为有四处出入，实现以本机实测为准（`macOS`，2026-11-20），
每一处都在 `fast_walk.rs` 顶部文档里写明了：

1. **`ATTR_CMN_RETURNED_ATTRS` 是必需的**。不请求它内核直接返回 `EINVAL`（`errno 22`），
   因此 attrlist 实际是 `RETURNED_ATTRS | NAME | DEVID | OBJTYPE | MODTIME | FILEID`；
   请求后内核总是把 `attribute_set_t` 放在第一个属性（20 字节）。
2. **文件属性顺序是 `ATTR_FILE_LINKCOUNT`（`u32`）在前、`ATTR_FILE_TOTALSIZE`（`i64`）在后**
   （按属性位序），不是任务卡写的先 TOTALSIZE。
3. **`attrreference_t.attr_dataoffset` 相对该 attrreference 自身**，不是相对记录起点。
4. **额外请求了 `ATTR_CMN_MODTIME`**（`timespec`，16 字节）。没有它 `oldest_unix` / `newest_unix`
   永远为 `None`，core 的 `age_days` 就是 `null`，强力洗的 30 天闸门会把所有真实候选跳过。

其余与任务卡一致：所有属性 4 字节对齐（含 64 位类型），记录以 `u32` 长度开头且长度包含自身，
64 KiB 缓冲区循环直到返回 0，`FSOPT_NOFOLLOW` 不跟随符号链接。

## 状态采集口径

- **磁盘**：`statfs("/")`，`total = f_blocks * f_bsize`，`free = f_bavail * f_bsize`
  （普通用户可用块，不含 root 保留，因此 `free <= total` 恒成立）；`volume` 填挂载点 `/`。
- **内存可用率**：`host_statistics64(HOST_VM_INFO64)` 的
  `(free + inactive + speculative) / (hw.memsize / sysconf(_SC_PAGESIZE))`。
  `inactive` 可被内核立即回收、`speculative` 是预读缓存，二者计入更贴近真实可用；
  `wired` / `active` / `compressor` 不算，因此这个百分比偏保守。
- **swap**：`sysctlbyname("vm.swapusage")` 返回的是**二进制 `xsw_usage` 结构体**（本机 32 字节），
  不是字符串；`sysctl(8)` 里的 `total = 9216.00M ...` 是它的格式化展示。实现直接读结构体。
- **内存压力**：由 `MemoryStat::new` 按空闲率与 swap 使用率推导（core 的契约，不在本 crate 重复实现）。
- **FDA**：用 `read_dir(~/Library/Mail)` 判断——能列出 → `Granted`，权限错误 → `Denied`，
  目录不存在则看 `~/Library/Safari`，两者都不存在 → `Unknown`。用 `read_dir` 而不是 `exists()`，
  因为后者会把 `EPERM` 也吞成 `false`。

## 卸载残留

**M1 的残留候选全部在 `$HOME` 之内**。系统域 `/Library/LaunchAgents`、`/Library/LaunchDaemons`
需要管理员权限、属于系统域，M2+ 才处理，这里刻意不产出候选——保证「Rinse 报告的每一条路径都在
`$HOME` 下」这条不变量在 `spin` 上也不破例。

`$HOME` 内 8 类位置：`~/Library/LaunchAgents`、`Application Support`、`Preferences`、`Caches`、
`Containers`、`Group Containers`、`Saved Application State`、`Logs`。
匹配规则是字面量相等（不做模糊/前缀/通配）：`id`、`<id>.plist`、`<id>.savedState`、`group.<id>`。
目录用 `FastWalker` 算字节，文件用 metadata；**只读，绝不删除**。

没有完全磁盘访问（FDA）时，候选目录能 `stat` 到却读不了内容，walker 只能给 0 字节。
报告不会把这种 0 当成“空”：`uninstall_report_for_id` / `uninstall_report_for_app` 在
「扫描中出现不可读目录」或「FDA 状态不是 Granted」时，会往 `report.notes` 追加一条
「标注 0 B 的候选项可能只是读不到大小，不代表为空」的说明（不改 `UninstallCandidate` 字段）。

## 目标表

| id | 路径 | kind | risk | 面板 |
|---|---|---|---|---|
| `user-caches` | `~/Library/Caches` | Cache | Safe | quick / standard / heavy / delicate |
| `app-support-caches` | `~/Library/Application Support` 下名为 `Cache`/`Caches` 的一级子目录（每条子目录一条 spec） | Cache | Safe | standard / heavy |
| `user-logs` | `~/Library/Logs` | Log | Safe | quick / standard / heavy / delicate |
| `saved-state` | `~/Library/Saved Application State` | SavedState | Caution | standard / heavy |
| `xcode-derived` | `~/Library/Developer/Xcode/DerivedData` | DerivedData | Safe | standard / heavy |
| `xcode-archives` | `~/Library/Developer/Xcode/Archives` | Archive | Caution | heavy |
| `ios-device-support` | `~/Library/Developer/Xcode/iOS DeviceSupport` | DeviceSupport | Caution | heavy |
| `simulator-caches` | `~/Library/Developer/CoreSimulator/Caches` | Cache | Caution | standard / heavy |
| `homebrew-cache` | `~/Library/Caches/Homebrew` | Cache | Safe | quick / standard / heavy |
| `pkg-manager-caches` | `~/.cargo/registry/cache`、`~/.npm/_cacache`、`~/Library/pnpm/store`（3 条 spec） | Cache | Safe | quick / standard / heavy |
| `trash` | `~/.Trash` | Trash | High | **空**（M1 永不扫描） |

## 测试

```bash
mkdir -p /tmp/rinse-cargo /tmp/rinse-target-t2
export CARGO_HOME=/tmp/rinse-cargo CARGO_TARGET_DIR=/tmp/rinse-target-t2

cargo clippy -p rinse-macos --all-targets -- -D warnings
cargo fmt -p rinse-macos
cargo test -p rinse-macos
```

`cargo test -p rinse-macos`：**16 个测试全绿**（3 个单元测试 + 13 个集成测试），覆盖：

- 快/慢 walker 在含嵌套目录、空目录、符号链接、硬链接的 fixture 上 `files` / `dirs` / `bytes` /
  修改时间 / `children` 路径集合完全一致；
- 符号链接（文件与目录）不跟随；硬链接三个名字只计一次；
- 根不存在返回空 `WalkSummary` 而不是错误；`max_depth` 四档与 walkdir 语义一致；
  `max_seconds = 0` 两个实现都 `partial = true` 且快速返回；
- 目标表护栏（`scope::is_sane_home` + 每条路径 `starts_with(home)` + `ensure_under_home`）、
  11 个 id、面板归属、trash 空面板、pkg-manager 三条 spec、app-support 按目录展开；
- `Info.plist` 成功解析、缺 plist / 缺 `CFBundleIdentifier` / 坏 plist 三种失败；
- 残留候选 8 类精确命中、近似名字不命中、候选全在 `$HOME` 内、`total_bytes` 汇总；
- `status` / `memory_report` 数值合法性（`total > 0`、`free <= total`、百分比在 0–100）
  与「不执行释放」的诚实 notes。

## 实测性能（`examples/timing.rs`）

运行：

```bash
CARGO_HOME=/tmp/rinse-cargo CARGO_TARGET_DIR=/tmp/rinse-target-t2 \
  cargo run -p rinse-macos --release --example timing
```

本机（Apple Silicon，macOS 26，2026-11-20）实测：

| 目标 | walker | files | dirs | bytes | elapsed_ms |
|---|---|---|---|---|---|
| `~/Library/Caches` | fast | 647,409 | 21,655 | 31,415,869,207（≈29.26 GiB） | **5,062** |
| `~/Library/Caches` | portable | 647,410 | 21,655 | 31,415,787,718（≈29.26 GiB） | 13,510 |

- 快实现约 **5.0–5.1 s** 走完 64.7 万文件 / 3.14 × 10¹⁰ 字节；`du -sh ~/Library/Caches`
  在 25 s 时仍未完成——**目标 ≤ 25 s 已达成**（约 5 倍于 `du` 的未完成耗时）。
- `~/Library/Caches` 是**活目录**：两次连续测量之间系统/应用仍在写缓存，文件数会有 ±几十的漂移
  （上表两次 walk 相差 1 个文件/81 KB 就是这样来的），因此这个目标只用来量耗时；
- **正确性对照用只读目录**：`/Applications`（293,473 files / 60,681 dirs / 35,642,062,292 bytes）
  上两个 walker 的 `files` / `dirs` / `bytes` **完全一致**；快速 1,587 ms vs portable 8,850 ms（≈5.6×）。
- 整次 `scan --panel quick`（全部目标、1,051,669 文件、36.9 GiB）：fast **5.6 s**，
  `--walker portable` 28.7 s，两者文件数与字节数一致（Lead 复核时实测）。
- 时间预算：`--walker portable --max-seconds 20` 整次扫描 22.1 s 收尾、`partial = true`。

参照：`du -sh ~/Library/Caches` 在本机 25 s 未完成（约 57.9 万文件）；M1 目标是在同一目录树上
**≤ 25 s** 完成快扫。

## 与任务卡/ `docs/` 的已知偏差

| 偏差 | 原因 | 影响 |
|---|---|---|
| attrlist 增加 `ATTR_CMN_RETURNED_ATTRS` | 内核强制要求，否则 `EINVAL` | 每条记录多 20 字节，可忽略 |
| 文件属性按 LINKCOUNT → TOTALSIZE 解析 | 内核实际排布 | 无（正确性修复） |
| attrreference 偏移相对自身解析 | 内核实际语义 | 无（正确性修复） |
| 增加 `ATTR_CMN_MODTIME` | 否则 `age_days` 恒为 null，强力洗 30 天闸门失效 | 每条记录多 16 字节属性 |
| `vm.swapusage` 按 `xsw_usage` 结构体解析 | sysctl 实际返回二进制结构体，不是字符串 | 无（更稳） |
| 移除 `/Library/LaunchAgents`、`/Library/LaunchDaemons` 两条残留候选 | Lead 定：M1 所有报告路径必须在 `$HOME` 内 | 系统域启动项 M2+ 才报告 |
| `user-logs` 面板改为四档全参与 | Lead 修订：Delicate 的 `[Cache, Log]` 过滤需要 Log 目标参与 Delicate | 轻柔洗会覆盖 `~/Library/Logs` |
| 残留分类数 8（`launch_agent` / `application_support` / `preferences` / `caches` / `containers` / `group_containers` / `saved_state` / `logs`） | 移除系统域 pair 后从 9 类变 8 类 | docs 由 T4 统一更新 |
