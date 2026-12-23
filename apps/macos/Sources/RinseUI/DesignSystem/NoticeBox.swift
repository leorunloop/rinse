import SwiftUI

/// 语义提示块（Callout）：用于二次确认风险说明、只读边界提示与行内错误提醒。
enum NoticeTone {
    case info
    case caution
    case danger

    var tint: Color {
        switch self {
        case .info: Theme.accent
        case .caution: Theme.caution
        case .danger: Theme.danger
        }
    }

    var background: Color {
        switch self {
        case .info: Theme.accentSubtle
        case .caution: Theme.caution.opacity(Theme.tintFillOpacity)
        case .danger: Theme.danger.opacity(Theme.tintFillOpacity)
        }
    }
}

/// 统一语义提示块：左侧图标 + 标题/说明文案 + 可选右侧操作按钮。
struct NoticeBox<Accessory: View>: View {
    let tone: NoticeTone
    let icon: String
    var title: String? = nil
    let detail: String
    var showsBorder = true
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.colorSchemeContrast) private var contrast

    init(
        tone: NoticeTone,
        icon: String,
        title: String? = nil,
        detail: String,
        showsBorder: Bool = true,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) {
        self.tone = tone
        self.icon = icon
        self.title = title
        self.detail = detail
        self.showsBorder = showsBorder
        self.accessory = accessory
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        HStack(alignment: title == nil ? .center : .top, spacing: Theme.spacing8) {
            Image(systemName: icon)
                .font(Theme.fontInlineIcon)
                .foregroundStyle(tone.tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                if let title {
                    Text(title)
                        .font(Theme.fontCaption)
                        .foregroundStyle(tone == .caution ? Theme.caution : Theme.textPrimary)
                }
                Text(detail)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            accessory()
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.background, in: shape)
        .overlay {
            if showsBorder || contrast == .increased {
                shape.strokeBorder(
                    tone.tint.opacity(contrast == .increased ? 1 : Theme.tintBorderOpacity),
                    lineWidth: Theme.hairlineWidth
                )
            }
        }
    }
}

extension NoticeBox where Accessory == EmptyView {
    init(
        tone: NoticeTone,
        icon: String,
        title: String? = nil,
        detail: String,
        showsBorder: Bool = true
    ) {
        self.init(
            tone: tone,
            icon: icon,
            title: title,
            detail: detail,
            showsBorder: showsBorder
        ) {
            EmptyView()
        }
    }
}
