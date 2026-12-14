import AppKit
import RinseContract
import SwiftUI

/// 原生 `⌘,` 设置窗：默认档位、提示音、全局排除路径与定时只读扫描。
package struct RinseSettingsView: View {
    @State private var model: SettingsModel
    @State private var draftPath = ""

    package init(
        engine: any RinseEngine,
        onSaved: (@MainActor (RinseConfig) async -> Void)? = nil
    ) {
        _model = State(initialValue: SettingsModel(engine: engine, onSaved: onSaved))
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
                        .foregroundStyle(Theme.textTertiary)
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
                    .foregroundStyle(Theme.textTertiary)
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
                Text("仅保存定时扫描配置；后台调度将在后续版本接入，当前不会自行运行。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }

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

    private func addDraftPath() {
        model.addExcludedPath(draftPath)
        draftPath = ""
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
