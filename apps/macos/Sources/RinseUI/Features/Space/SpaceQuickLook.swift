import AppKit
import QuickLook
import QuickLookUI

/// 空间页的轻量 Quick Look、Finder 与剪贴板桥接。
@MainActor
enum SpaceQuickLook {
    private static let coordinator = Coordinator()
    private static var currentPath: String?

    /// 切换选中路径的原生 Quick Look 预览。
    static func toggle(path: String) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, currentPath == path {
            panel.orderOut(nil)
            currentPath = nil
            return
        }
        coordinator.url = URL(fileURLWithPath: path)
        currentPath = path
        if panel.isVisible {
            panel.reloadData()
            return
        }
        panel.dataSource = coordinator
        panel.delegate = coordinator
        panel.makeKeyAndOrderFront(nil)
    }

    /// 面板可见时刷新为新的高亮路径。
    static func updateIfVisible(path: String) {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible, currentPath != path else {
            return
        }
        coordinator.url = URL(fileURLWithPath: path)
        currentPath = path
        panel.reloadData()
    }

    /// 在 Finder 中显示并选中该路径。
    static func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// 复制完整路径。
    static func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    private final class Coordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
        var url: URL?

        func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
            url == nil ? 0 : 1
        }

        func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
            url as NSURL?
        }
    }
}
