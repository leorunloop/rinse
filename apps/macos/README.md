# Rinse 桌面端（SwiftUI 外壳）

**状态：已可运行。** 一个原生 macOS 窗口：看板读数 + 面板选档 + 只读扫描结果表。
数据全部来自 Rust 内核（`rinse-core` / `rinse-macos`），Swift 侧不重复实现任何扫描或判断逻辑。

![Rinse 桌面端](screenshot.png)

## 怎么跑

```bash
# 构建 Rust 静态库 + 编译 SwiftUI + 组装 Rinse.app + ad-hoc 签名
scripts/build-macos-app.sh

# 启动
open apps/macos/build/Rinse.app
```

产物是自包含的 `.app`（`apps/macos/build/Rinse.app`，未进 git），
二进制里静态链接了 `librinse_ffi.a`，不依赖 `target/` 或开发环境。

需要：macOS 14+（当前开发机 27.2.1 / arm64）、Xcode 命令行工具（`swiftc`）。
**不需要 `.xcodeproj`**——工程用 `scripts/build-macos-app.sh` + `swiftc` 直接构建，
这是刻意的选择：M3 不引入 Xcode 工程文件，避免 `.pbxproj` 的合并冲突。

## 结构

```
apps/macos/
├── Bridging.h               # 只 include ../../crates/rinse-ffi/include/rinse.h
├── Resources/Info.plist
└── Sources/
    ├── App/                 # RinseApp（入口）、AppModel（界面状态 + 1 Hz 采样）
    ├── Bridge/              # RinseBridge：唯一接触裸指针的地方
    ├── Models/              # 与 JSON 契约对应的类型与枚举
    ├── DesignSystem/        # Theme（设计令牌）、通用组件、按钮样式、DisplayFormat
    └── Features/
        ├── Dashboard/       # RootView、HeaderBar、ReclaimableCard、ReadoutsPanel、ControlBar
        └── Results/         # ResultsPanel、FindingRow
```

格式由仓库根的 `.swift-format` 约束（`swift format lint --strict`，`scripts/check-standards.sh` 会跑）。

## 调用的 FFI

```c
uint32_t rinse_abi_version(void);                    // 当前 = 2
char    *rinse_scan_json(const char *request_json);  // → Plan JSON
char    *rinse_status_json(const char *home);        // → StatusReport JSON（瞬时，cpu 恒为 null）
char    *rinse_sample_json(const char *home);        // → StatusReport JSON + CPU（1 Hz 轮询用）
void     rinse_string_free(char *s);
```

- 跨语言只传 UTF-8 JSON，`schema_version = 2`，与 `rinse plan --json` / `rinse status --json` 完全一致；
- 看板读数按 v2 口径解码：磁盘用「含可清除」的可用量（并单列其中可清除），内存用「已用 = App + 联动 + 被压缩」，
  swap 只报字节（总量动态增长，百分比没有可比性）；
- CPU 只从 `rinse_sample_json` 取：第一次调用 `cpu` 是 `null`（没有 tick 基准，不能编造 0%），之后每次返回
  「距上次调用」窗口内的使用率；`rinse_status_json` 是瞬时读数、`cpu` 恒为 `null`，不拿它做 CPU；
- 返回值由 Rust 分配，Swift 侧统一用 `rinse_string_free` 释放（`RinseBridge` 内部统一处理）；
- 扫描是同步阻塞调用，**放在后台队列**（`DispatchQueue.global(qos: .userInitiated)`），主线程只更新 UI；
- 启动时校验 `rinse_abi_version()` 等于头文件里的 `RINSE_ABI_VERSION`，不一致说明链接了旧库/旧头文件（界面直接报错，不假装能读）。

## 设计系统

方向：**深色仪器面板**——近黑中性色阶 + 唯一浅青强调色（图标 B 墨的「涟漪/水线」），
语义色（琥珀/朱红）只出现在风险等级上。不用阴影，层级靠背景色阶；一个 10pt 圆角 + 一个 6pt 药丸。

| 维度 | 取值 |
|---|---|
| 中性色阶 | `#0E1113` → `#161A1D` → `#1D2226` → `#272E33`，文字 `#E8EDF0` / `#9AA6AD` / `#667177` |
| 强调色 | `#6FD3C7`（只用于主操作按钮、hero 数字、已入选标记） |
| 语义色 | 谨慎 `#E0A54A`、高危/错误 `#E06A5F`（`安全` 用中性色，避免稀释强调色） |
| 字号 | 12 / 15 / 19 / 24 / 44（前四档 1.25 比例；44 是唯一的展示级数字） |
| 间距 | 4 / 8 / 12 / 16 / 24 / 32 / 48 |
| 圆角 | 面 10、药丸 6 |

层级：**可回收空间** 是唯一的大数字（一眼看到），右侧四行读数（CPU/磁盘/内存/swap）降一级，
结果表再降一级。空态、扫描中、失败三态都单独设计过。

单位：界面全部用**十进制** GB / MB / KB（1 GB = 10^9 B，一位小数），与 Finder、活动监视器、
`rinse status` 的人类输出一致；JSON 里的字节数口径不变。总容量 `994.6 GB` 与 `926.4 GiB` 是同一个数。

## 实时读数（1 Hz）

- 后台串行队列每 1 秒调一次 `rinse_sample_json`（解码也在后台，主线程只 `@Published` 更新）；
  「重新读取」按钮补的那一帧也排在同一条队列上——Rust 的采样器按调用顺序配对 tick，并发调用会互相偷窗口；
- CPU 首帧是 `null`，界面显示「—」；第二帧起才有百分比。明细行是「系统 / 用户 / 空闲」，
  `nice` 并入用户态；
- **显示层平滑**：CPU 面板取最近 3 次采样（≈3 秒）的平均，副行标注「近 N 秒」。
  1 秒窗口本身就会抖（实测同一负载连读 5 次可差 3 个点），活动监视器默认 5 秒更新，
  不平滑会显得「不准」；口径没变，只是别让数字一秒跳一次。窗口不足 3 帧时按实际帧数标注；
- 采样器在 Rust 侧丢弃 <500 ms 的窗口但保留基准，所以连点「重新读取」不会产生噪声值；
- 窗口**完全不可见**（`NSWindow.didChangeOcclusionStateNotification`）或系统睡眠
  （`NSWorkspace.willSleepNotification`）时停表，窗口失焦不算；恢复（可见 / `didWakeNotification`）后
  先丢弃首帧 CPU，再回到 1 Hz——避免把「暂停了多久都不确定」的窗口当成 1 秒读数。

## 诚实性约定

- 无 FDA 或时限内没扫完时，hero 数字写成 **「至少约」** 并注明不可读目录数，不把下界当全量；
- **M1 只读**：界面明确写「只扫描与预览，不会删除任何文件」，没有任何删除按钮；
- 内存/swap 只报告，不做「释放」承诺（macOS 没有公开的系统级释放 API）；
- Swap 行有 ⓘ：点开说明「swap 是磁盘上的备用内存、总量按需增长、清理工具无法直接释放」，
  避免用户把它当成可清理项。

## 已知限制（属于 M2/M4）

- 没有写路径：`apply` / 移入废纸篓 / 卸载动作都在 M2；
- 没有图标与「叮」完成音：图标规格见 [`design/icon-spec.md`](../../design/icon-spec.md)；
- 没有签名与公证：当前 ad-hoc 签名（`codesign --force --sign -`），分发给他人需要 M4 的 Developer ID + 公证；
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
