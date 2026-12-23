// swift-tools-version: 6.0
// Rinse 桌面端（SwiftUI 外壳）。
//
// Rust 内核以静态库的形式链接进来，所以日常用 scripts/build-macos-app.sh 与
// scripts/test-macos-app.sh：它们先构建那份静态库，再调用 SwiftPM。

import PackageDescription

/// 仓库根目录。
let repositoryRoot = "\(Context.packageDirectory)/../.."

/// Cargo 的产物目录：默认是仓库根的 `target/`，设了 `CARGO_TARGET_DIR` 就跟着它走
/// （相对路径按仓库根解析，与在仓库根执行 cargo 的结果一致）。
let cargoTargetDirectory: String = {
    guard let custom = Context.environment["CARGO_TARGET_DIR"], !custom.isEmpty else {
        return "\(repositoryRoot)/target"
    }
    return custom.hasPrefix("/") ? custom : "\(repositoryRoot)/\(custom)"
}()

/// 某个 Cargo profile 下的 Rust 静态库。
///
/// 给链接器的是 `.a` 的完整路径，而不是 `-L … -lrinse_ffi`：同一目录下还有 cdylib 产物，
/// `-l` 会优先选中 `.dylib`，而 App 按设计是静态链接、自包含的。
func rustStaticLibrary(profile: String) -> String {
    "\(cargoTargetDirectory)/\(profile)/librinse_ffi.a"
}

/// 把 Rust 静态库链接进来所需的设置：Swift 的 debug / release 分别链接同名 Cargo profile 的产物。
///
/// 要挂在最终被链接的 target（可执行文件、测试包）上，不能挂在 `RinseBridge` 这个库 target 上：
/// 实测（Swift 6.4 的默认构建系统）库 target 的链接设置传给依赖方时不再按 `.when(configuration:)`
/// 取舍，两份静态库同时出现在链接命令里，排在前面的 debug 那份被选中——release 的 App 里就成了
/// 没有优化的内核，而且不报错。`scripts/build-macos-app.sh` 会对着链接器的记录核对这一点。
let rustLibraryLinkerSettings: [LinkerSetting] = [
    .unsafeFlags([rustStaticLibrary(profile: "debug")], .when(configuration: .debug)),
    .unsafeFlags([rustStaticLibrary(profile: "release")], .when(configuration: .release)),
    // 静态库不带链接信息，它依赖的系统库要在这里点名。清单取自
    // `cargo rustc -p rinse-ffi --lib --crate-type staticlib -- --print native-static-libs`。
    .linkedFramework("CoreFoundation"),
    .linkedFramework("IOKit"),
    .linkedLibrary("objc"),
    .linkedLibrary("iconv"),
]

/// 仅在热更新开发模式（`RINSE_HOT_RELOAD=1`）下注入 `InjectionLite` 与 `-interposable`。
/// 常规测试与 Release 打包保持零外部包依赖，避免上游依赖的 Release 编译问题影响分发产物。
let isHotReloadEnabled = Context.environment["RINSE_HOT_RELOAD"] == "1"

let packageDependencies: [Package.Dependency] =
    isHotReloadEnabled
    ? [.package(url: "https://github.com/johnno1962/InjectionLite.git", from: "3.0.3")]
    : []

let appDependencies: [Target.Dependency] =
    ["RinseBridge", "RinseAI", "RinseUI"]
    + (isHotReloadEnabled ? [.product(name: "InjectionLite", package: "InjectionLite")] : [])

/// 可执行文件在热更新 Debug 下的链接选项：额外启用 `-interposable` 支持动态重绑定。
let appLinkerSettings: [LinkerSetting] =
    rustLibraryLinkerSettings
    + (isHotReloadEnabled ? [.unsafeFlags(["-Xlinker", "-interposable"], .when(configuration: .debug))] : [])

let package = Package(
    name: "Rinse",
    platforms: [.macOS(.v14)],
    dependencies: packageDependencies,
    targets: [
        // 界面与内核之间的约定：JSON 契约里的类型、调用内核的协议。只依赖 Foundation。
        .target(name: "RinseContract"),

        // crates/rinse-ffi/include/rinse.h 的 Clang 模块。
        .systemLibrary(name: "CRinse"),

        // C ABI 的 Swift 包装：唯一能 import CRinse 的模块，也是唯一接触裸指针的地方。
        .target(name: "RinseBridge", dependencies: ["CRinse", "RinseContract"]),

        // AI 顾问网络、协议方言适配、钥匙串凭证与离线兜底引擎。不碰磁盘写路径。
        .target(name: "RinseAI", dependencies: ["RinseContract"]),

        // 界面：状态、给人看的写法、设计系统、各区域的视图。不依赖 RinseBridge 与 RinseAI。
        .target(name: "RinseUI", dependencies: ["RinseContract"]),

        // 入口：把真实的内核与 AI 网关接到界面上；仅在 `RINSE_HOT_RELOAD=1` 时接入 InjectionLite。
        .executableTarget(
            name: "Rinse",
            dependencies: appDependencies,
            linkerSettings: appLinkerSettings
        ),

        .testTarget(name: "RinseContractTests", dependencies: ["RinseContract"]),
        .testTarget(
            name: "RinseBridgeTests",
            dependencies: ["RinseBridge", "RinseContract"],
            linkerSettings: rustLibraryLinkerSettings
        ),
        .testTarget(name: "RinseUITests", dependencies: ["RinseContract", "RinseUI"]),
    ]
)
