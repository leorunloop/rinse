import SwiftUI

/// 顶栏：产品名、完全磁盘访问状态、「重新读取」。
struct HeaderBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text("RINSE")
                    .font(Theme.fontTitle)
                    .tracking(3)
                    .foregroundStyle(Theme.textPrimary)
                Text("Mac 清理与冲净 · M1 只读扫描")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            fullDiskAccessBadge
            Button("重新读取") { model.refreshStatus() }
                .buttonStyle(GhostButtonStyle())
        }
    }

    private var fullDiskAccessBadge: some View {
        HStack(spacing: Theme.spacing8) {
            StatusDot(color: fullDiskAccessTint, diameter: 6)
            Text("完全磁盘访问：\(fullDiskAccessText)")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: Theme.hairlineWidth))
    }

    private var fullDiskAccessText: String {
        switch model.status?.fullDiskAccess {
        case .granted: return "已开启"
        case .denied: return "未开启"
        case .unknown: return "未知"
        case nil: return model.statusError == nil ? "读取中" : "未知"
        }
    }

    private var fullDiskAccessTint: Color {
        switch model.status?.fullDiskAccess {
        case .granted: return Theme.accent
        case .denied: return Theme.caution
        case .unknown, nil: return Theme.textTertiary
        }
    }
}
