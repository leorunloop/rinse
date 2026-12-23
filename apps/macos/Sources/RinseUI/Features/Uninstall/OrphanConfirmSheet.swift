import RinseContract
import SwiftUI

/// 孤立残留二次确认：明确当前分组、条数、系统域提权与可撤销说明。
struct OrphanConfirmSheet: View {
    let orphans: OrphanModel
    @Binding var isPresented: Bool
    let onConfirm: () -> Void

    private var adminCount: Int {
        orphans.checkedItems.filter(\.requiresAdmin).count
    }

    var body: some View {
        ConfirmSheetScaffold(
            title: "将「\(groupName)」的 \(orphans.checkedItems.count) 项孤立残留移入废纸篓？",
            honestyNote: "所有文件将移入系统废纸篓，不会永久删除；完成后可一键撤销。",
            confirmLabel: "确认移入废纸篓",
            confirmDisabled: orphans.checkedItems.isEmpty,
            onCancel: { isPresented = false },
            onConfirm: {
                isPresented = false
                onConfirm()
            }
        ) {
            summary
            NoticeBox(
                tone: .caution,
                icon: "exclamationmark.triangle.fill",
                title: "请确认这些路径不再被任何软件或工具链使用",
                detail: "孤立残留按反向域名与目录名推断，可能属于仍在使用中的命令行工具、共享库或旧版本应用。"
            )
            if adminCount > 0 {
                NoticeBox(
                    tone: .caution,
                    icon: "lock.fill",
                    title: "包含 \(adminCount) 项系统域条目",
                    detail: "确认后将弹出一次系统管理员密码 / Touch ID 授权。"
                )
            }
        }
    }

    private var groupName: String {
        orphans.selectedGroup?.inferredName ?? "当前分组"
    }

    private var summary: some View {
        HStack(spacing: Theme.spacing12) {
            Text(groupName)
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textPrimary)
            Text("\(orphans.checkedItems.count) 项")
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textPrimary)
            Text(UninstallFormat.byteCount(orphans.checkedBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Spacer()
        }
        .padding(Theme.spacing12)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}
