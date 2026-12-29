import AppKit
import SwiftUI

extension View {
    /// 基于 AppKit `NSTrackingArea` 的可靠悬停检测。
    ///
    /// 解决 macOS SwiftUI 原生 `.onHover` 在快速划过相邻行、嵌套悬停区、滚动或窗口失焦时
    /// 容易丢失退出事件导致高亮粘连的问题；滚动期间（同时覆盖触控板与外接鼠标滚轮）自动抑制悬停派发。
    @ViewBuilder
    func onReliableHover(isEnabled: Bool = true, perform action: @escaping (Bool) -> Void) -> some View {
        if isEnabled {
            background(ReliableHoverRepresentable(onHover: action))
                .onDisappear { action(false) }
        } else {
            self
        }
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

/// 按 `NSScrollView` 共享一份滚动状态监听，同时捕获触控板 liveScroll 与外接鼠标滚轮 bounds 变化，
/// 避免每行重复订阅 `NotificationCenter`。
@MainActor
private final class ScrollActivityMonitor {
    private static var monitors: [ObjectIdentifier: ScrollActivityMonitor] = [:]
    private static let wheelIdleDelay: TimeInterval = 0.12

    private let scrollViewID: ObjectIdentifier
    private weak var scrollView: NSScrollView?
    private var listeners = NSHashTable<HoverTrackingNSView>.weakObjects()
    private var isLiveScrolling = false
    private var idleWorkItem: DispatchWorkItem?
    private(set) var isScrolling = false

    static func register(_ view: HoverTrackingNSView, in scrollView: NSScrollView) -> ScrollActivityMonitor {
        pruneStaleMonitors()
        let id = ObjectIdentifier(scrollView)
        let monitor =
            monitors[id]
            ?? {
                let created = ScrollActivityMonitor(scrollView: scrollView, id: id)
                monitors[id] = created
                return created
            }()
        monitor.listeners.add(view)
        return monitor
    }

    private static func pruneStaleMonitors() {
        let stale = monitors.values.filter { $0.scrollView == nil || $0.listeners.allObjects.isEmpty }
        for monitor in stale {
            monitor.tearDown()
        }
    }

    private init(scrollView: NSScrollView, id: ObjectIdentifier) {
        self.scrollView = scrollView
        self.scrollViewID = id
        scrollView.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleLiveScrollStart),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scrollView
        )
        center.addObserver(
            self,
            selector: #selector(handleLiveScrollEnd),
            name: NSScrollView.didEndLiveScrollNotification,
            object: scrollView
        )
        center.addObserver(
            self,
            selector: #selector(handleBoundsDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    func unregister(_ view: HoverTrackingNSView) {
        listeners.remove(view)
        if listeners.allObjects.isEmpty {
            tearDown()
        }
    }

    private func tearDown() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
        NotificationCenter.default.removeObserver(self)
        Self.monitors.removeValue(forKey: scrollViewID)
    }

    @objc private func handleLiveScrollStart() {
        isLiveScrolling = true
        idleWorkItem?.cancel()
        idleWorkItem = nil
        beginScrollingIfNeeded()
    }

    @objc private func handleLiveScrollEnd() {
        isLiveScrolling = false
        endScrollingIfNeeded()
    }

    @objc private func handleBoundsDidChange() {
        beginScrollingIfNeeded()
        guard !isLiveScrolling else { return }
        idleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.endScrollingIfNeeded()
        }
        idleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wheelIdleDelay, execute: work)
    }

    private func beginScrollingIfNeeded() {
        guard !isScrolling else { return }
        isScrolling = true
        for view in listeners.allObjects {
            view.handleScrollStarted()
        }
    }

    private func endScrollingIfNeeded() {
        guard isScrolling else { return }
        isScrolling = false
        for view in listeners.allObjects {
            view.handleScrollEnded()
        }
    }
}

private final class HoverTrackingNSView: NSView {
    var onHover: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isObservingResignKey = false
    private weak var scrollMonitor: ScrollActivityMonitor?
    private weak var observedScrollView: NSScrollView?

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
            detachScrollMonitor()
            emitHover(false, async: true)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attachScrollMonitorIfNeeded()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachScrollMonitorIfNeeded()
    }

    override func layout() {
        super.layout()
        if isHovered && !(scrollMonitor?.isScrolling ?? false) && !isPointerInside() {
            emitHover(false, async: true)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !(scrollMonitor?.isScrolling ?? false) else { return }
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

    func handleScrollStarted() {
        if isHovered {
            emitHover(false, async: true)
        }
    }

    func handleScrollEnded() {
        if isPointerInside() {
            emitHover(true, async: true)
        }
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

    private func attachScrollMonitorIfNeeded() {
        let scrollView = enclosingScrollView
        guard observedScrollView !== scrollView else { return }
        detachScrollMonitor()
        guard let scrollView else { return }
        observedScrollView = scrollView
        scrollMonitor = ScrollActivityMonitor.register(self, in: scrollView)
    }

    private func detachScrollMonitor() {
        scrollMonitor?.unregister(self)
        scrollMonitor = nil
        observedScrollView = nil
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
