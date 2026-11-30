# Rinse

Rinse 是一个用 Rust 写的 macOS 清理工具：先把「哪里占了空间、能回收多少」看清楚，再谈删。
当前里程碑 M1 只做只读扫描——计划可预览，全程不写盘，没有 `apply`，也没有删除。

Rinse is a macOS cleanup tool written in Rust. The current milestone (M1) is a read-only
scanner: it reports what occupies disk space and what could be reclaimed, and writes nothing
at all. No apply, no deletion, no daemon, no telemetry.

[![CI](https://github.com/leorunloop/rinse/actions/workflows/ci.yml/badge.svg)](https://github.com/leorunloop/rinse/actions/workflows/ci.yml)

## 为什么叫 Rinse

漂洗是洗衣机流程里唯一不靠「删」的动作：用清水把残留冲走，衣物本身不动。
清理软件缺的正是这个动作——卸载只是把应用主体剪掉，`.plist`、`LaunchAgents`、
`Application Support`、`Saved Application State` 这些残留还挂在系统里。
面板语义因此直接借用洗衣机（快洗 / 标准洗 / 强力洗 / 轻柔洗 / 脱水 / 排水），
而不是再造一套「清理 / 加速 / 优化」。卸载不是结束，冲净才算。

## 当前状态

**M1 已完成：只读扫描闭环。** 五个子命令全部只读，仓库里没有任何删除、移动或写入
`Trash` 的代码路径。明确没有做的事：

- 没有 `apply` 子命令，也没有删除或移动文件的实现；
- 没有 `Trash` 写入、没有配置持久化、没有常驻进程；
- 没有 AI 模型调用——`rinse-ai` 是确定性规则，不是模型；
- 没有代码签名与公证：桌面端目前是 ad-hoc 签名，只保证本机运行。

## 快速开始

要求 macOS 与 Rust 1.97 及以上（edition 2024）。命令行只依赖 Rust 工具链；
桌面端额外需要 Swift 6 工具链（Xcode 16 及以上）。

```bash
# 磁盘 / 内存 / swap 与完全磁盘访问（FDA）状态
cargo run -p rinse-cli -- status --json

# 按面板只读扫描：--panel 省略等价 auto，由规则按磁盘与内存状态选档
cargo run -p rinse-cli -- scan --panel quick --progress
cargo run -p rinse-cli -- scan --panel standard --json

# 扫描 + 面板裁定 + 嵌套去重，预览将会执行的操作（预览而已，不执行）
cargo run -p rinse-cli -- plan --panel heavy --json

# 卸载残留探测：只查存在性与大小；内存与 swap 只报告不释放
cargo run -p rinse-cli -- spin --bundle-id com.apple.Safari --json
cargo run -p rinse-cli -- drain
```

退出码：`0` 成功，`2` 参数非法（由 clap 给出），其余错误为 `1` 并在 stderr 打一行
`rinse: ...`。`--json` 输出英文键，人类输出为中文。

## 桌面端

`apps/macos/` 是一个 SwiftPM 包（没有 `.xcodeproj`），界面用 SwiftUI。数据全部来自
Rust 内核，Swift 侧不重复实现任何扫描或判断逻辑；内核以静态库链接进 `.app`，
跨语言只传 UTF-8 JSON。

```bash
scripts/build-macos-app.sh          # Rust 静态库 + SwiftPM + Rinse.app（ad-hoc 签名）
open apps/macos/build/Rinse.app
scripts/test-macos-app.sh           # 先构建 debug 静态库，再 swift test
```

详见 [apps/macos/README.md](apps/macos/README.md)。

## 架构

| Crate / 目录 | 职责 |
|---|---|
| [crates/rinse-core/](crates/rinse-core/) | 纯逻辑：数据模型、walker trait、允许域校验、扫描器、计划器、JSON 报告类型 |
| [crates/rinse-macos/](crates/rinse-macos/) | 平台层：`getattrlistbulk` 快遍历、walkdir 对照遍历、目标表、系统状态采集、`.app` 解析 |
| [crates/rinse-ai/](crates/rinse-ai/) | 面板裁定：按磁盘可用率与内核内存压力选档并给出理由，不执行动作 |
| [crates/rinse-engine/](crates/rinse-engine/) | 用例层：把平台采集、选档规则与核心逻辑串成完整用例，CLI 与 C ABI 共用 |
| [crates/rinse-ffi/](crates/rinse-ffi/) | C ABI：跨语言只传 JSON 字符串，头文件由 cbindgen 生成 |
| [crates/rinse-cli/](crates/rinse-cli/) | 二进制 `rinse`：五个子命令 |
| [crates/rinse-testkit/](crates/rinse-testkit/) | 测试夹具：在临时目录里搭一个假的 `$HOME` |
| [apps/macos/](apps/macos/README.md) | SwiftUI 桌面端：看板读数、面板选档、只读结果表 |

`rinse-core` 是 `#![forbid(unsafe_code)]`；`unsafe` 只出现在系统调用边界，且每处都带
`// SAFETY:` 说明。

## 安全模型

- **只在 `$HOME` 内动作**：运行时判定只有一条，路径必须落在 `$HOME` 下，`$HOME` 自身还要
  通过危险根校验（拒绝 `/`、`/System`、`/Library` 等）。
- **零写盘**：源码里没有写文件的代码路径，operations 只做纯映射，不碰 IO。
- **不跟随符号链接**：遍历时读到符号链接直接跳过，不计入文件数与字节数。
- **硬链接去重**：`nlink > 1` 时按 `(devid, fileid)` 去重，同一份数据只计一次。
- **跨设备停止**：子项设备号与扫描根不一致时不再下降，外接盘与网络卷不进统计。
- **不 sudo、不提升权限**：没有 `setuid`，没有 `launchd` 提权，没有 `authorization` 调用。
- **高风险项默认不动**：`~/.Trash` 标为高风险且不参与任何面板；谨慎项只有强力洗且满 30 天
  未变动才纳入，年龄门槛不作用于安全项。
- **读不到就说读不到**：无完全磁盘访问时不把读不到的目录当成空，可回收空间写成「至少约」，
  时间预算用尽则标记 `partial`。

## 性能

快路径用 `getattrlistbulk(2)` 批量取回目录项，配合 rayon 按子目录并行下探，替代
「readdir + 每项 lstat」。工程预算（目标 ≤25 s / 硬上限 60 s）已达成。`--max-seconds N`
是整次扫描的总预算，不是每个目标各 N 秒；测量脚本
[scripts/measure-scan.sh](scripts/measure-scan.sh) 先构建 release 二进制再计时。
本机（Apple Silicon）实测：

| 场景 | 结果 |
|---|---|
| `~/Library/Caches`，fast | 5.06 s / 647,409 文件 / 31.4 GB |
| `scan --panel quick`，fast（release） | 5.6 s / 1,051,706 文件 / 38.7 GB 可回收 |
| 同一棵 `/Applications` 树 | fast 1,587 ms vs portable 8,850 ms（≈5.6×），结果完全一致 |

## 开发

```bash
scripts/dev.sh   # 格式、clippy、测试、依赖准入、规范检查、桌面端测试与打包
```

CI 在 macOS runner 上跑同一组命令：`cargo fmt --all -- --check`、
`cargo clippy --workspace --all-targets -- -D warnings`、`cargo test --workspace`、
`cargo deny check`、[scripts/check-standards.sh](scripts/check-standards.sh)、
[scripts/test-macos-app.sh](scripts/test-macos-app.sh)、
[scripts/build-macos-app.sh](scripts/build-macos-app.sh)。本地跑需要先装
`cargo-deny` 与 `cbindgen`。

规范检查覆盖编译器管不到的部分：单文件规模与函数规模、只读约束、分层边界、
FFI 头文件与 Rust 声明一致、Swift 格式，以及「只有桥接层可以 `import CRinse`」。

## 路线图

| 里程碑 | 范围 |
|---|---|
| **M1** | 只读扫描闭环：`status` / `scan` / `plan` / `spin` / `drain`，JSON 契约，零写盘 |
| M2 | `apply` 与写路径（移入废纸篓）、journal 与回滚、常驻进程、配置持久化 |
| M3 | 桌面端收尾（窗口已可运行）：图标、完成音、完全磁盘访问引导页 |
| M4 | Developer ID 签名与公证、Sparkle 更新、通用二进制（arm64 + x86_64） |

## 贡献

Issue 与 PR 都欢迎。提交前请跑一遍 `scripts/dev.sh`，它与 CI 是同一组命令；
改动行为时请一并补上测试。新增的只读能力请说明它落在用例层还是平台层。

## 许可

本项目采用 MIT 许可，详见 [LICENSE](LICENSE)。
