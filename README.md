# Rinse

> 卸载不是结束，冲净才算。
> Uninstalling isn't cleaning. Rinse is.

Rinse 是一个用 Rust 写的 macOS 清理工具。**M1 做的一件事：把「哪里占了空间、能回收多少」看清楚。**
只读扫描、计划可预览、全程不写盘——没有 `apply`，没有守护进程。命令行之外有一个只读的桌面端
（见 [apps/macos/](apps/macos/README.md)）。

M1 已完成。产品名、面板语义、11 个扫描目标、JSON schema 与实现一致，契约文档见 [docs/](docs/)；
写代码前先读 [docs/engineering-standards.md](docs/engineering-standards.md)。

## 为什么叫 Rinse

漂洗是洗衣机流程里唯一一个**不靠「删」**的动作：它用清水把残留冲走，衣物本身不动。
清理软件缺的正是这个动作——卸载只是把应用主体剪掉，`.plist`、`LaunchAgents`、`Application Support`、
`Saved Application State` 这些残留还挂在系统里。**卸载不是结束，冲净才算。**

产品的交互语义直接借用洗衣机面板，而不是再造一套「清理/加速/优化」的功能名词：

| 面板 | 动作 | M1 范围 |
|---|---|---|
| 快洗 | 日常缓存清理 | `--panel quick`（只碰 Cache/Log，阈值 1 MiB） |
| 标准洗 | 默认一键清理 + 看板 | `--panel standard`（Safe 全类型） |
| 强力洗 | 深度清理（旧版本、Xcode、大文件） | `--panel heavy`（标准洗全部 + 满 30 天未变动的 Caution 项；**Safe 项不受 30 天限制**，High 项不参与任何面板） |
| 轻柔洗 | 只碰确定安全项 | `--panel delicate`（只碰 Cache/Log；参与目标只有 user-caches、user-logs；逐项确认在 M2/M3） |
| 脱水 | 卸载残留（plist、LaunchAgents、Application Support） | 只有 `spin` 探测，不删除；写入在 M2 |
| 排水 | 释放内存 | 只有 `drain` 报告；macOS 无公开的系统级释放 API，M1 不执行释放 |
| 漂洗 | 清完 AI 复核一遍 | M2+（需要写路径与复核基础） |
| 智能投放 | AI 决定清多少、清哪里 | `rinse-ai::HeuristicPolicy` 规则：磁盘可用率（important-usage，含可清除）>50% 快洗 / <15% 强力洗 / 其余标准洗；内核内存压力为 `warning` / `critical` 时追加排水建议。不是模型，不执行动作 |
| 叮 | 完成音 | M3（SwiftUI 外壳） |

## 当前里程碑：M1（只读扫描闭环）

M1 的子命令，全部零写盘：

| 子命令 | 作用 | 会写盘吗 |
|---|---|---|
| `rinse status` | 磁盘空间、内存与 swap、完全磁盘访问（FDA）状态 | 否 |
| `rinse scan` | 按面板遍历目标表（11 个 id；`trash` 的 `panels` 为空，永不参与），产出 finding 与扫描统计 | 否 |
| `rinse plan` | scan + 面板裁定 + 嵌套去重 + operations 预览 | 否（只生成计划） |
| `rinse spin` | 读取 `.app` 的 `Info.plist`，列出 **8 类**残留位置（全部在 `$HOME` 内）的存在性与大小 | 否 |
| `rinse drain` | 内存与 swap 报告 | 否（不执行释放） |

M1 **明确没有**：`apply` 子命令、`Trash` 写入、配置持久化、`rinsed` 守护进程、任何 AI 模型调用
（`rinse-ai` 是规则，不是模型）。

## 快速开始

要求：macOS（本机为 macOS 27.2.1 / arm64）、Rust 1.97.1+（仓库 `rust-version = 1.97`，edition 2024）。
M1 不需要 Xcode 工程，也不需要 Swift 编译器。

```bash
# 一眼状态：磁盘 / 内存 / FDA（数值口径见 docs/report-schema.md §3）
cargo run -p rinse-cli -- status
cargo run -p rinse-cli -- status --json

# 扫描：--panel 省略等价 auto（HeuristicPolicy 选档）；--progress 每 200ms 向 stderr 打一行；
# --max-seconds N 是「整次扫描」总预算（到点收尾并置 partial）；--walker portable 用 walkdir 做对照
cargo run -p rinse-cli -- scan --panel quick --progress
cargo run -p rinse-cli -- scan --panel standard --walker portable --max-seconds 20 --json

# 计划：不可回收的每一项都会进 skipped 并带上原因；--json 输出 schema_version=2 的完整 Plan
# 注意：plan 固定 fast 遍历，不接收 --walker / --max-seconds
cargo run -p rinse-cli -- plan --panel heavy --json

# 卸载残留探测（只读：只查存在性和大小，不删除任何文件）
cargo run -p rinse-cli -- spin --bundle-id com.apple.Safari --json
cargo run -p rinse-cli -- spin --app /Applications/Xcode.app --json

# 内存/交换区报告（不执行释放）
cargo run -p rinse-cli -- drain
```

桌面端（原生窗口，数据同样来自 Rust 内核）：

```bash
scripts/build-macos-app.sh          # Rust 静态库 + SwiftUI + Rinse.app + ad-hoc 签名
open apps/macos/build/Rinse.app     # 见 apps/macos/README.md
```

构建与本地检查：

```bash
cargo build --release -p rinse-cli
./target/release/rinse status

scripts/dev.sh   # 格式、clippy、测试、依赖准入、规范检查；CI 跑的是同一组命令
```

退出码：`0` 成功；`2` 参数非法（clap，例如 `--panel urgent`）；其余错误 `1`（stderr 一行 `rinse: ...`）。
`--panel auto` 走 `rinse-ai::HeuristicPolicy` 并把 `dispatch.chosen_by` 记为 `"auto"`；显式面板记 `"user"`。

## 仓库结构

| 路径 | 内容 |
|---|---|
| [crates/rinse-core/](crates/rinse-core/) | 纯逻辑：数据模型、walker trait、允许域校验、扫描器、计划器、operations 映射、JSON 报告类型。`#![forbid(unsafe_code)]` |
| [crates/rinse-macos/](crates/rinse-macos/) | 平台层：`getattrlistbulk` 快遍历、walkdir 便携遍历、11 个扫描目标表、`statfs`/`host_statistics64` 状态、`.app` 解析、8 类残留候选（crate 内的 [README](crates/rinse-macos/README.md) 有属性区布局与实测表） |
| [crates/rinse-ai/](crates/rinse-ai/) | 面板裁定：`DispatchPolicy` 规则（磁盘可用率、内核内存压力 → 面板/阈值/理由），不执行动作 |
| [crates/rinse-engine/](crates/rinse-engine/) | 用例层：把平台采集、选档规则与核心逻辑串成完整用例；命令行与 C ABI 共用，行为只有一份实现 |
| [crates/rinse-ffi/](crates/rinse-ffi/) | C ABI（ABI 2）：`rinse_abi_version` / `rinse_scan_json` / `rinse_status_json` / `rinse_sample_json` / `rinse_string_free`，给桌面端用；头文件由 cbindgen 生成 |
| [crates/rinse-cli/](crates/rinse-cli/) | 二进制 `rinse`：五个子命令、中文人类输出、英文键 JSON |
| [crates/rinse-testkit/](crates/rinse-testkit/) | 测试夹具：在临时目录里搭一个假的 `$HOME` |
| [apps/macos/](apps/macos/README.md) | **已可运行**的 SwiftUI 桌面端（看板 + 面板选档 + 只读结果表），`scripts/build-macos-app.sh` 直接出 `.app` |
| [docs/](docs/) | 架构、安全模型、扫描目标、JSON 契约、路线图、命名会话存档 |
| [design/icon-spec.md](design/icon-spec.md) | 图标规格（A 纸 / B 墨），M3 交付 |
| [scripts/dev.sh](scripts/dev.sh) | 本地检查：格式、clippy、测试、依赖准入、规范检查 |
| [scripts/check-standards.sh](scripts/check-standards.sh) | 编译器管不到的规范项：文件规模、只读、分层、头文件一致性、Swift 格式 |
| [scripts/gen-ffi-header.sh](scripts/gen-ffi-header.sh) | 从 Rust 源码生成 `rinse.h` |
| [scripts/measure-scan.sh](scripts/measure-scan.sh) | 计时跑 `scan`，打印耗时与字节数（性能回归用） |
| [.github/workflows/ci.yml](.github/workflows/ci.yml) | macOS CI：`scripts/dev.sh` 的各项 + 构建桌面端 |

根 `Cargo.toml` 是 workspace 清单，`members = ["crates/*"]`，所有 crate 继承 `publish = false`：
crates.io 上的 `rinse` 已被占用，且本项目是闭源应用，不走 crate 发布。

## 安全性摘要（完整版见 [docs/safety-model.md](docs/safety-model.md)）

- **只在 `$HOME` 内动作**：运行时判定只有一条——路径必须落在 `$HOME` 下；`$HOME` 自身还要通过
  `is_sane_home`（拒绝 `/`、`/System`、`/Library` 等危险根）。13 项禁止根清单只用于拒绝危险 home 与
  静态断言，**不在运行时逐条比对路径**（否则 `/var/folders/...` 下的测试 fixture 会被整片判死）。
- **M1 零写盘**：没有任何删除、移动、`Trash` 写入代码路径（`crates/*/src` 里没有写文件 API）。
  `executor::operations()` 只做纯映射，不碰 IO。
- **不跟随符号链接**：`getattrlistbulk` 读到 `VLNK` 直接跳过；walkdir 实现同样关闭跟随。
- **硬链接去重**：`nlink > 1` 时按 `(devid, fileid)` 去重，同一份数据只计一次。
- **跨设备停止**：子项 `devid` 与根不一致时不再下降，避免把外接盘/网络卷卷进来。
- **不 sudo、不提升权限**：无 `setuid`、无 `launchd` 提权、无 `authorization` 调用。
- **高风险项默认不动**：`~/.Trash` 标为 `High` 且不参与任何面板（M1 永不扫描）；`Caution` 项只有强力洗且
  ≥30 天未变动才纳入；**年龄闸门只作用于 Caution 及以上**，保证 quick ⊆ standard ⊆ heavy。
- **读不到就说读不到**：无完全磁盘访问时 `~/Library/Mail` 不可读，`status.full_disk_access` 记 `denied`，
  扫描记入 `unreadable_dirs` 并写 `warnings`（本机 quick 实测 11 个目录不可读）；`--max-seconds` 用完置
  `partial = true`。只要有目录读不到或扫描提前收尾，人类输出与界面都把可回收空间写成「至少约」。

## 性能

本机实测（2026-11-20，macOS 27.2.1 / arm64）：

| 场景 | 结果 |
|---|---|
| `~/Library/Caches`，fast | **5.06 s** / 647,409 文件 / 31.4 GB |
| `~/Library/Caches`，portable | 13.5 s / 647,410 文件 / 31.4 GB（差 1 个文件来自活目录漂移） |
| `scan --panel quick`，fast（release） | **5.6 s** / 1,051,706 文件 / 195 findings / 87 入选 / 38.7 GB 可回收（复跑 11.2 s，机器负载浮动） |
| `scan --panel quick`，portable | 28.7 s，文件数与字节数与 fast 一致 |
| `/Applications`（正确性对照，只读） | 两 walker 完全一致：293,473 文件 / 60,681 目录 / 35,642,062,292 B；fast 1,587 ms vs portable 8,850 ms（≈5.6×） |
| `du -sh ~/Library/Caches` | **25 s 未完成**（对照用的旧事实，保留） |

这就是 M1 不用「readdir + 每项 lstat」的原因：`getattrlistbulk(2)` 一次调用批量取回一批条目的
name/type/size/linkcount/mtime，配合 rayon 按子目录并行下探。工程预算（目标 ≤25 s / 硬上限 60 s）
已达成：release 下整次快洗扫描 5.6 s 量级，`~/Library/Caches` 单目标 5.06 s。

`--max-seconds N` 是**整次扫描总预算**（不是每个目标各 N 秒）：`scanner::scan` 按已用时间给后续目标递减
分配剩余额度，用尽即停止、置 `partial = true`，并写一条「时间预算 Ns 已用尽：剩余目标未扫描」warning。
实测 `--walker portable --max-seconds 20` 在 22.1 s 收尾、只扫完 1 个目标、`partial = true`。
测量脚本见 [scripts/measure-scan.sh](scripts/measure-scan.sh)：它先构建 release 二进制再对二进制计时，
不把编译时间算进去。

## 文档索引

| 文档 | 内容 |
|---|---|
| [docs/engineering-standards.md](docs/engineering-standards.md) | 工程规范：分层、规模、复用、三方库、命名、注释，以及每条由谁把关 |
| [docs/dependencies.md](docs/dependencies.md) | 在用的三方库，以及每处自研的评估记录 |
| [docs/architecture.md](docs/architecture.md) | crate 依赖图、Scan→Plan→Execute 数据流、walker 抽象、`getattrlistbulk` 实测属性布局、性能预算与实测、FFI 边界 |
| [docs/safety-model.md](docs/safety-model.md) | 允许域、符号链接/硬链接/跨设备规则、风险分级、FDA 降级、禁止路径 |
| [docs/scan-targets.md](docs/scan-targets.md) | 11 个扫描目标的 id/路径/kind/risk/面板，以及明确不碰的路径 |
| [docs/report-schema.md](docs/report-schema.md) | status / plan / uninstall / memory 四份 JSON 契约与 `schema_version=2` 兼容承诺 |
| [docs/roadmap.md](docs/roadmap.md) | M1→M4 范围、退出条件、已定决策（分发、签名、架构、发布） |
| [docs/session-naming-transcript.md](docs/session-naming-transcript.md) | 命名阶段完整会话存档（Rinse 定案原始记录，只读） |

## 路线图

| 里程碑 | 范围 |
|---|---|
| **M1（2026-11-20 完成）** | 只读扫描闭环：`status` / `scan` / `plan` / `spin` / `drain`，JSON 契约 v2（系统读数改口径），零写盘 |
| M2 | `rinsed` 守护进程、写路径（`Trash` 移动）、journal 与回滚、`apply`、配置持久化、AI 复核 |
| M3（已部分交付） | SwiftUI 桌面端已可运行（看板 / 选档 / 扫描结果 / 三态），待办：图标、「叮」完成音、FDA 引导页 |
| M4 | Developer ID 签名与公证、Sparkle 更新、通用二进制（arm64 + x86_64） |

已定决策：不进入 Mac App Store（App Sandbox 与「扫描其他应用缓存」直接冲突）；当前机器**无代码签名证书**
（`security find-identity -v -p codesigning` 返回 0 个有效身份）；M1 只构建 aarch64；全部 crate `publish = false`。
细节与理由见 [docs/roadmap.md](docs/roadmap.md)。

## 事实基线

本文档中的所有系统数字来自 2026-11-20 在本机的实测：macOS 27.2.1 / arm64 / Rust 1.97.1 /
Swift 6.4.2 / Xcode 27.2；无代码签名证书（`security find-identity -v -p codesigning` 返回 0 valid identities）；
无完全磁盘访问（`~/Library/Mail` 读取为 `Operation not permitted`，`status.full_disk_access = "denied"`）。

实现侧的口径（源码核对，不是估算）：

- **单位**：JSON 里一律原始字节（`*_bytes`，`u64`）；**显示层统一十进制 GB / MB / KB（1 GB = 10^9 B）**，
  与 Finder、活动监视器、系统设置的显示一致。GiB 只用于内部换算说明，同一界面不许混用：
  本机总容量 `994,610,155,520 B = 994.6 GB = 926.3 GiB`。
- **磁盘**：`statfs("/")` 给 `total_bytes = f_blocks * f_bsize` 与 `available_bytes = f_bavail * f_bsize`；
  CoreFoundation 的 `volumeAvailableCapacityForImportantUsage` 给 `important_available_bytes`（含可清除空间）。
  两者之差就是「其中可清除」。实测（16:50）`total = 994,610,155,520 B（994.6 GB）`、
  `available = 601,222,766,592 B（601.2 GB）`、`important = 607,769,150,172 B（607.8 GB）`，
  即**可清除 `6,546,383,580 B`（6.5 GB）**；已用 `386,840,977,348 B（386.8 GB，38.9%）`。
- **内存**：已用 = App + 联动 + 被压缩（活动监视器口径），四个量都由 `host_statistics64` 的页计数换算：
  `App = (internal_page_count − purgeable_count) × page`、`联动 = wire_count × page`、
  `被压缩 = compressor_page_count × page`、`文件缓存 = external_page_count × page`（不计入已用）。
  本机内存 34.4 GB（32 GiB）、page size 16384；实测一次 App 18,395,660,288 B（18.4 GB）/
  联动 3,972,562,944 B（4.0 GB）/ 被压缩 3,188,998,144 B（3.2 GB）/
  文件缓存 6,644,137,984 B（6.6 GB）。
  `/usr/bin/memory_pressure -Q` 报的空闲百分比是另一个口径，**不是** `status` 的取值来源。
- **CPU**：`host_statistics(HOST_CPU_LOAD_INFO)` 的累计 tick 差分（`kern.cp_time` 在 macOS 27 已不存在），
  100 Hz/核，窗口最少 500 ms，四态之和恒为 100%。未采样时 `cpu` 为 `null`，不是 0%。
  FFI 的 `rinse_sample_json` 首次调用 `cpu: null`，之后按调用间隔差分（ABI 2）。
- **swap**：`sysctlbyname("vm.swapusage")` 返回二进制 `xsw_usage` 结构体（不是 `sysctl(8)` 的文本）。
  macOS 的 swap 总量是**动态增长**的（本机实测 5.4 GB / 5.0 GiB，可随负载变化），
  因此 `status` 只报字节、不报百分比。
- **压力**：直接取内核等级 `kern.memorystatus_vm_pressure_level`（`1` 正常 / `2` 偏高 / `4` 危急，
  读不到 → `unknown`），**不再**由空闲率或 swap 使用率推导；macOS 不提供压力百分比。
- `/usr/sbin/purge` **存在**，但非 root 调用返回 `Unable to purge disk buffers: Operation not permitted`，
  因此 `drain` 不做系统级强制释放。
- 代码字段以 `crates/` 内实际源码为准。