# apps/macos — SwiftUI 外壳（M3）

> 状态：**空目录**。M1 / M2 不创建任何 Xcode 工程文件，也不编译 Swift。
> 本文件是 M3 的实施计划，不是已完成的功能说明。

M1 的全部能力已经在 `rinse` CLI 与 `rinse-ffi` 的 C ABI 里；M3 只是给这套能力做一个原生壳。
壳里不应该有任何清理逻辑——所有判断都在 Rust 侧，壳只负责展示、确认、调用。

## 1. M3 的交付物

| 交付物 | 说明 |
|---|---|
| `Rinse.app` | SwiftUI 原生应用（arm64），面板 UI：快洗 / 标准洗 / 强力洗 / 轻柔洗 / 脱水 / 排水 / 漂洗 / 智能投放 / 叮 |
| `RinseBridge` | Swift 侧薄封装：把 JSON 请求交给 `rinse_scan_json()`，把返回的 `Plan` 解码成 `Codable` 结构 |
| 图标 | `AppIcon.icns`，规格见 [design/icon-spec.md](../../design/icon-spec.md) |
| 「叮」 | 清理完成音，短促、可关闭，默认开 |
| FDA 引导 | 解释 + 跳系统设置的引导页，拒绝后功能降级并如实标注 |

不做：菜单栏常驻的自由调度（那是 M2 的 `rinsed` 的职责）、自动更新（M4）、双架构（M4）。

## 2. 工程形态

**约束：不动 `.xcodeproj` / `.xcworkspace` 的工程文件。** 工程文件一旦入库，半年内就会变成没人敢改的
`project.pbxproj`；M3 采用「声明式工程描述 + 生成」的方式。

推荐形态：

```
apps/macos/
├─ README.md                  # 本文件
├─ project.yml                # XcodeGen 声明（入库）
├─ Package.swift              # SwiftPM 包：Rinse（可执行）+ RinseBridge（库）
├─ Sources/
│  ├─ Rinse/                  # SwiftUI 视图与 App 入口
│  │  ├─ RinseApp.swift
│  │  ├─ Rinse-Bridging-Header.h   # #include "rinse.h"
│  │  └─ Views/…
│  └─ RinseBridge/            # C ABI 封装 + Codable 模型（与 docs/report-schema.md 对齐）
├─ Resources/
│  ├─ AppIcon.icns
│  └─ Ding.aiff
└─ Vendor/                    # 构建产物，不入库：librinse_ffi.a + rinse.h
```

工程文件 `Rinse.xcodeproj` 由 `xcodegen generate` 从 `project.yml` 生成，加入 `.gitignore`。
`Vendor/` 里的静态库与头文件由构建脚本从 `crates/rinse-ffi` 复制，也加入 `.gitignore`。

> 待 Lead 确认：引入 `xcodegen` 作为构建脚本依赖（Homebrew 安装）。备选是手写 `.xcodeproj` 并入库，
> 代价是工程文件成为第二份真相来源。M1/M2 不引入任何 Xcode 工具链依赖。

## 3. FFI 集成

### 3.1 Rust 侧产物

`crates/rinse-ffi/Cargo.toml` 已经同时产出 `staticlib` / `cdylib` / `rlib`，M3 直接取静态库
（`librinse_ffi.a`）或动态库（`librinse_ffi.dylib`）：

```bash
cargo build --release --target aarch64-apple-darwin -p rinse-ffi
cp target/aarch64-apple-darwin/release/librinse_ffi.a apps/macos/Vendor/
cp crates/rinse-ffi/include/rinse.h apps/macos/Vendor/
```

M4 做通用二进制时编译两份（`aarch64-apple-darwin` + `x86_64-apple-darwin`），
用 `lipo -create` 合并成一个 `.a`，再交给 Xcode 链。M3 只做 arm64。

### 3.2 头文件接入（两种方式，选一种，不要混用）

| 方式 | 做法 | 适用 |
|---|---|---|
| **bridging header（推荐）** | `Rinse-Bridging-Header.h` 里 `#include "rinse.h"`，`HEADER_SEARCH_PATHS` 指向 `Vendor/`，`OTHER_LDFLAGS = -lrinse_ffi`，`LIBRARY_SEARCH_PATHS` 指向 `Vendor/` | 由 XcodeGen 生成的 app target 最省事 |
| SwiftPM systemLibrary | 建 `Sources/RinseFFI/module.modulemap`：`module RinseFFI { header "rinse.h"; link "rinse_ffi"; export * }`，再用 `linkerSettings` 传 `-L Vendor` | 纯 SwiftPM 构建（不生成 .app bundle）时用 |

两种方式都要求 `rinse.h` 与 `librinse_ffi.a` 在同一搜索路径下；不要从 `crates/` 直接引用头文件，
SwiftPM 不允许包内引用包外路径。

### 3.3 调用方式

```c
/* crates/rinse-ffi/include/rinse.h */
uint32_t rinse_abi_version(void);                  /* M3 启动时断言 == 1 */
char    *rinse_scan_json(const char *request_json); /* 失败返回 NULL */
void     rinse_string_free(char *s);               /* 必须用这个释放，不能用 free() */
```

Swift 封装要点：

1. **启动时校验 ABI**：`rinse_abi_version() == 1`，不匹配就提示「App 与内核版本不一致」并拒绝运行；
2. 请求 JSON：`{"home": "...", "panel": "quick|standard|heavy|delicate|auto", "walker": "fast|portable", "max_seconds": 30}`。
   除 `home`（必填、绝对路径）外都可省略：`panel` 默认 `auto`、`walker` 默认 `fast`、`max_seconds` 省略表示不限。
   **`max_seconds` 是整次扫描总预算**（与 CLI 同名参数一致），不是每个目标各一份；
   响应是 `Plan` JSON，与 `rinse plan --json` / `rinse scan --json` 完全一致；
3. 返回值是 Rust 分配的 C 字符串，**解码后立刻 `defer { rinse_string_free(ptr) }`**，不要 `free()`；
4. `NULL` 一律当失败处理（参数错误/内部错误），不要重试同一份坏请求；
5. **不要在主线程调用**：一次 scan 可能几十秒。用 `Task.detached` 或后台 `DispatchQueue`，进度用 CLI 的
   `--progress` 机制之外的方式（M3 需要 FFI 增加进度回调或分段扫描，见 §7）；
6. Swift 侧的结构体与 [docs/report-schema.md](../../docs/report-schema.md) 一一对应，
   `JSONDecoder` 解码 `Plan`、`StatusReport`、`MemoryReport`、`UninstallReport`；字段增删以 schema 版本为准。

示例（M3 实现时的形状，不是现有代码）：

```swift
func plan(panel: String, home: String) throws -> Plan {
    let request = ["home": home, "panel": panel, "walker": "fast", "max_seconds": 30]
    let data = try JSONSerialization.data(withJSONObject: request)
    guard let json = String(data: data, encoding: .utf8) else { throw BridgeError.encoding }
    guard let raw = json.withCString({ rinse_scan_json($0) }) else { throw BridgeError.nullPointer }
    defer { rinse_string_free(raw) }
    return try JSONDecoder().decode(Plan.self, from: Data(String(cString: raw).utf8))
}
```

## 4. TCC / 完全磁盘访问（FDA）引导

为什么需要：扫描要读**其他应用**的 `~/Library/Caches`、`Containers`、`Group Containers`。
没有 FDA 时这些目录读不到，扫描会带 `unreadable_dirs > 0`，可回收数字只是下界
（`partial` 表示的是时间预算用尽，两者是不同信号，UI 都要处理）。

引导规则：

1. **首次启动不弹**。先在状态页展示 `status.full_disk_access` 的值（`granted` / `denied` / `unknown`，
   由 Rust 侧探测，Swift 侧不重复实现探针）；
2. 只有当用户第一次点强洗类操作、或状态页显示 `denied` 时，才出现解释卡片：
   「Rinse 需要读取其他应用的缓存目录才能算出真实占用；不会读取文档、照片、邮件正文，也不会上传任何数据」；
3. 解释卡片上的按钮走深链：`x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`；
4. 用户从系统设置返回后提示「需要重启 Rinse 才能生效」（TCC 权限对进程生效）；
5. 拒绝授权后功能必须继续可用：`status.full_disk_access = "denied"`、扫描会带 `unreadable_dirs > 0`；
   UI 必须把这两个信号都当作「结果不完整」，任何「可回收」数字都标「至少」。
   （当前 CLI 只在 `partial = true` 时标「至少」，未看 `unreadable_dirs`，是已记录的待修项，
   见 [docs/safety-model.md](../../docs/safety-model.md) §12；M3 的 UI 不要复制这个偏差。）
6. 不要在 `Info.plist` 里写 `NSAppleEventsUsageDescription` 之类用不到的权限文案；
   不申请网络权限（M1–M3 无网络调用，M4 的 Sparkle 再单独评估）。

## 5. 签名与分发（M4 预留位置）

- 当前机器**没有代码签名证书**（`security find-identity -v -p codesigning` → 0 valid identities）。
  M4 前需要 Apple Developer Program 的 **Developer ID Application** 证书；
- 不使用 App Sandbox：与「扫描其他应用缓存」的产品目的冲突，因此也不进 Mac App Store；
- Hardened Runtime 开启；`.app` 内的 `librinse_ffi.a` 链接进主二进制，随主二进制一起签名；
- 公证：`xcrun notarytool submit Rinse.zip --keychain-profile … --wait`，通过后 `xcrun stapler staple Rinse.app`；
- 更新：Sparkle 2（EdDSA 签名 + appcast），更新源 HTTPS，工程里不放私钥。

## 6. 不动的东西

- M1/M2 不新增 `.xcodeproj`、`.xcworkspace`、`Package.swift`；
- M1/M2 的 CI（`.github/workflows/ci.yml`）不跑 `xcodebuild`，只跑 cargo 的三步检查；
- 不在 `apps/` 下复制 Rust 代码；所有业务逻辑留在 `crates/`；
- 图标源文件放 `design/`，`apps/macos/Resources/` 只放打包用的导出物。

## 7. M3 需要新增的 Rust 侧能力（提前记下，避免临时改 ABI）

| 需求 | 现状 | M3 方案 |
|---|---|---|
| 扫描进度 | FFI 只有同步调用，无进度 | 加 `rinse_scan_json_with_progress(request, callback)`，或把 scan 拆成「开始/轮询/取结果」 |
| 取消 | 无 | 同上，取消标记传给 `WalkOptions` |
| 状态/内存/卸载 | FFI 目前只有 `rinse_scan_json`（Plan），`status`/`drain`/`spin` 只有 CLI 子命令 | 各加一个 `*_json()` FFI 函数，或统一成 `rinse_call_json(op, request)`；ABI 升到 2 |
| 进度文案 | `--progress` 写 stderr | UI 侧由回调驱动，不走 stderr |

这些都会动 `rinse_abi_version`（升到 2），属于 M3 的前置工作，不在 M1 范围内。
