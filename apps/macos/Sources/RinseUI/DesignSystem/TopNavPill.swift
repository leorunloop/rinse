import AppKit
import QuartzCore
import SwiftUI

/// 52pt 统一顶栏中的四段胶囊导航：概览 / 清理 / 卸载 / 空间。
///
/// 底层采用原生 AppKit `CALayer` + `CASpringAnimation` 驱动纯白陶瓷滑块：
/// 点击后立即经 `CATransaction.flush()` 将弹簧位移提交至 WindowServer 渲染进程，
/// 滑块在 GPU 侧按屏幕原生刷新率独立滑行，彻底免疫 SwiftUI 切页建树带来的主线程卡顿。
struct TopNavPill: View {
    let selection: AppRoute
    let isScanning: Bool
    var isSpaceScanning = false
    let onSelect: (AppRoute) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TopNavPillRepresentable(
            selection: selection,
            isScanning: isScanning,
            isSpaceScanning: isSpaceScanning,
            reduceMotion: reduceMotion,
            contrast: contrast,
            colorScheme: colorScheme,
            onSelect: onSelect
        )
        .frame(width: TopNavPillMetrics.totalWidth, height: TopNavPillMetrics.totalHeight)
    }
}

private enum TopNavPillMetrics {
    static let items: [(route: AppRoute, title: String)] = [
        (.overview, "概览"), (.scan, "清理"), (.uninstall, "卸载"), (.space, "空间"),
    ]
    static let itemWidth: CGFloat = 56
    static let itemHeight: CGFloat = 28
    static let itemSpacing: CGFloat = Theme.spacing4
    static let trackPadding: CGFloat = Theme.segmentedPadding
    static let dotSize: CGFloat = 5
    static let dotInset: CGFloat = 6
    static let labelFontSize: CGFloat = 12
    static let springStiffness: CGFloat = 360
    static let springDamping: CGFloat = 32
    static let hoverFadeDuration: CFTimeInterval = 0.12

    static var totalWidth: CGFloat {
        let count = CGFloat(items.count)
        return trackPadding * 2 + itemWidth * count + itemSpacing * (count - 1)
    }

    static var totalHeight: CGFloat { trackPadding * 2 + itemHeight }

    static func index(for route: AppRoute) -> Int {
        items.firstIndex { $0.route == route } ?? 0
    }

    static func slotRect(at index: Int) -> CGRect {
        let x = trackPadding + CGFloat(index) * (itemWidth + itemSpacing)
        return CGRect(x: x, y: trackPadding, width: itemWidth, height: itemHeight)
    }
}

private struct TopNavPillRepresentable: NSViewRepresentable {
    let selection: AppRoute
    let isScanning: Bool
    let isSpaceScanning: Bool
    let reduceMotion: Bool
    let contrast: ColorSchemeContrast
    let colorScheme: ColorScheme
    let onSelect: (AppRoute) -> Void

    func makeNSView(context: Context) -> TopNavPillNSView {
        let view = TopNavPillNSView()
        view.configure(from: self, animated: false)
        return view
    }

    func updateNSView(_ nsView: TopNavPillNSView, context: Context) {
        nsView.configure(from: self, animated: true)
    }
}

private final class TopNavPillNSView: NSView {
    private let trackLayer = CALayer()
    private let hoverLayer = CALayer()
    private let thumbLayer = CALayer()
    private let scanDotLayer = CALayer()
    private let spaceDotLayer = CALayer()
    private var labels: [NSTextField] = []
    private var trackingArea: NSTrackingArea?

    private var selectedIndex = 0
    private var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var isScanning = false
    private var isSpaceScanning = false
    private var reduceMotion = false
    private var contrast: ColorSchemeContrast = .standard
    private var colorScheme: ColorScheme = .light
    private var onSelect: ((AppRoute) -> Void)?
    private var hasInitializedLayout = false

    override var mouseDownCanMoveWindow: Bool { false }
    override var intrinsicContentSize: NSSize {
        NSSize(width: TopNavPillMetrics.totalWidth, height: TopNavPillMetrics.totalHeight)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayersAndLabels()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func configure(from rep: TopNavPillRepresentable, animated: Bool) {
        let targetIndex = TopNavPillMetrics.index(for: rep.selection)
        let selectionChanged = targetIndex != selectedIndex
        let appearanceChanged = contrast != rep.contrast || colorScheme != rep.colorScheme
        isScanning = rep.isScanning
        isSpaceScanning = rep.isSpaceScanning
        reduceMotion = rep.reduceMotion
        contrast = rep.contrast
        colorScheme = rep.colorScheme
        onSelect = rep.onSelect

        if selectionChanged || !hasInitializedLayout {
            selectedIndex = targetIndex
            if hoveredIndex == selectedIndex { hoveredIndex = nil }
            moveThumb(to: selectedIndex, animated: animated && hasInitializedLayout)
            hasInitializedLayout = true
        }
        if appearanceChanged || !animated {
            applyAppearance()
        }
        updateHoverLayer(animated: false)
        updateLabels()
        updateScanDots()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        updateLabels()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.didResignKeyNotification, object: nil
        )
        if let window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWindowResignKey),
                name: NSWindow.didResignKeyNotification,
                object: window
            )
            applyAppearance()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect,
        ]
        let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { updateHover(for: event) }
    override func mouseMoved(with event: NSEvent) { updateHover(for: event) }
    override func mouseExited(with event: NSEvent) { clearHoverAndPress() }

    override func mouseDown(with event: NSEvent) {
        pressedIndex = segmentIndex(at: convert(event.locationInWindow, from: nil))
        updateLabels()
    }

    override func mouseDragged(with event: NSEvent) {
        let current = segmentIndex(at: convert(event.locationInWindow, from: nil))
        if pressedIndex != current {
            pressedIndex = current
            updateLabels()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let releaseIndex = segmentIndex(at: convert(event.locationInWindow, from: nil))
        let committedIndex = (releaseIndex != nil && releaseIndex == pressedIndex) ? releaseIndex : nil
        pressedIndex = nil

        guard let committedIndex else {
            updateHover(for: event)
            updateLabels()
            return
        }

        hoveredIndex = nil
        updateHoverLayer(animated: false)
        guard committedIndex != selectedIndex else {
            updateLabels()
            return
        }

        selectedIndex = committedIndex
        updateLabels()
        updateScanDots()
        moveThumb(to: committedIndex, animated: true)

        let targetRoute = TopNavPillMetrics.items[committedIndex].route
        // 先将滑块动画刷入 WindowServer，再于下一轮 RunLoop 切换页面内容，保证起滑帧零阻塞。
        DispatchQueue.main.async { [weak self] in
            self?.onSelect?(targetRoute)
        }
    }

    @objc private func handleWindowResignKey() {
        clearHoverAndPress()
    }

    private func setupLayersAndLabels() {
        wantsLayer = true
        guard let root = layer else { return }
        let thumbBounds = CGRect(
            x: 0, y: 0, width: TopNavPillMetrics.itemWidth, height: TopNavPillMetrics.itemHeight
        )
        let thumbRadius = TopNavPillMetrics.itemHeight / 2

        trackLayer.frame = CGRect(
            x: 0, y: 0, width: TopNavPillMetrics.totalWidth, height: TopNavPillMetrics.totalHeight
        )
        trackLayer.cornerRadius = TopNavPillMetrics.totalHeight / 2
        root.addSublayer(trackLayer)

        hoverLayer.bounds = thumbBounds
        hoverLayer.cornerRadius = thumbRadius
        hoverLayer.opacity = 0
        root.addSublayer(hoverLayer)

        thumbLayer.bounds = thumbBounds
        thumbLayer.cornerRadius = thumbRadius
        thumbLayer.shadowOpacity = 1
        thumbLayer.shadowRadius = Theme.segmentedShadowRadius
        thumbLayer.shadowOffset = CGSize(width: 0, height: -Theme.segmentedShadowY)
        thumbLayer.shadowPath = CGPath(
            roundedRect: thumbBounds, cornerWidth: thumbRadius, cornerHeight: thumbRadius, transform: nil
        )
        let initialSlot = TopNavPillMetrics.slotRect(at: 0)
        thumbLayer.position = CGPoint(x: initialSlot.midX, y: initialSlot.midY)
        root.addSublayer(thumbLayer)

        let regularFont = NSFont.systemFont(ofSize: TopNavPillMetrics.labelFontSize, weight: .medium)
        labels = TopNavPillMetrics.items.enumerated().map { index, item in
            let field = NSTextField(labelWithString: item.title)
            field.alignment = .center
            field.font = regularFont
            field.isBezeled = false
            field.drawsBackground = false
            field.isEditable = false
            field.isSelectable = false
            field.lineBreakMode = .byClipping
            field.sizeToFit()
            let slot = TopNavPillMetrics.slotRect(at: index)
            let textHeight = ceil(field.frame.height)
            field.frame = CGRect(
                x: slot.minX,
                y: slot.minY + (slot.height - textHeight) / 2,
                width: slot.width,
                height: textHeight
            )
            addSubview(field)
            return field
        }

        configureDotLayer(scanDotLayer, forRouteIndex: TopNavPillMetrics.index(for: .scan))
        configureDotLayer(spaceDotLayer, forRouteIndex: TopNavPillMetrics.index(for: .space))
        root.addSublayer(scanDotLayer)
        root.addSublayer(spaceDotLayer)
        applyAppearance()
        updateLabels()
    }

    private func configureDotLayer(_ dot: CALayer, forRouteIndex index: Int) {
        let slot = TopNavPillMetrics.slotRect(at: index)
        let size = TopNavPillMetrics.dotSize
        let inset = TopNavPillMetrics.dotInset
        dot.frame = CGRect(x: slot.maxX - inset - size, y: slot.maxY - inset - size, width: size, height: size)
        dot.cornerRadius = size / 2
        dot.isHidden = true
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            for layer in [trackLayer, hoverLayer, thumbLayer, scanDotLayer, spaceDotLayer] {
                layer.contentsScale = scale
            }
            trackLayer.backgroundColor = NSColor(Theme.segmentedTrack).cgColor
            hoverLayer.backgroundColor = NSColor(Theme.segmentedHoverFill).cgColor
            thumbLayer.backgroundColor = NSColor(Theme.surface).cgColor
            thumbLayer.shadowColor = NSColor(Theme.segmentedThumbShadow).cgColor
            scanDotLayer.backgroundColor = NSColor(Theme.accent).cgColor
            spaceDotLayer.backgroundColor = NSColor(Theme.accent).cgColor

            let borderWidth: CGFloat = contrast == .increased ? Theme.hairlineWidth : 0
            let borderColor = NSColor(Theme.borderHighContrast).cgColor
            trackLayer.borderWidth = borderWidth
            trackLayer.borderColor = borderColor
            thumbLayer.borderWidth = borderWidth
            thumbLayer.borderColor = borderColor
            CATransaction.commit()
        }
    }

    private func moveThumb(to index: Int, animated: Bool) {
        let targetSlot = TopNavPillMetrics.slotRect(at: index)
        let targetX = targetSlot.midX
        let currentX = thumbLayer.presentation()?.position.x ?? thumbLayer.position.x

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.position = CGPoint(x: targetX, y: targetSlot.midY)
        CATransaction.commit()

        if animated, !reduceMotion, abs(targetX - currentX) > 0.5 {
            let spring = CASpringAnimation(keyPath: "position.x")
            spring.mass = 1.0
            spring.stiffness = TopNavPillMetrics.springStiffness
            spring.damping = TopNavPillMetrics.springDamping
            spring.fromValue = currentX
            spring.toValue = targetX
            spring.duration = spring.settlingDuration
            spring.isRemovedOnCompletion = true
            thumbLayer.add(spring, forKey: "thumbSlide")
        } else {
            thumbLayer.removeAnimation(forKey: "thumbSlide")
        }
        CATransaction.flush()
    }

    private func updateHover(for event: NSEvent) {
        let hit = segmentIndex(at: convert(event.locationInWindow, from: nil))
        let nextHover = (hit == selectedIndex) ? nil : hit
        guard nextHover != hoveredIndex else { return }
        hoveredIndex = nextHover
        updateHoverLayer(animated: !reduceMotion)
        updateLabels()
    }

    private func clearHoverAndPress() {
        let changed = hoveredIndex != nil || pressedIndex != nil
        hoveredIndex = nil
        pressedIndex = nil
        if changed {
            updateHoverLayer(animated: !reduceMotion)
            updateLabels()
        }
    }

    private func updateHoverLayer(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let hoveredIndex {
            let slot = TopNavPillMetrics.slotRect(at: hoveredIndex)
            hoverLayer.position = CGPoint(x: slot.midX, y: slot.midY)
        }
        let targetOpacity: Float = hoveredIndex == nil ? 0 : 1
        let currentOpacity = hoverLayer.presentation()?.opacity ?? hoverLayer.opacity
        hoverLayer.opacity = targetOpacity
        CATransaction.commit()

        if animated, abs(targetOpacity - currentOpacity) > 0.01 {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = currentOpacity
            fade.toValue = targetOpacity
            fade.duration = TopNavPillMetrics.hoverFadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            hoverLayer.add(fade, forKey: "hoverFade")
        } else {
            hoverLayer.removeAnimation(forKey: "hoverFade")
        }
    }

    private func updateLabels() {
        let primary = NSColor(Theme.textPrimary)
        let secondary = NSColor(Theme.textSecondary)
        let selectedFont = NSFont.systemFont(ofSize: TopNavPillMetrics.labelFontSize, weight: .semibold)
        let regularFont = NSFont.systemFont(ofSize: TopNavPillMetrics.labelFontSize, weight: .medium)

        for (index, label) in labels.enumerated() {
            let isSelected = index == selectedIndex
            let isHovered = index == hoveredIndex
            label.font = isSelected ? selectedFont : regularFont
            label.textColor = (isSelected || isHovered) ? primary : secondary
            label.alphaValue = (index == pressedIndex) ? Theme.pressedOpacity : 1
        }
    }

    private func updateScanDots() {
        let scanIndex = TopNavPillMetrics.index(for: .scan)
        let spaceIndex = TopNavPillMetrics.index(for: .space)
        updateDot(scanDotLayer, visible: isScanning && selectedIndex != scanIndex)
        updateDot(spaceDotLayer, visible: isSpaceScanning && selectedIndex != spaceIndex)
    }

    private func updateDot(_ dot: CALayer, visible: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.isHidden = !visible
        CATransaction.commit()

        guard visible, !reduceMotion else {
            dot.removeAnimation(forKey: "scanPulse")
            dot.opacity = 1
            return
        }
        guard dot.animation(forKey: "scanPulse") == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = 0.45
        pulse.duration = Theme.pulseDuration
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(pulse, forKey: "scanPulse")
    }

    private func segmentIndex(at point: CGPoint) -> Int? {
        TopNavPillMetrics.items.indices.first { TopNavPillMetrics.slotRect(at: $0).contains(point) }
    }
}
