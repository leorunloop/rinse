import RinseContract
import SwiftUI

/// 原生 `⌘,` 设置窗中的 AI 顾问分组：保留轻量开关与引擎切换，复杂供应商编辑跳转至主窗口二级子页。
struct AdvisorSettingsSections: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Bindable var advisor: AdvisorViewModel
    let onOpenProvidersManager: (() -> Void)?
    @State private var copiedMCPConfig = false

    var body: some View {
        Section("AI 顾问") {
            if advisor.config.providers.isEmpty {
                HStack {
                    Text("当前模型")
                    Spacer()
                    Text("尚未配置")
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                Picker(
                    "当前模型",
                    selection: Binding(
                        get: { advisor.config.activeProviderID },
                        set: { advisor.selectActiveProvider($0) }
                    )
                ) {
                    ForEach(advisor.config.providers) { provider in
                        Text(providerLabel(provider)).tag(provider.id)
                    }
                }

                HStack {
                    Text("已配置供应商")
                    Spacer()
                    Text("\(advisor.config.providers.count) 个")
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Button("在主窗口管理模型与供应商…") {
                onOpenProvidersManager?()
            }
            .disabled(onOpenProvidersManager == nil)
        }

        Section("隐私与安全护栏") {
            Toggle(
                "脱敏主目录路径（将真实用户名替换为 ~）",
                isOn: Binding(
                    get: { advisor.config.privacy.maskHomePath },
                    set: { next in advisor.updateConfig { $0.privacy.maskHomePath = next } }
                )
            )
            Toggle(
                "发送前预览脱敏摘要",
                isOn: Binding(
                    get: { advisor.config.privacy.previewPayloadBeforeSend },
                    set: { next in
                        advisor.updateConfig { $0.privacy.previewPayloadBeforeSend = next }
                    }
                )
            )
            Toggle(
                "允许读取近期 .ips 崩溃日志头部",
                isOn: Binding(
                    get: { advisor.config.privacy.includeCrashLogHeaders },
                    set: { next in
                        advisor.updateConfig { $0.privacy.includeCrashLogHeaders = next }
                    }
                )
            )
            Text("API Key 仅存于本机 macOS 钥匙串，永不写入配置文件，永不上传文件内容。")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }

        Section("外部接入") {
            Toggle(
                "只读 MCP 服务（rinse mcp --read-only）",
                isOn: Binding(
                    get: { advisor.config.mcpReadOnlyEnabled },
                    set: { next in advisor.updateConfig { $0.mcpReadOnlyEnabled = next } }
                )
            )
            HStack {
                Text("Claude Desktop / Cursor 配置片段")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button(copiedMCPConfig ? "已复制" : "复制配置") {
                    copyMCPConfigSnippet()
                }
            }
        }
    }

    private func providerLabel(_ provider: AIProviderConfig) -> String {
        provider.modelID.isEmpty
            ? provider.displayName
            : "\(provider.displayName) · \(provider.modelID)"
    }

    private func copyMCPConfigSnippet() {
        let snippet = """
            {
              "mcpServers": {
                "rinse": {
                  "command": "rinse",
                  "args": ["mcp", "--read-only"]
                }
              }
            }
            """
        Clipboard.copy(snippet)
        copiedMCPConfig = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedMCPConfig = false
        }
    }
}
