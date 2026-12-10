import RinseContract
import SwiftUI

/// 内存释放浮层：静态快照、分层勾选、温和退出与诚实前后对比。
struct MemoryDrainSheet: View {
    @Bindable var model: MemoryDrainModel
    @Binding var isPresented: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    private enum Metrics {
        static let width: CGFloat = 580
        static let maxHeight: CGFloat = 560
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.borderSubtle)
            content
            if showsFooter {
                Divider().overlay(Theme.borderSubtle)
                footer
            }
        }
        .frame(width: Metrics.width, height: Metrics.maxHeight)
        .background(Theme.surface)
        .interactiveDismissDisabled(model.phase == .draining)
        .task {
            if model.phase != .draining {
                await model.load()
            }
        }
    }

    private var showsFooter: Bool {
        switch model.phase {
        case .ready, .draining, .loading: true
        case .idle, .completed, .failed: false
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(alignment: .center, spacing: Theme.spacing12) {
                Text("释放内存")
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if let memory = model.snapshot?.memory {
                    pressureBadge(memory.pressure)
                }
                Button {
                    Task { await model.reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle())
                .disabled(model.phase == .loading || model.phase == .draining)
                .accessibilityLabel("重新读取内存快照")
            }

            if let memory = model.snapshot?.memory {
                Text(
                    "已用 \(DisplayFormat.byteCount(memory.usedBytes)) / \(DisplayFormat.byteCount(memory.totalBytes))（\(DisplayFormat.percent(memory.usedPercent))）"
                )
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            }

            if let headline = model.snapshot?.advice.headline {
                Text(headline)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing16)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            VStack(spacing: Theme.spacing12) {
                ProgressView()
                Text("正在读取进程足迹与窗口占用…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(Theme.spacing24)
        case .failed(let message):
            CenteredMessage(title: "读取内存快照失败", detail: message) {
                Image(systemName: "exclamationmark.triangle")
                    .font(Theme.fontMessageIcon)
                    .foregroundStyle(Theme.danger)
                    .accessibilityHidden(true)
            } accessory: {
                Button("重试") { Task { await model.load() } }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            MemoryDrainRows(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .draining:
            VStack(spacing: Theme.spacing12) {
                ProgressView()
                Text("正在温和退出所选应用…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Text("遇到未保存文档的应用会在 4 秒后跳过，绝不强杀。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(Theme.spacing24)
        case .completed(let result):
            MemoryDrainResultView(
                result: result,
                onRecheck: { Task { await model.reload() } },
                onDone: { isPresented = false },
                onActivate: { outcome in
                    model.activateApp(pid: outcome.primaryPID, bundleID: outcome.bundleID)
                }
            )
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.spacing12) {
            Text(
                "已选 \(model.selectedGroups.count) 项 · 预计释放约 \(DisplayFormat.byteCount(model.selectedFootprintBytes))"
            )
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textSecondary)
            .monospacedDigit()
            Spacer()
            Button("取消") { isPresented = false }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(model.phase == .draining)
            Button(
                model.selectedGroups.isEmpty
                    ? "温和退出"
                    : "温和退出 · \(DisplayFormat.byteCount(model.selectedFootprintBytes))"
            ) {
                Task { await model.executeDrain() }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(model.phase != .ready || model.selectedGroups.isEmpty)
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
        .background(Theme.surfaceSubtle)
    }

    private func pressureBadge(_ pressure: PressureLevel) -> some View {
        let tint: Color =
            switch pressure {
            case .normal: Theme.textSecondary
            case .warning: Theme.caution
            case .critical: Theme.danger
            case .unknown: Theme.textTertiary(for: contrast)
            }
        return Text(pressure.label)
            .font(Theme.fontMicro)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(Theme.surfaceRaised, in: Capsule())
    }
}
