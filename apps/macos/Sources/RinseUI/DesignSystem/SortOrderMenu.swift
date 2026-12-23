import SwiftUI

/// 统一的列表排序下拉菜单：双箭头图标 + 当前排序文案 + 勾选标记。
struct SortOrderMenu<Option: CaseIterable & Identifiable & Equatable>: View {
    @Binding var selection: Option
    let label: (Option) -> String

    var body: some View {
        Menu {
            ForEach(Array(Option.allCases)) { option in
                Button {
                    selection = option
                } label: {
                    if selection == option {
                        Label(label(option), systemImage: "checkmark")
                    } else {
                        Text(label(option))
                    }
                }
            }
        } label: {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: "arrow.up.arrow.down")
                Text(label(selection))
            }
            .font(Theme.fontMicro)
            .foregroundStyle(Theme.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
