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
            if model.phase == .ready {
                Divider().overlay(Theme.borderSubtle)
                systemCacheRow
            }
            if showsFooter {
                Divider().overlay(Theme.borderSubtle)
                footer
            }
        }
        .frame(width: Metrics.width, height: Metrics.maxHeight)
        .background(Theme.surface)
        .interactiveDismissDisabled(model.phase == .draining || model.resettingPID != nil)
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
                .disabled(
                    model.phase == .loading || model.phase == .draining
                        || model.resettingPID != nil
                )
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

            if let headline = model.diagnosticHeadline {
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
                Text(drainingMessage)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                if !model.selectedGroups.isEmpty {
                    Text("遇到未保存文档的应用会在 4 秒后跳过，绝不强杀。")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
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

    private var systemCacheRow: some View {
        Button {
            model.includeSystemCacheReclaim.toggle()
        } label: {
            HStack(alignment: .top, spacing: Theme.spacing8) {
                Image(
                    systemName: model.includeSystemCacheReclaim
                        ? "checkmark.square.fill" : "square"
                )
                .font(Theme.fontCardIcon)
                .foregroundStyle(
                    model.includeSystemCacheReclaim
                        ? Theme.accent : Theme.textTertiary(for: contrast)
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(
                        "同时回收系统可丢弃缓存（当前文件缓存 \(DisplayFormat.byteCount(fileCacheBytes))）"
                    )
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    Text("需一次管理员授权；不降低已用内存百分比，清理后短时间读盘可能稍慢。")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                Spacer(minLength: Theme.spacing8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.resettingPID != nil)
        .accessibilityLabel("同时回收系统可丢弃缓存")
        .accessibilityValue(model.includeSystemCacheReclaim ? "已勾选" : "未勾选")
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surfaceSubtle)
    }

    private var footer: some View {
        HStack(spacing: Theme.spacing12) {
            Text(footerSummary)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Spacer()
            Button("取消") { isPresented = false }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(model.phase == .draining || model.resettingPID != nil)
            Button(primaryActionTitle) {
                Task { await model.executeDrain() }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!model.canExecuteDrain)
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
        .background(Theme.surfaceSubtle)
    }

    private var fileCacheBytes: UInt64 {
        model.snapshot?.memory.fileCacheBytes ?? 0
    }

    private var drainingMessage: String {
        if !model.selectedGroups.isEmpty, model.includeSystemCacheReclaim {
            return "正在温和退出应用并回收系统缓存（如弹出系统授权框请确认）…"
        }
        if model.selectedGroups.isEmpty {
            return "正在回收系统缓存（如弹出系统授权框请确认）…"
        }
        return "正在温和退出所选应用…"
    }

    private var footerSummary: String {
        if model.selectedGroups.isEmpty {
            return model.includeSystemCacheReclaim
                ? "系统缓存回收 · 当前文件缓存 \(DisplayFormat.byteCount(fileCacheBytes))"
                : "尚未选择释放项"
        }
        let suffix = model.includeSystemCacheReclaim ? " · 含系统缓存" : ""
        return
            "已选 \(model.selectedGroups.count) 项 · 预计释放约 \(DisplayFormat.byteCount(model.selectedFootprintBytes))\(suffix)"
    }

    private var primaryActionTitle: String {
        let hasApps = !model.selectedGroups.isEmpty
        if hasApps, model.includeSystemCacheReclaim { return "退出应用并回收缓存" }
        if hasApps {
            return "温和退出 · \(DisplayFormat.byteCount(model.selectedFootprintBytes))"
        }
        return model.includeSystemCacheReclaim ? "回收系统缓存" : "温和退出"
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
