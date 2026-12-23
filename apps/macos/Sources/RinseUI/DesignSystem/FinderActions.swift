import AppKit
import Foundation

/// 统一的系统访达与废纸篓跳转动作，消除各模块重复构造 `.Trash` 路径与混用新旧 `NSWorkspace` API。
@MainActor
enum FinderActions {
    static func openTrash() {
        let url =
            FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
        NSWorkspace.shared.open(url)
    }

    static func reveal(path: String) {
        reveal(url: URL(fileURLWithPath: path))
    }

    static func reveal(url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// 统一的系统剪贴板写入入口，消除各模块重复调用 `NSPasteboard.general`。
@MainActor
enum Clipboard {
    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        _ = pasteboard.setString(text, forType: .string)
    }
}
