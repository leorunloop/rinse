import AppKit
import Darwin
import Foundation

/// 自动覆盖安装与重启能力协议，便于单元测试替换。
package protocol AppUpdateInstalling: Sendable {
    /// 当前运行实例是否支持原地覆盖安装（须为可写卷上的 `.app` 包，非开发态或只读镜像）。
    var canInstallInPlace: Bool { get }
    /// 静默解包、校验签名与 Bundle ID，并在后台拉起原子替换脚本后退出当前进程以重启新版。
    func installAndRelaunch(packageURL: URL) async throws
}

/// 自动安装阶段的本地化错误。
package enum AppUpdateInstallError: LocalizedError, Equatable, Sendable {
    case unsupportedRuntime
    case unsupportedPackageFormat
    case mountFailed(String)
    case extractFailed(String)
    case appBundleNotFound
    case bundleIdentifierMismatch(expected: String, actual: String?)
    case codeSignatureInvalid(String)
    case authorizationCancelled
    case helperLaunchFailed(String)

    package var errorDescription: String? {
        switch self {
        case .unsupportedRuntime:
            "当前运行位置不支持原地自动安装，请使用「打开安装包」手动完成。"
        case .unsupportedPackageFormat:
            "暂不支持自动安装此格式的安装包，请点击「在访达中显示」手动安装。"
        case .mountFailed(let detail):
            "静默挂载安装包失败：\(detail)"
        case .extractFailed(let detail):
            "解压新版本失败：\(detail)"
        case .appBundleNotFound:
            "安装包内未找到 Rinse.app，请前往 GitHub 发布页手动下载。"
        case .bundleIdentifierMismatch(let expected, let actual):
            "安装包应用标识不匹配（期望 \(expected)，实际 \(actual ?? "缺失")），已中止安装。"
        case .codeSignatureInvalid(let detail):
            "新版本完整性签名校验未通过：\(detail)"
        case .authorizationCancelled:
            "已取消管理员授权，未替换当前应用。"
        case .helperLaunchFailed(let detail):
            "启动自动替换进程失败：\(detail)"
        }
    }
}

/// 基于系统工具（`hdiutil` / `ditto` / `codesign`）的原地原子替换安装器。
package struct SystemAppUpdateInstaller: AppUpdateInstalling {
    private let targetBundleURL: URL
    private let expectedBundleID: String
    private let currentPID: Int32
    private let terminateApp: @MainActor @Sendable () -> Void

    package init(
        targetBundleURL: URL = Bundle.main.bundleURL,
        expectedBundleID: String = Bundle.main.bundleIdentifier ?? "io.rinse.app",
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        terminateApp: @escaping @MainActor @Sendable () -> Void = {
            SystemAppUpdateInstaller.terminateCurrentApp()
        }
    ) {
        self.targetBundleURL = targetBundleURL
        self.expectedBundleID = expectedBundleID
        self.currentPID = currentPID
        self.terminateApp = terminateApp
    }

    @MainActor
    private static func terminateCurrentApp() {
        for window in NSApplication.shared.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
            window.orderOut(nil)
        }
        NSApplication.shared.terminate(nil)
        // 若 AppKit 因模态弹窗或菜单栏驻留拦截退出，短延迟后兜底结束旧进程以便替换脚本接管。
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) {
            Darwin.exit(0)
        }
    }

    package var canInstallInPlace: Bool {
        let resolved = targetBundleURL.resolvingSymlinksInPath()
        guard resolved.pathExtension.lowercased() == "app" else { return false }
        if resolved.path.contains("/AppTranslocation/") { return false }
        let values = try? resolved.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return values?.volumeIsReadOnly != true
    }

    package func installAndRelaunch(packageURL: URL) async throws {
        guard canInstallInPlace else {
            throw AppUpdateInstallError.unsupportedRuntime
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        var handoffSucceeded = false
        defer {
            if !handoffSucceeded {
                try? FileManager.default.removeItem(at: stagingDir)
            }
        }

        let stagedAppURL = try await Task.detached(priority: .userInitiated) {
            try Self.prepareStagedApp(
                packageURL: packageURL,
                stagingDir: stagingDir,
                expectedBundleID: expectedBundleID
            )
        }.value

        let scriptURL = try writeSwapScript(in: stagingDir)
        let targetPath = targetBundleURL.resolvingSymlinksInPath().path
        let needsElevation = !isDirectlyWritable(targetPath: targetPath)

        try await Task.detached(priority: .userInitiated) {
            if needsElevation {
                try Self.launchElevatedHelper(
                    scriptURL: scriptURL,
                    pid: currentPID,
                    targetPath: targetPath,
                    stagedAppPath: stagedAppURL.path,
                    stagingDirPath: stagingDir.path
                )
            } else {
                try Self.launchDirectHelper(
                    scriptURL: scriptURL,
                    pid: currentPID,
                    targetPath: targetPath,
                    stagedAppPath: stagedAppURL.path,
                    stagingDirPath: stagingDir.path
                )
            }
        }.value

        handoffSucceeded = true
        await MainActor.run {
            terminateApp()
        }
    }

    private func isDirectlyWritable(targetPath: String) -> Bool {
        let fm = FileManager.default
        let parentPath = URL(fileURLWithPath: targetPath).deletingLastPathComponent().path
        return fm.isWritableFile(atPath: parentPath) && fm.isWritableFile(atPath: targetPath)
    }

    private func writeSwapScript(in stagingDir: URL) throws -> URL {
        let scriptURL = stagingDir.appendingPathComponent("swap-and-relaunch.sh")
        let script = """
            #!/bin/sh
            set -e
            PID="$1"
            TARGET="$2"
            STAGED="$3"
            STAGING_DIR="$4"
            BACKUP="${TARGET}.rinse-backup.$$"
            i=0
            while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 100 ]; do
                sleep 0.1
                i=$((i + 1))
            done
            if [ -e "$TARGET" ]; then
                mv "$TARGET" "$BACKUP"
            fi
            if mv "$STAGED" "$TARGET"; then
                rm -rf "$BACKUP"
                /usr/bin/open -n "$TARGET"
                rm -rf "$STAGING_DIR"
            else
                if [ -e "$BACKUP" ] && [ ! -e "$TARGET" ]; then
                    mv "$BACKUP" "$TARGET"
                fi
                rm -rf "$STAGING_DIR"
                exit 1
            fi
            """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    private static func prepareStagedApp(
        packageURL: URL,
        stagingDir: URL,
        expectedBundleID: String
    ) throws -> URL {
        let ext = packageURL.pathExtension.lowercased()
        let stagedAppURL: URL
        switch ext {
        case "dmg":
            stagedAppURL = try extractFromDMG(packageURL: packageURL, stagingDir: stagingDir)
        case "zip":
            stagedAppURL = try extractFromZIP(packageURL: packageURL, stagingDir: stagingDir)
        default:
            throw AppUpdateInstallError.unsupportedPackageFormat
        }

        try verifyBundleIdentifier(at: stagedAppURL, expected: expectedBundleID)
        try verifyCodeSignature(at: stagedAppURL)
        clearQuarantine(at: stagedAppURL)
        return stagedAppURL
    }

    private static func extractFromDMG(packageURL: URL, stagingDir: URL) throws -> URL {
        let attach = try runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-noverify", "-plist", packageURL.path]
        )
        guard attach.exitCode == 0, let mountPoint = parseMountPoint(from: attach.stdout) else {
            throw AppUpdateInstallError.mountFailed(attach.errorSummary)
        }
        defer {
            let detach = try? runProcess(
                executable: "/usr/bin/hdiutil",
                arguments: ["detach", mountPoint.path, "-quiet"]
            )
            if detach?.exitCode != 0 {
                _ = try? runProcess(
                    executable: "/usr/bin/hdiutil",
                    arguments: ["detach", mountPoint.path, "-force", "-quiet"]
                )
            }
        }

        guard let mountedApp = findAppBundle(in: mountPoint) else {
            throw AppUpdateInstallError.appBundleNotFound
        }
        let destination = stagingDir.appendingPathComponent(mountedApp.lastPathComponent, isDirectory: true)
        let copy = try runProcess(
            executable: "/usr/bin/ditto",
            arguments: [mountedApp.path, destination.path]
        )
        guard copy.exitCode == 0 else {
            throw AppUpdateInstallError.extractFailed(copy.errorSummary)
        }
        return destination
    }

    private static func extractFromZIP(packageURL: URL, stagingDir: URL) throws -> URL {
        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let unzip = try runProcess(
            executable: "/usr/bin/ditto",
            arguments: ["-x", "-k", packageURL.path, extractDir.path]
        )
        guard unzip.exitCode == 0 else {
            throw AppUpdateInstallError.extractFailed(unzip.errorSummary)
        }
        guard let extractedApp = findAppBundle(in: extractDir) else {
            throw AppUpdateInstallError.appBundleNotFound
        }
        return extractedApp
    }

    private static func findAppBundle(in directory: URL) -> URL? {
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else { return nil }
        let apps = entries.filter { $0.pathExtension.lowercased() == "app" }
        return apps.first { $0.lastPathComponent == "Rinse.app" } ?? apps.first
    }

    private static func verifyBundleIdentifier(at appURL: URL, expected: String) throws {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let object = try PropertyListSerialization.propertyList(from: data, format: nil)
        let actual = (object as? [String: Any])?["CFBundleIdentifier"] as? String
        guard actual == expected else {
            throw AppUpdateInstallError.bundleIdentifierMismatch(expected: expected, actual: actual)
        }
    }

    private static func verifyCodeSignature(at appURL: URL) throws {
        let result = try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path]
        )
        guard result.exitCode == 0 else {
            throw AppUpdateInstallError.codeSignatureInvalid(result.errorSummary)
        }
    }

    private static func clearQuarantine(at appURL: URL) {
        _ = try? runProcess(
            executable: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", appURL.path]
        )
    }

    private static func launchDirectHelper(
        scriptURL: URL,
        pid: Int32,
        targetPath: String,
        stagedAppPath: String,
        stagingDirPath: String
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path, "\(pid)", targetPath, stagedAppPath, stagingDirPath]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw AppUpdateInstallError.helperLaunchFailed(error.localizedDescription)
        }
    }

    private static func launchElevatedHelper(
        scriptURL: URL,
        pid: Int32,
        targetPath: String,
        stagedAppPath: String,
        stagingDirPath: String
    ) throws {
        let command = [
            "/usr/bin/nohup",
            "/bin/sh",
            shellQuoted(scriptURL.path),
            "\(pid)",
            shellQuoted(targetPath),
            shellQuoted(stagedAppPath),
            shellQuoted(stagingDirPath),
            "</dev/null >/dev/null 2>&1 &",
        ].joined(separator: " ")
        let escaped =
            command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
        let result = try runProcess(executable: "/usr/bin/osascript", arguments: ["-e", appleScript])
        guard result.exitCode == 0 else {
            if result.stderr.contains("-128") || result.stderr.localizedCaseInsensitiveContains("cancel") {
                throw AppUpdateInstallError.authorizationCancelled
            }
            throw AppUpdateInstallError.helperLaunchFailed(result.errorSummary)
        }
    }

    private static func shellQuoted(_ raw: String) -> String {
        "'\(raw.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func parseMountPoint(from plistData: Data) -> URL? {
        guard
            let object = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
            let root = object as? [String: Any],
            let entities = root["system-entities"] as? [[String: Any]]
        else { return nil }
        for entity in entities {
            if let path = entity["mount-point"] as? String, !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return nil
    }

    private struct ProcessOutput {
        let exitCode: Int32
        let stdout: Data
        let stderr: String

        var errorSummary: String {
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "退出码 \(exitCode)" : trimmed
        }
    }

    private final class PipeDataBox: @unchecked Sendable {
        var data = Data()
    }

    private static func runProcess(executable: String, arguments: [String]) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()

        let stdoutBox = PipeDataBox()
        let stderrBox = PipeDataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        process.waitUntilExit()
        group.wait()
        let stderr = String(data: stderrBox.data, encoding: .utf8) ?? ""
        return ProcessOutput(exitCode: process.terminationStatus, stdout: stdoutBox.data, stderr: stderr)
    }
}
