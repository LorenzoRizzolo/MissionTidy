import Cocoa
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = MissionControlMonitor()
    private let overlay = OverlayController()
    private lazy var eventTap = EventTap { [unowned self] type, event in self.handle(type, event) }

    private var statusItem: NSStatusItem!
    private var hoverTimer: Timer?
    private var permissionTimer: Timer?
    private var hovered: Thumbnail?
    private var swallowNextMouseUp = false
    private var lastHitTestPoint = CGPoint(x: -1, y: -1)
    private var lastHitTestResult: Thumbnail?

    private var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()

        monitor.onActiveChange = { [weak self] active in self?.missionControlChanged(active) }
        monitor.onThumbnailsChange = { [weak self] in self?.updateHover() }

        if AX.isTrusted(prompt: true) {
            activate()
        } else {
            // Wait for the user to grant Accessibility in System Settings.
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, AX.isTrusted(prompt: false) else { return }
                    self.permissionTimer?.invalidate()
                    self.permissionTimer = nil
                    self.activate()
                }
            }
        }
    }

    private func activate() {
        guard AX.isTrusted(prompt: false) else { return }
        if enabled {
            eventTap.start()
            monitor.start()
        }
        updateStatusIcon()
    }

    private func setEnabled(_ value: Bool) {
        enabled = value
        if value {
            activate()
        } else {
            monitor.stop()
            eventTap.stop()
            missionControlChanged(false)
        }
        updateStatusIcon()
    }

    // MARK: Mission Control state

    private func missionControlChanged(_ active: Bool) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hovered = nil
        lastHitTestPoint = CGPoint(x: -1, y: -1)
        lastHitTestResult = nil
        overlay.setActive(active)
        guard active else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }

    private func mouseLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero   // top-left global coordinates
    }

    private func updateHover() {
        guard monitor.isActive else { return }
        let mouse = mouseLocation()
        let thumbs = monitor.thumbnails

        // Keep the current thumbnail while the pointer is on its buttons (they stick out of the frame).
        if let current = hovered, let match = thumbs.first(where: { CFEqual($0.element, current.element) }),
           OverlayLayout(thumbnail: match.frame).button(at: mouse) != nil {
            setHovered(match, mouse: mouse)
            return
        }
        // Thumbnails later in the list are drawn on top.
        if let thumb = thumbs.last(where: { $0.frame.contains(mouse) }) {
            setHovered(thumb, mouse: mouse)
            return
        }
        // Fallback for macOS versions where the "mc" group exposes no children: hit-test the Dock.
        if thumbs.isEmpty, mouse != lastHitTestPoint {
            lastHitTestPoint = mouse
            lastHitTestResult = monitor.thumbnail(at: mouse)
        }
        setHovered(thumbs.isEmpty ? lastHitTestResult : nil, mouse: mouse)
    }

    private func setHovered(_ thumb: Thumbnail?, mouse: CGPoint) {
        guard let thumb else {
            if hovered != nil { hovered = nil; overlay.hide() }
            return
        }
        let button = OverlayLayout(thumbnail: thumb.frame).button(at: mouse)
        if hovered != thumb {
            hovered = thumb
            overlay.show(over: thumb, hovered: button)
        } else {
            overlay.setHovered(button)
        }
    }

    // MARK: Input

    private enum Action { case close, minimize, quit }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .leftMouseUp:
            if swallowNextMouseUp { swallowNextMouseUp = false; return true }
            return false

        case .leftMouseDown:
            guard monitor.isActive, let layout = overlay.layout, let thumb = hovered,
                  let button = layout.button(at: event.location) else { return false }
            swallowNextMouseUp = true
            perform(button == .close ? .close : .minimize, on: thumb)
            return true

        case .keyDown:
            guard monitor.isActive, let thumb = hovered else { return false }
            let flags = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
            guard flags == .maskCommand else { return false }
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 13: perform(.close, on: thumb)      // ⌘W
            case 46: perform(.minimize, on: thumb)   // ⌘M
            case 12: perform(.quit, on: thumb)       // ⌘Q
            default: return false
            }
            return true

        default:
            return false
        }
    }

    private func perform(_ action: Action, on thumb: Thumbnail) {
        guard let window = WindowResolver.resolve(thumb, among: monitor.thumbnails) else {
            NSSound.beep()
            return
        }
        let ok: Bool
        switch action {
        case .close: ok = WindowResolver.close(window)
        case .minimize: ok = WindowResolver.minimize(window)
        case .quit: ok = WindowResolver.quitApp(window)
        }
        if !ok { NSSound.beep() }
        hovered = nil
        lastHitTestPoint = CGPoint(x: -1, y: -1)
        lastHitTestResult = nil
        overlay.hide()
        monitor.refreshSoon()
    }

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let symbol = enabled && AX.isTrusted(prompt: false) ? "rectangle.3.group" : "rectangle.3.group.bubble"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MissionTidy")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = !enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let trusted = AX.isTrusted(prompt: false)

        let header = NSMenuItem(title: "MissionTidy", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if !trusted {
            menu.addItem(item(L.grantAccess, #selector(openAccessibilitySettings)))
        }

        let toggle = item(L.enabled, #selector(toggleEnabled))
        toggle.state = enabled ? .on : .off
        menu.addItem(toggle)

        menu.addItem(.separator())
        for line in L.help {
            let info = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
        }

        let positionItem = NSMenuItem(title: L.buttonPosition, action: nil, keyEquivalent: "")
        let positionMenu = NSMenu()
        for position in OverlayPosition.allCases {
            let option = item(L.positionName(position), #selector(selectButtonPosition(_:)))
            option.representedObject = position.rawValue
            option.state = position == OverlayPosition.current ? .on : .off
            positionMenu.addItem(option)
        }
        positionItem.submenu = positionMenu
        menu.addItem(positionItem)

        menu.addItem(.separator())
        let login = item(L.launchAtLogin, #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item(L.diagnostics, #selector(armDiagnostics)))

        menu.addItem(.separator())
        menu.addItem(item(L.quit, #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleEnabled() { setEnabled(!enabled) }

    @objc private func selectButtonPosition(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let position = OverlayPosition(rawValue: raw) else { return }
        OverlayPosition.current = position
    }

    @objc private func openAccessibilitySettings() {
        _ = AX.isTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L.loginError
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func armDiagnostics() {
        monitor.pendingDump = { text in
            Diagnostics.save(text)
            NSWorkspace.shared.activateFileViewerSelecting([Diagnostics.fileURL])
        }
        if !monitor.isActive && enabled { monitor.start() }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
