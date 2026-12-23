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

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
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
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
        if newWindow == nil {
            emitHover(false, async: true)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            emitHover(false, async: true)
            return
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowResignKey),
            name: NSWindow.didResignKeyNotification,
            object: window
        )
        if !bounds.isEmpty, !visibleRect.isEmpty {
            syncHoverState(async: true)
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

    private func syncHoverState(async: Bool) {
        if async {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.emitHover(self.isPointerInside(), async: false)
            }
        } else {
            emitHover(isPointerInside(), async: false)
        }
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
