# Rinse

**macOS 上先看清、再动手的清理、卸载与智能诊断工具。** 磁盘占用、缓存、日志、开发构建产物都先列成清单，
默认只勾安全项；卸载应用时连 `.plist`、`Application Support`、`LaunchAgents`、
`Saved Application State` 一起找出来；内置自备模型（BYOK）的 **智能顾问** 与 **空间 AI 判别**，
帮你直接定位磁盘暴涨、内存吃紧与拿不准能不能删的目录；所有删除都进系统废纸篓，随时可以撤销。

原生 SwiftUI 界面，数据全部来自 Rust 内核；无账号、无遥测，基础扫描与清理全程离线，AI 功能仅直连你配置的模型接口。

[![CI](https://github.com/leorunloop/rinse/actions/workflows/ci.yml/badge.svg)](https://github.com/leorunloop/rinse/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/leorunloop/rinse?label=release)](https://github.com/leorunloop/rinse/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)](#下载与安装)

> Rinse is a native macOS cleaner, uninstaller, and BYOK system advisor: it shows what takes up
> space, cleans only what you tick, moves everything to the system Trash (undoable), and never
> phones home—optional AI features connect directly to your own model endpoint with metadata only.
> The app UI is in Chinese; this README is Chinese-first.

<img src="assets/screenshots/overview.png" width="900" alt="Rinse 概览：可用空间、CPU、内存、网络与 I/O">

## 它能做什么

<table>
<tr>
<td width="50%"><img src="assets/screenshots/advisor.png" alt="智能顾问：结合本机实时状态诊断磁盘、内存、开发缓存与孤立残留"></td>
<td width="50%"><img src="assets/screenshots/advisor-models.png" alt="模型管理：自备模型直连，支持 OpenAI / Anthropic 协议与本机钥匙串存储"></td>
</tr>
<tr>
<td><b>智能顾问：直接问这台 Mac 发生了什么</b><br>
结合本机实时磁盘、内存、进程与孤立残留上下文，直接回答「磁盘最近涨得很快」
「哪些进程在吃内存」「清理 AI 与开发缓存」等问题，给出有据可查的归因与可执行建议，
并保留本机诊断历史。</td>
<td><b>自备模型直连，密钥仅存本机钥匙串</b><br>
支持 OpenAI Chat、OpenAI Responses、Anthropic Messages 三种接口协议，
可直连云端模型、自建网关或本地 Ollama；支持一键拉取模型列表与连接测试，
API Key 仅存 macOS 钥匙串，不经过任何中转服务器。</td>
</tr>
<tr>
<td width="50%"><img src="assets/screenshots/space-ai.png" alt="空间透视：目录透视与 AI 判别，给出保留、需确认或建议删除结论"></td>
<td width="50%"><img src="assets/screenshots/memory.png" alt="释放内存：可回收缓存一键释放，按后台进程、应用与系统进程分组管理"></td>
</tr>
<tr>
<td><b>空间透视与 AI 判别</b><br>
目录透视、大文件、久未变动、重复文件与 APFS 本地快照一屏看清；拿不准能不能删的目录
可一键唤起 AI 判别，给出「保留 / 需确认 / 建议删除」结论、归因说明与快捷清理方案，
核对后再移入废纸篓。</td>
<td><b>释放内存与后台进程管理</b><br>
拆清活跃内存、压缩内存与可回收缓存，一键释放缓存；按后台进程、应用占用、
系统进程分组列出，支持对单个高占用后台服务就地重置。</td>
</tr>
<tr>
<td width="50%"><img src="assets/screenshots/cleanup.png" alt="清理：扫描结果按分类列出，默认只勾安全项"></td>
<td width="50%"><img src="assets/screenshots/uninstall.png" alt="卸载：应用本体与关联文件分组列出"></td>
</tr>
<tr>
<td><b>扫出可清理的占用</b><br>
缓存、日志、包管理器缓存（npm / pnpm / Homebrew…）、构建产物分门别类列出，
按体积与「多久没变动」排序。安全项默认勾选，谨慎项默认不勾，扫不到就说扫不到。</td>
<td><b>卸载应用，连残留一起</b><br>
左侧应用列表、右侧关联文件分组。应用本体、支持数据、缓存、偏好、启动项逐组列出，
默认勾选强关联项，弱关联（厂商共享目录等）留给你判断。</td>
</tr>
<tr>
<td width="50%"><img src="assets/screenshots/orphans.png" alt="孤立残留：已卸载应用留在系统里的目录"></td>
<td width="50%"><img src="assets/screenshots/uninstall-confirm.png" alt="二次确认：移入废纸篓，可撤销"></td>
</tr>
<tr>
<td><b>找出已卸载应用留下的残骸</b><br>
反查 `Application Support`、`Caches`、`Containers`、`LaunchAgents` 等目录，
把没有对应应用的分组列出来，默认一个都不勾，逐组核对后再决定。</td>
<td><b>每一步都可撤销</b><br>
执行前有二次确认，写清条数、体积和「移入废纸篓而非永久删除」；
执行后可在结果页一键撤销，按日志逆序放回原路径。</td>
</tr>
</table>

## 下载与安装

1. 到 [Releases](https://github.com/leorunloop/rinse/releases/latest) 下载最新的
   `Rinse-<tag>-macos-arm64.dmg`（或 `.zip`，例如 `Rinse-0.1.13-macos-arm64.dmg`）。
2. 打开 DMG（或解压 ZIP），把 `Rinse.app` 拖进 `/Applications`。
3. 首次打开：在 Finder 里 **右键 → 打开**（或在「系统设置 → 隐私与安全性」里点「仍要打开」）。

**如果提示「Rinse 已损坏，无法打开」**：这是 macOS 对未经公证的开源下载文件的默认拦截，
不是文件损坏。执行一次即可：

```bash
xattr -dr com.apple.quarantine /Applications/Rinse.app
```

然后再打开。当前版本走 **GitHub Releases 开源分发（ad-hoc 签名、未公证）**，只发布 **Apple Silicon（arm64）** 构建；
Intel Mac 或想要通用二进制，需要按下面的「从源码构建」自行编译。

首次打开时如尚未授予 **完全磁盘访问** 权限，应用内会弹出独立的权限引导页说明能力差异并直达系统设置；
跳过也能正常使用基础功能，受限目录会明确标注。

## 上手指南

1. **概览**：看一眼可用空间、CPU、内存与网络 I/O，点右上角 **开始扫描**（⌘R），或点内存卡片上的 **释放** 管理后台进程。
2. **清理与空间**：在「清理」按分类核对缓存与构建产物；在「空间」透视目录、大文件、重复文件与本地快照，拿不准的目录可点 **AI 判别**。
3. **卸载**：切到「卸载」，左侧选应用（或把 `.app` 拖进窗口），右侧核对关联文件，点 **彻底卸载** → 确认；完成后可在结果页撤销。
4. **顾问**：切到「顾问」，在模型管理里填好你的模型接口与 API Key（支持云端或本地 Ollama），即可围绕磁盘、内存、开发缓存与孤立残留直接提问诊断。

`Esc` 返回上一级。所有耗时操作都有进度反馈，可以随时切换页面查看别的读数。

## 安全边界

- **只进废纸篓，不永久删除**：写路径只有 `NSFileManager` 的 `trashItem`/`moveItem`，
  代码里没有 `rm -rf` 式的永久删除；撤销按 journal 逆序把文件移回原路径。
- **默认保守勾选**：默认勾选只覆盖面板规则判定的建议清理项——安全项直接入选，谨慎项
  （包管理器缓存、需要重装或重编译的目录）要满足更严的条件（如强力洗 + 满 30 天未变动）才算；
  废纸篓这类高危目标从不参与扫描；孤立残留默认一个都不勾。
- **系统域需要一次授权**：`/Library`、`LaunchDaemons` 这类条目会弹一次系统管理员
  密码 / Touch ID，一次性执行，不安装常驻守护进程、不 `setuid`。
- **动作范围有限**：用户域只在 `$HOME` 内；不跟随符号链接；硬链接按
  `(devid, fileid)` 去重；跨设备即停止，不碰外接盘与网络卷。
- **读不到就说读不到**：没有完全磁盘访问时，可回收空间写成「至少约」，
  0 B 条目会标注「可能只是读不到大小」。
- **默认离线、零遥测，AI 直连你的模型接口**：没有账号、没有遥测、不回传任何数据；
  概览、清理、卸载与空间扫描全程本机离线完成（Rust 内核静态链接进 App）。
  仅在你主动配置并使用「顾问」或「空间 AI 判别」时，才由本机直连你指定的模型端点（也可指向本地 Ollama）；
  只发送脱敏后的系统读数与目录元数据，不上传文件内容，API Key 仅存 macOS 钥匙串。

命令行部分（`rinse` 二进制）**仍然完全只读**：`status` / `scan` / `plan` / `spin` / `drain`
五个子命令都不写盘。写路径只存在于桌面端，且只在用户点确认后执行。

## 常见问题

**为什么可释放空间写「至少约」？**
因为部分目录没有完全磁盘访问权限读不到，或扫描到时间预算上限提前收尾。Rinse 不把下界当全量。

**为什么有些项默认没有勾选？**
两种情况：一是「谨慎」项（例如 `go-build`、`pnpm`、`ms-playwright` 这类开发缓存），
删掉要重新编译或重装，只有强力洗且满 30 天未变动时才会被建议；二是孤立残留，它们只是
「可能没人用」，需要你自己判断。显示 0 B 的条目通常是无权限读取，不是真的空。

**为什么卸载后应用图标还在 Dock 或 Launchpad？**
系统缓存与 Dock 数据库刷新有延迟，重新登录或等一会儿会消失。Rinse 不去改系统数据库。

**撤销有时间限制吗？**
没有时间限制，但只能在结果页撤销；关掉结果页后请到废纸篓手动放回。

**为什么弹窗要管理员密码？**
只有系统域条目（`/Library` 下的支持文件、启动守护进程等）需要。输入一次，执行完即失效。

**Rinse 会上传我的文件或隐私数据吗？**
不会。概览、清理、卸载与空间扫描全程离线，无账号、无遥测。只有当你主动配置模型并使用「顾问」或「空间 AI 判别」时，
App 才会把脱敏后的目录名称、体积与修改时间等元数据直接发给你自己配置的模型接口（也可配置本地 Ollama 做到完全不出本机），
绝不读取或上传文件内容，API Key 仅保存在 macOS 钥匙串。

## 从源码构建

要求：macOS 14+、Xcode 16+（Swift 6）、Rust stable（edition 2024）。

```bash
scripts/build-macos-app.sh   # Rust 静态库 + SwiftPM → apps/macos/build/Rinse.app
open apps/macos/build/Rinse.app
```

测试与全部检查：

```bash
scripts/test-macos-app.sh    # swift test：契约、桥接与界面三层
scripts/dev.sh               # 格式化、clippy、Rust 测试、依赖准入、规范检查、App 测试与打包
```

```bash
cargo run -p rinse-cli -- status --json
cargo run -p rinse-cli -- scan --panel quick --progress
cargo run -p rinse-cli -- plan --panel heavy --json
```

命令行的 JSON 契约（`schema_version = 2`）与桌面端共用同一份内核，
跨语言只传 UTF-8 JSON，当前 C ABI 版本为 11。

| 目录 | 职责 |
|---|---|
| [crates/rinse-core](crates/rinse-core/) | 纯逻辑：模型、扫描、计划、配置与排除规则、空间树与执行回滚编排（`#![forbid(unsafe_code)]`） |
| [crates/rinse-macos](crates/rinse-macos/) | 平台层：`getattrlistbulk` 遍历、系统读数、`.app` 解析、APFS 快照只读透视、废纸篓与原子存储 |
| [crates/rinse-ai](crates/rinse-ai/) | 离线规则策略：选档、内存诊断、空间诊断与清理后「漂洗」复核 |
| [crates/rinse-engine](crates/rinse-engine/) | 用例层：把采集、裁定与核心逻辑串成完整用例，CLI、守护进程与 C ABI 共用 |
| [crates/rinse-ffi](crates/rinse-ffi/) | C ABI：头文件由 cbindgen 生成（当前 ABI 11） |
| [crates/rinse-cli](crates/rinse-cli/) | 只读命令 `rinse`：五个子命令 |
| [crates/rinsed](crates/rinsed/) | 按需拉起式用户级定时只读扫描守护进程（平时 0 内存常驻，绝不自动删文件） |
| [crates/rinse-testkit](crates/rinse-testkit/) | 测试夹具：在临时目录里搭一个假的 `$HOME` |
| [apps/macos](apps/macos/README.md) | SwiftUI 桌面端：五段工作台（概览、清理、卸载、空间透视、智能顾问）、BYOK 模型管理、原生设置窗、菜单栏常驻与 FDA 引导 |

架构与安全模型见 [apps/macos/README.md](apps/macos/README.md)；
界面令牌、模块边界与测试组织也都在那里。

## 路线图

| 里程碑 | 范围 | 状态 |
|---|---|---|
| M1 | 只读扫描闭环、JSON 契约、零写盘 | 已完成 |
| M2 | 写路径与守护进程：废纸篓 + journal 回滚、卸载、内存释放、空间透视、配置持久化与 `rinsed` 定时扫描 | 已完成（ABI 11） |
| M3 | 桌面端：五段工作台、BYOK 智能顾问与空间 AI 判别、原生设置窗、菜单栏常驻外壳与独立 FDA 权限引导页 | 已完成 |
| M4 | Apple Developer ID 签名公证、通用二进制、自动更新 | 暂缓（当前走 GitHub Releases 开源分发：`.dmg` / `.zip`） |

## 关于名字

漂洗是洗衣机流程里唯一不靠「删」的动作：用清水把残留冲走，衣物本身不动。
卸载只是把应用主体剪掉，`.plist`、`LaunchAgents`、`Application Support` 还挂在系统里——冲净才算。

## 贡献与许可

Issue 与 PR 都欢迎。提交前跑一遍 `scripts/dev.sh`，它和 CI 是同一组命令；改动行为时请一并补测试。
本项目采用 MIT 许可，详见 [LICENSE](LICENSE)。
