# Rinse 桌面端（SwiftUI 外壳）

**状态：已可运行，含写路径。** 一个原生 macOS 窗口：概览读数、清理（扫描 + 移入废纸篓）、
卸载（应用本体与关联文件）与孤立残留审阅，执行后可撤销。
数据与判断全部来自 Rust 内核（`rinse-core` / `rinse-macos` / `rinse-engine`），
Swift 侧不重复实现任何扫描、归类或删除决策。

![Rinse 概览](../../assets/screenshots/overview.png)

## 怎么跑

```bash
# 构建 Rust 静态库 + SwiftPM 包 + 组装 Rinse.app + ad-hoc 签名
scripts/build-macos-app.sh

# 启动
open apps/macos/build/Rinse.app

# 跑测试（先构建 debug 的 Rust 静态库，再 swift test）
scripts/test-macos-app.sh
```

产物是自包含的 `.app`（`apps/macos/build/Rinse.app`，未进 git），
二进制里静态链接了 `librinse_ffi.a`，不依赖 `target/` 或开发环境。

需要：macOS 14+、Swift 6 工具链（Xcode 16 及以上）。

这是一个 SwiftPM 包（`Package.swift`），没有 `.xcodeproj`：要用 Xcode 就直接打开 `apps/macos/` 目录。
包链接的是 Cargo 产出的静态库（debug 配置对 `target/debug`，release 对 `target/release`），
所以脱离脚本单独执行 `swift build` / `swift test` 之前，要先跑一次对应的 `cargo build -p rinse-ffi`。
`scripts/build-macos-app.sh` 会对着链接器的记录核对：App 里的内核确实来自 release 那一份。

## 结构

按依赖方向分成四个模块，边界由编译器把守：

```
RinseContract   ←  RinseBridge  ←┐
      ↑                          Rinse（入口）
      └────────────  RinseUI   ←─┘
```

```
apps/macos/
├── Package.swift
├── Resources/Info.plist
├── Sources/
│   ├── RinseContract/       # 界面与内核之间的约定：JSON 契约里的类型、解码、RinseEngine 协议。只依赖 Foundation
│   ├── CRinse/              # rinse.h 的 Clang 模块（只有一个 modulemap，指向 cbindgen 生成的那份头文件）
│   ├── RinseBridge/         # RustEngine：经由 C ABI 调用内核。唯一 import CRinse、唯一接触裸指针的模块
│   ├── RinseUI/
│   │   ├── State/           # AppModel / UninstallModel / OrphanModel：界面状态与执行编排
│   │   ├── Wording/         # 给人看的写法：数字格式、契约枚举的中文说法、由数据拼出来的说明
│   │   ├── DesignSystem/    # Theme（设计令牌）、四档按钮与通用组件，一个组件一个文件
│   │   └── Features/
│   │       ├── Overview/    # 概览：存储主卡、CPU/内存/网络三列、进程榜
│   │       ├── Scan/        # 清理：扫描舞台、结果表、二次确认、结果页与撤销横幅
│   │       ├── Uninstall/   # 卸载：应用列表、关联文件、孤立残留、确认与结果页
│   │       └── Dashboard/   # 窗口容器与生命周期：RootView、LiveUpdateLifecycle
│   └── Rinse/               # 入口：把 RustEngine 接到 RootView 上
└── Tests/
    ├── RinseContractTests/  # 对着 `ContractSamples` 里的载荷示例解码；格式版本的核对；派生量的公式
    ├── RinseBridgeTests/    # 经由真实 C ABI 调用链接进来的 Rust 库（扫描只对着临时目录）
    └── RinseUITests/        # 用假内核驱动 AppModel / UninstallModel；数字、文案与状态机
```

- `RinseUI` 不依赖 `RinseBridge`：界面拿不到 C 函数，只认识 `RinseEngine` 协议，测试里换成假内核；
- 契约载荷的 `schema_version` 不是本 App 认识的那个时，整份载荷拒绝解码并说明原因
  （`ContractCodec`）；
- 字节、百分比与各枚举的中文说法，和命令行对着同一份用例核对：
  `crates/rinse-core/tests/fixtures/wording.json`。

格式由仓库根的 `.swift-format` 约束（`swift format lint --strict`），「只有 `RinseBridge` 可以
`import CRinse`」也是机检项，两者都在 `scripts/check-standards.sh` 里。

## 调用的 FFI

```c
uint32_t rinse_abi_version(void);   // 当前 = 4

// 读数与只读扫描
char *rinse_scan_json(const char *request_json);        // → Plan JSON
char *rinse_status_json(const char *home);              // → StatusReport JSON（瞬时，cpu 恒为 null）
char *rinse_sample_json(const char *home);              // → StatusReport JSON + CPU（1 Hz 轮询用）

// 清理：写路径，移入废纸篓 + journal 回滚
char *rinse_apply_json(const char *request_json);
char *rinse_rollback_json(const char *request_json);

// 卸载与孤立残留（ABI 4）
char *rinse_uninstall_scan_json(const char *request_json);
char *rinse_uninstall_apply_json(const char *request_json);
char *rinse_uninstall_record_privileged_json(const char *request_json);
char *rinse_uninstall_rollback_json(const char *request_json);
char *rinse_uninstall_record_privileged_rollback_json(const char *request_json);

void  rinse_string_free(char *s);
```

- 跨语言只传 UTF-8 JSON，`schema_version = 2`，与 `rinse plan --json` / `rinse status --json` 完全一致；
- 看板读数按 v2 口径解码：磁盘用「含可清除」的可用量（并单列其中可清除），内存用「已用 = App + 联动 + 被压缩」，
  swap 只报字节（总量动态增长，百分比没有可比性）；
- CPU 只从 `rinse_sample_json` 取：第一次调用 `cpu` 是 `null`（没有 tick 基准，不能编造 0%），之后每次返回
  「距上次调用」窗口内的使用率；`rinse_status_json` 是瞬时读数、`cpu` 恒为 `null`，不拿它做 CPU；
- 返回值由 Rust 分配，Swift 侧统一用 `rinse_string_free` 释放（`RustEngine` 内部统一处理）；
- 这些 C 函数会阻塞线程，`RustEngine` 把它们放到 GCD 队列上、以 `async` 函数的形式交给界面：
  扫描在全局队列，带 CPU 的采样在一条串行队列（原因见下一节），主线程只更新界面；
- 启动时校验 `rinse_abi_version()` 等于头文件里的 `RINSE_ABI_VERSION`，不一致说明链接了旧库/旧头文件
  （界面直接写明原因，并且不再调用内核的任何入口）。

## 设计系统

方向：**清爽通透的原生 macOS 面板**——默认跟随 macOS 系统外观，以清爽浅色（浅灰白画布 + 纯白悬浮卡片 +
海盐浅青水线，呼应「A 纸」图标）为第一视觉名片，同步自适应柔和深蓝灰深色模式。令牌集中在
`Sources/RinseUI/DesignSystem/Theme.swift`，下表是其中与视觉判断直接相关的取值。

| 维度 | 取值（浅色 / 深色自适应） |
|---|---|
| 中性色阶 | 浅色 `#F5F7F9` → `#FFFFFF` → `#EEF2F6`（文字 `#14181F` / `#4B5563` / `#5B6778`）；深色 `#14181F` → `#1C222B` → `#242C38`（文字 `#F1F5F9` / `#94A3B8` / `#8B9BB0`），均 ≥ WCAG AA 4.5:1 |
| 强调色 | 浅色 `#0F766E`（白字 `5.47:1`）/ 深色 `#2DD4BF`（深墨字 `9.59:1`），用于主扫描按钮、可回收高亮与 CPU 趋势面积图 |
| 语义色 | 谨慎/无 FDA/内存偏高 `#B45309` / `#F59E0B`、高风险/错误/内存危急 `#DC2626` / `#F87171` |
| 字号 | 12 / 13 / 14 / 18 / 26（指标卡大数字）/ 44（存储主卡大数字） |
| 间距与圆角 | 间距 2 / 4 / 8 / 12 / 16 / 24 / 32；圆角 卡片 14、面板 10、水位条 9、按钮/徽标 6 |

取值都定义在 `Sources/RinseUI/DesignSystem/Theme.swift`，以那里为准；视图里不直接写颜色、字号、
间距、阴影与动效数值，并响应系统「增强对比度」「降低透明度」与「减弱动态效果」。

层级（首页 v2.0「上主下三」）：顶栏隐藏默认标题栏并与交通灯共高对齐；上方 **存储主卡** 为唯一视觉锚点
（44pt 可用空间大数字 + 醒目「立即扫描 ⌘R」主按钮 + 18pt 圆角胶囊水位条 + 条外可回收高亮）；
下方横向三列等高轻量指标卡（内存分段彩条 / CPU 渐变平滑面积图与呼吸光点 / Swap）；底部一行极简上次扫描状态条。

单位：界面全部用**十进制** GB / MB / KB（1 GB = 10^9 B，一位小数），与 Finder、活动监视器、
`rinse status` 的人类输出一致；JSON 里的字节数口径不变。总容量 `994.6 GB` 与 `926.3 GiB` 是同一个数。

## 实时读数（1 Hz）

- 每 1 秒调一次 `rinse_sample_json`，调用排在一条串行队列上（解码也在后台，主线程只更新界面）——
  Rust 的采样器按调用顺序配对 tick，并发调用会互相偷窗口；
- 「重新读取」按钮走的是瞬时入口 `rinse_status_json`：立刻补读磁盘、内存与完全磁盘访问，
  不碰 CPU 的采样窗口，所以连点也不会让 CPU 读数变成噪声或被清空；
- CPU 首帧是 `null`，界面显示「—」；第二帧起才有百分比。明细行是「系统 / 用户 / 空闲」，
  `nice` 并入用户态；
- **显示层平滑**：CPU 面板取最近 3 次采样的平均，副行标注「近 N 秒」（N 是这几次采样实际窗口之和）。
  1 秒窗口本身就会抖，活动监视器默认 5 秒更新，不平滑会显得「不准」；口径没变，只是别让数字一秒跳一次；
- 窗口**完全不可见**（`NSWindow.didChangeOcclusionStateNotification`）或系统睡眠
  （`NSWorkspace.willSleepNotification`）时停止采样，窗口失焦不算；恢复（可见 / `didWakeNotification`）后
  先丢弃首帧 CPU，再回到 1 Hz——避免把「暂停了多久都不确定」的窗口当成 1 秒读数。
  「该不该刷新」由 `AppModel.isLive` 一处决定，视图只在它为真期间驱动采样任务。

## 诚实性约定

- 无 FDA 或时限内没扫完时，hero 数字写成 **「至少约」** 并注明原因（不可读目录数、按时限提前收尾），
  不把下界当全量；
- 系统状态读取失败时，读数面板底部写明原因，明细行显示「读取失败」，不停在「读取中」；
- **只进废纸篓**：所有清理与卸载都走 `NSFileManager` 的 `trashItem`，界面写明
  「不会永久删除、完成后可一键撤销」，代码里没有永久删除路径；
- **默认保守勾选**：默认勾选只覆盖面板判定的建议清理项；谨慎项要满足更严条件（强力洗 + 满 30 天）
  才算；废纸篓等高危目标从不参与扫描；孤立残留默认全不勾；
- 内存/swap 只报告，不做「释放」承诺（macOS 没有公开的系统级释放 API）；
- Swap 行有 ⓘ：点开说明「swap 是磁盘上的备用内存、总量按需增长、清理工具无法直接释放」，
  避免用户把它当成可清理项。

## 已知限制（属于 M3/M4）

- 仍缺的体验项：「叮」完成音、完全磁盘访问引导页、状态与扫描的增量更新；
- 没有签名与公证：当前 ad-hoc 签名（`codesign --force --sign -`）。从网上下载的副本会被
  Gatekeeper 拦成「已损坏」，需要 `xattr -dr com.apple.quarantine`；正式分发要等 M4 的
  Developer ID + 公证；
- 首次运行需要手动在「系统设置 → 隐私与安全性 → 完全磁盘访问」里授权，否则 `~/Library/Mail`
  等目录不可读，界面会显示「至少约」与不可读目录数；
- 单架构（arm64）；通用二进制在 M4。

## 启动参数

`RINSE_AUTOSCAN=1` 会让 App 启动后立即扫描一次（截图与冒烟验证用）：

```bash
RINSE_AUTOSCAN=1 ./apps/macos/build/Rinse.app/Contents/MacOS/Rinse
```

注意 `open --env` 在本机不会把变量带进 App；需要自动扫描时按上面的方式直接跑二进制。

正常双击 / `open` 启动时不受影响，界面停在空态等你点「开始扫描」（快捷键 ⌘R），
读数从窗口出现起就按 1 Hz 刷新。
