import SwiftUI

/// 统一圆形多选勾选按钮：提供一致的悬停高亮、禁用态与 `.isSelected` 无障碍特征。
struct SelectionCircleButton: View {
    let isSelected: Bool
    var isIndeterminate = false
    var isEnabled = true
    var font: Font = Theme.fontCardIcon
    var frameSize: CGFloat? = nil
    /// 在高频滚动列表中可关闭内层悬停追踪，避免每行重复挂接第二个 `NSView`。
    var tracksHover = true
    let accessibilityLabel: String
    var helpText: String? = nil
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(font)
                .foregroundStyle(iconColor)
                .opacity(isEnabled ? 1 : Theme.disabledOpacity)
                .frame(width: frameSize, height: frameSize)
                .contentShape(Circle())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .disabled(!isEnabled)
        .onReliableHover(isEnabled: tracksHover) { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .help(helpText ?? "")
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityValue(isIndeterminate && !isSelected ? "部分已选" : "")
    }

    private var symbolName: String {
        if isSelected { return "checkmark.circle.fill" }
        if isIndeterminate { return "minus.circle.fill" }
        return "circle"
    }

    private var iconColor: Color {
        if !isEnabled {
            return Theme.textTertiary(for: contrast)
        }
        if isSelected || isIndeterminate {
            return Theme.accent
        }
        return isHovered ? Theme.accent : Theme.textTertiary(for: contrast)
    }
}
