import AppKit
import SwiftUI

extension View {
    /// 基于 AppKit `NSTrackingArea` 的可靠悬停检测。
    ///
    /// 解决 macOS SwiftUI 原生 `.onHover` 在快速划过相邻行、嵌套悬停区、滚动或窗口失焦时
    /// 容易丢失退出事件导致高亮粘连的问题。
    func onReliableHover(perform action: @escaping (Bool) -> Void) -> some View {
        background(ReliableHoverRepresentable(onHover: action))
            .onDisappear { action(false) }
    }
}

extension Optional where Wrapped: Equatable {
    /// 父容器单选托管悬停状态：移入设为当前 ID，移出仅在仍指向自身时清空，避免覆盖相邻行的新悬停态。
    mutating func updateHover(_ id: Wrapped, isHovered: Bool) {
        if isHovered {
            self = id
        } else if self == id {
            self = nil
        }
    }
}

private struct ReliableHoverRepresentable: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> HoverTrackingNSView {
        let view = HoverTrackingNSView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: HoverTrackingNSView, context: Context) {
        nsView.onHover = onHover
    }
}

private final class HoverTrackingNSView: NSView {
    var onHover: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isObservingResignKey = false

    deinit {
        stopObservingResignKey()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` 会自动跟随可见区域，无需在滚动期间反复拆建 NSTrackingArea。
        guard trackingArea == nil else { return }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .activeInKeyWindow,
            .inVisibleRect,
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopObservingResignKey()
        if newWindow == nil {
            emitHover(false, async: true)
        }
    }

    override func layout() {
        super.layout()
        if isHovered && !isPointerInside() {
            emitHover(false, async: true)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isPointerInside(windowLocation: event.locationInWindow) else {
            emitHover(false, async: false)
            return
        }
        emitHover(true, async: false)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        emitHover(false, async: false)
    }

    @objc private func handleWindowResignKey() {
        emitHover(false, async: false)
    }

    private func startObservingResignKey() {
        guard !isObservingResignKey, let window else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowResignKey),
            name: NSWindow.didResignKeyNotification,
            object: window
        )
        isObservingResignKey = true
    }

    private func stopObservingResignKey() {
        guard isObservingResignKey else { return }
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
        isObservingResignKey = false
    }

    private func isPointerInside(windowLocation: NSPoint? = nil) -> Bool {
        guard let window, window.isKeyWindow, !bounds.isEmpty, !visibleRect.isEmpty else {
            return false
        }
        let point = windowLocation ?? window.mouseLocationOutsideOfEventStream
        let location = convert(point, from: nil)
        return visibleRect.contains(location)
    }

    private func emitHover(_ hovered: Bool, async: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        if hovered {
            startObservingResignKey()
        } else {
            stopObservingResignKey()
        }
        guard let onHover else { return }
        if async {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isHovered == hovered else { return }
                self.onHover?(hovered)
            }
        } else {
            onHover(hovered)
        }
    }
}
