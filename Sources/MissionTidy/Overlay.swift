import Cocoa

enum OverlayButton {
    case close, minimize
}

/// Where the buttons sit on a thumbnail; chosen by the user from the menu bar.
enum OverlayPosition: String, CaseIterable {
    case topLeft, center, topRight

    private static let defaultsKey = "buttonPosition"

    static var current: OverlayPosition = {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(OverlayPosition.init(rawValue:)) ?? .center
    }() {
        didSet { UserDefaults.standard.set(current.rawValue, forKey: defaultsKey) }
    }
}

/// Geometry of the buttons drawn over a thumbnail, in global top-left-origin coordinates.
struct OverlayLayout {
    static let diameter: CGFloat = 30
    static let gap: CGFloat = 12

    let close: CGRect
    let minimize: CGRect

    /// Half the height of Mission Control's single-line title label (centred in the thumbnail)
    /// plus a small margin: the buttons sit just above it.
    static let titleClearance: CGFloat = 16

    /// Inset from the thumbnail's edges when the buttons sit in a corner.
    static let cornerInset: CGFloat = 8

    /// Buttons side by side. `.center`: horizontally centred, just above the window title shown
    /// in the middle of the thumbnail, so they stay visible even when thumbnails overlap.
    /// `.topLeft` / `.topRight`: in the thumbnail's top corner.
    init(thumbnail frame: CGRect, position: OverlayPosition = .current) {
        let d = Self.diameter
        let width = 2 * d + Self.gap
        let x: CGFloat
        let y: CGFloat
        switch position {
        case .center:
            x = frame.midX - width / 2
            y = max(frame.minY + 4, frame.midY - Self.titleClearance - d)
        case .topLeft:
            x = frame.minX + Self.cornerInset
            y = frame.minY + Self.cornerInset
        case .topRight:
            x = frame.maxX - Self.cornerInset - width
            y = frame.minY + Self.cornerInset
        }
        close = CGRect(x: x, y: y, width: d, height: d)
        minimize = close.offsetBy(dx: d + Self.gap, dy: 0)
    }

    var union: CGRect { close.union(minimize) }

    func button(at point: CGPoint) -> OverlayButton? {
        // Slightly generous hit areas.
        if close.insetBy(dx: -3, dy: -3).contains(point) { return .close }
        if minimize.insetBy(dx: -3, dy: -3).contains(point) { return .minimize }
        return nil
    }
}

/// Click-through, full-screen panels (one per display) floating above Mission Control.
/// The panels never move or resize while Mission Control is open: switching thumbnails only
/// redraws the buttons at a new spot, so there is no window movement that macOS could animate.
/// Clicks are intercepted by the event tap, so the panels themselves ignore the mouse.
@MainActor
final class OverlayController {
    private var panels: [(panel: NSPanel, view: OverlayView, frame: CGRect)] = []  // frame: top-left global
    private(set) var layout: OverlayLayout?
    private var active = false

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rebuildPanels()
                if self.active { self.panels.forEach { $0.panel.orderFrontRegardless() } }
            }
        }
        rebuildPanels()
    }

    private func rebuildPanels() {
        panels.forEach { $0.panel.orderOut(nil) }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        panels = NSScreen.screens.map { screen in
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            // Assistive-tech level sits above the Mission Control layer.
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            let view = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size))
            panel.contentView = view
            panel.setFrame(screen.frame, display: false, animate: false)
            let f = screen.frame
            return (panel, view, CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height))
        }
    }

    /// Put the (empty) panels on screen while Mission Control is open.
    func setActive(_ value: Bool) {
        active = value
        hide()
        for p in panels {
            if value { p.panel.orderFrontRegardless() } else { p.panel.orderOut(nil) }
        }
    }

    func show(over thumbnail: Thumbnail, hovered: OverlayButton?) {
        let layout = OverlayLayout(thumbnail: thumbnail.frame)
        self.layout = layout
        for p in panels {
            let onThisScreen = p.frame.intersects(layout.union)
            let changed = p.view.isShowing != onThisScreen || onThisScreen
            p.view.isShowing = onThisScreen
            p.view.closeRect = layout.close.offsetBy(dx: -p.frame.minX, dy: -p.frame.minY)
            p.view.minimizeRect = layout.minimize.offsetBy(dx: -p.frame.minX, dy: -p.frame.minY)
            p.view.hovered = hovered
            if changed { p.view.display() }   // draw now, not on the next display cycle
            if active && !p.panel.isVisible { p.panel.orderFrontRegardless() }
        }
    }

    func setHovered(_ button: OverlayButton?) {
        for p in panels where p.view.isShowing && p.view.hovered != button {
            p.view.hovered = button
            p.view.display()
        }
    }

    func hide() {
        layout = nil
        for p in panels where p.view.isShowing {
            p.view.isShowing = false
            p.view.display()
        }
    }
}

final class OverlayView: NSView {
    var closeRect: CGRect = .zero
    var minimizeRect: CGRect = .zero
    var hovered: OverlayButton?
    var isShowing = false

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.set()
        dirtyRect.fill()
        guard isShowing else { return }
        drawButton(in: closeRect, color: NSColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 1), symbol: .close,
                   highlighted: hovered == .close)
        drawButton(in: minimizeRect, color: NSColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 1), symbol: .minimize,
                   highlighted: hovered == .minimize)
    }

    private func drawButton(in rect: CGRect, color: NSColor, symbol: OverlayButton, highlighted: Bool) {
        let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        (highlighted ? color.blended(withFraction: 0.15, of: .white) ?? color : color).setFill()
        circle.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.withAlphaComponent(0.25).setStroke()
        circle.lineWidth = 0.75
        circle.stroke()

        let glyph = NSBezierPath()
        glyph.lineWidth = 2
        glyph.lineCapStyle = .round
        let inset = rect.width * 0.31
        let r = rect.insetBy(dx: inset, dy: inset)
        switch symbol {
        case .close:
            glyph.move(to: CGPoint(x: r.minX, y: r.minY)); glyph.line(to: CGPoint(x: r.maxX, y: r.maxY))
            glyph.move(to: CGPoint(x: r.maxX, y: r.minY)); glyph.line(to: CGPoint(x: r.minX, y: r.maxY))
        case .minimize:
            glyph.move(to: CGPoint(x: r.minX, y: r.midY)); glyph.line(to: CGPoint(x: r.maxX, y: r.midY))
        }
        NSColor.black.withAlphaComponent(highlighted ? 0.75 : 0.55).setStroke()
        glyph.stroke()
    }
}
