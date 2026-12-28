import AppKit
import RinseContract
import SwiftUI

/// 原生 `⌘,` 设置窗：默认档位、提示音、全局排除路径、定时只读扫描与关于信息。
package struct RinseSettingsView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var model: SettingsModel
    @State private var draftPath = ""
    private let shellPreferences: ShellPreferences
    private let fullDiskAccess: FullDiskAccess
    private let onOpenFDAGuide: (() -> Void)?
    private let updater: AppUpdateModel
    private let onOpenUpdateSheet: (() -> Void)?
    private let advisor: AdvisorViewModel?
    private let onOpenAdvisorProviders: (() -> Void)?

    @MainActor
    package init(
        engine: any RinseEngine,
        scheduleAgent: any ScheduleAgentManaging = NoopScheduleAgentManager(),
        onSaved: (@MainActor (RinseConfig) async -> Void)? = nil,
        onPendingPlanChanged: (@MainActor (PendingPlanSnapshot?) async -> Void)? = nil,
        shellPreferences: ShellPreferences? = nil,
        fullDiskAccess: FullDiskAccess = .unknown,
        onOpenFDAGuide: (() -> Void)? = nil,
        updater: AppUpdateModel? = nil,
        onOpenUpdateSheet: (() -> Void)? = nil,
        advisor: AdvisorViewModel? = nil,
        onOpenAdvisorProviders: (() -> Void)? = nil
    ) {
        self.shellPreferences = shellPreferences ?? ShellPreferences()
        self.fullDiskAccess = fullDiskAccess
        self.onOpenFDAGuide = onOpenFDAGuide
        self.updater = updater ?? AppUpdateModel()
        self.onOpenUpdateSheet = onOpenUpdateSheet
        self.advisor = advisor
        self.onOpenAdvisorProviders = onOpenAdvisorProviders
        _model = State(
            initialValue: SettingsModel(
                engine: engine,
                scheduleAgent: scheduleAgent,
                onSaved: onSaved,
                onPendingPlanChanged: onPendingPlanChanged
            )
        )
    }

    package var body: some View {
        Form {
            Section("清理") {
                Picker("默认档位", selection: $model.config.defaultPanel) {
                    ForEach(DefaultPanelPreference.selectableCases, id: \.self) { panel in
                        Text(panel.title).tag(panel)
                    }
                }
                Toggle("完成后播放提示音", isOn: $model.config.soundEnabled)
            }

            Section("菜单栏") {
                Toggle(
                    "在菜单栏显示 Rinse 图标",
                    isOn: Binding(
                        get: { shellPreferences.showMenuBarIcon },
                        set: { shellPreferences.showMenuBarIcon = $0 }
                    )
                )
                Toggle(
                    "关闭主窗口时驻留菜单栏",
                    isOn: Binding(
                        get: { shellPreferences.keepRunningInMenuBar },
                        set: { shellPreferences.keepRunningInMenuBar = $0 }
                    )
                )
                .disabled(!shellPreferences.showMenuBarIcon)
                if !shellPreferences.showMenuBarIcon {
                    Text("关闭菜单栏图标后，Rinse 不会驻留后台；关闭主窗口会直接退出进程。")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
            }

            Section("权限") {
                HStack {
                    Text("完全磁盘访问")
                    Spacer()
                    Text(fullDiskAccess.label)
                        .foregroundStyle(fdaStatusTint)
                }
                Button("查看权限引导…") {
                    onOpenFDAGuide?()
                }
                .disabled(onOpenFDAGuide == nil)
                Text("Rinse 只用该权限读取受保护目录；扫描只读，清理仍可撤销，零网络上传。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }

            Section("全局排除路径") {
                HStack {
                    TextField("绝对路径或 ~/ 开头的路径", text: $draftPath)
                        .onSubmit(addDraftPath)
                    Button("添加文件夹…", action: chooseFolder)
                    Button("添加", action: addDraftPath)
                        .disabled(draftPath.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if model.config.excludedPaths.isEmpty {
                    Text("尚未排除任何路径")
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                } else {
                    ForEach(model.config.excludedPaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("移除") { model.removeExcludedPath(path) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                Text("清理与空间扫描都会跳过这些路径及其子项。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }

            Section("定时只读扫描") {
                Toggle("启用", isOn: $model.config.schedule.enabled)
                Stepper(
                    "间隔 \(model.config.schedule.intervalHours) 小时",
                    value: $model.config.schedule.intervalHours,
                    in: 24...720,
                    step: 24
                )
                Picker("扫描档位", selection: $model.config.schedule.panel) {
                    ForEach(DefaultPanelPreference.selectableCases, id: \.self) { panel in
                        Text(panel.title).tag(panel)
                    }
                }
                Text("后台只读扫描，只生成待处理摘要，绝不会自动删除文件。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Text("代理状态：\(agentStateText)")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Text(pendingSummaryText)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Button(model.isRunningOnce ? "试跑中…" : "立即后台试跑一次") {
                    Task { await model.runOnceNow() }
                }
                .disabled(model.isRunningOnce || model.isSaving || model.isLoading)
            }

            if let advisor {
                AdvisorSettingsSections(
                    advisor: advisor,
                    onOpenProvidersManager: onOpenAdvisorProviders
                )
            }

            aboutSection

            if let error = model.error {
                HStack(spacing: Theme.spacing8) {
                    Text(error)
                        .foregroundStyle(Theme.danger)
                    Button("恢复默认") { model.resetToDefault() }
                        .buttonStyle(.borderless)
                }
            }

            HStack {
                Spacer()
                Button(model.isSaving ? "保存中…" : "保存") {
                    Task { await model.save() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isSaving || model.isLoading)
            }
        }
        .formStyle(.grouped)
        .frame(width: Theme.settingsWindowWidth)
        .task { await model.load() }
    }

    private var aboutSection: some View {
        Section("关于") {
            HStack {
                Text("当前版本")
                Spacer()
                Text(AppVersion.settingsDisplayText)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            HStack(spacing: Theme.spacing8) {
                Button("检查更新") {
                    Task { await updater.checkForUpdates() }
                }
                .disabled(updater.isBusy)
                Spacer()
                updateInlineStatus
            }
            if let releasesURL = AppVersion.releasesURL {
                Link("前往 GitHub Releases", destination: releasesURL)
            }
            Text("启动时静默向 GitHub 只读查询最新版本（每 24 小时一次），不上传本地信息。")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
    }

    @ViewBuilder private var updateInlineStatus: some View {
        switch updater.state {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: Theme.spacing6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在检查…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
            }
        case .upToDate(_, let latest):
            Text("已是最新版本（\(latest)）")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        case .developmentBuild(let info):
            HStack(spacing: Theme.spacing8) {
                Text("当前为开发版，最新正式版 \(info.latestVersion)")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Button("查看详情") { openUpdateSheet() }
                    .buttonStyle(.borderless)
            }
        case .available(let info):
            HStack(spacing: Theme.spacing8) {
                Text("发现新版本 \(info.latestVersion)")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.accent)
                Button("查看并下载") { openUpdateSheet() }
                    .buttonStyle(.borderless)
            }
        case .downloading(let info, _):
            HStack(spacing: Theme.spacing8) {
                Text("正在下载 \(info.latestVersion)…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Button("查看进度") { openUpdateSheet() }
                    .buttonStyle(.borderless)
            }
        case .verifying(let info):
            HStack(spacing: Theme.spacing8) {
                Text("正在校验 \(info.latestVersion)…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Button("查看进度") { openUpdateSheet() }
                    .buttonStyle(.borderless)
            }
        case .downloaded(let info, _):
            HStack(spacing: Theme.spacing8) {
                Text("安装包已就绪（\(info.latestVersion)）")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.safe)
                Button(updater.canInstallInPlace ? "安装并重启" : "打开安装") { openUpdateSheet() }
                    .buttonStyle(.borderless)
            }
        case .installing(let info, _):
            HStack(spacing: Theme.spacing6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在安装 \(info.latestVersion)…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
            }
        case .failed(let message, _):
            Text(message)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.danger)
                .lineLimit(2)
        }
    }

    private func openUpdateSheet() {
        if let onOpenUpdateSheet {
            onOpenUpdateSheet()
        } else {
            updater.presentSheet()
        }
    }

    private func addDraftPath() {
        model.addExcludedPath(draftPath)
        draftPath = ""
    }

    private var agentStateText: String {
        switch model.scheduleAgentState {
        case .disabled: "未启用"
        case .active: "已启用"
        case .unavailable(let reason): reason
        case .failed(let message): "同步失败：\(message)"
        }
    }

    private var fdaStatusTint: Color {
        switch fullDiskAccess {
        case .granted: Theme.accent
        case .denied: Theme.caution
        case .unknown: Theme.textTertiary(for: contrast)
        }
    }

    private var pendingSummaryText: String {
        guard let plan = model.pendingPlan else { return "尚无后台扫描摘要" }
        if let lastError = plan.lastError {
            return "上次扫描失败：\(lastError)"
        }
        let date = Date(timeIntervalSince1970: TimeInterval(plan.runAtUnix))
        let time = date.formatted(date: .abbreviated, time: .shortened)
        return "上次扫描：\(time) · 约 \(DisplayFormat.byteCount(plan.reclaimableBytes))"
    }

    /// 使用原生文件夹选择器加入排除路径。
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "排除"
        panel.message = "选择清理与空间扫描都要跳过的文件夹"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            model.addExcludedPath(url.path)
        }
    }
}
