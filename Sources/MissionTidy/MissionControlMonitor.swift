import ApplicationServices
import Cocoa

/// A window thumbnail shown by Mission Control, as exposed by the Dock's accessibility tree.
struct Thumbnail: Equatable {
    let element: AXUIElement
    let title: String
    /// AXIdentifier; on macOS 27 it is "<bundle id>.space.<n>", which identifies the owning app.
    let identifier: String
    /// Global top-left-origin coordinates.
    let frame: CGRect
    /// The real window behind the thumbnail ("wid" attribute, macOS 26+), when exposed.
    var windowID: CGWindowID? = nil

    static func == (lhs: Thumbnail, rhs: Thumbnail) -> Bool {
        CFEqual(lhs.element, rhs.element) && lhs.frame == rhs.frame && lhs.title == rhs.title
    }
}

/// Detects when Mission Control is open and keeps an up-to-date list of window thumbnails.
///
/// While Mission Control is visible, Dock.app adds a child group with `AXIdentifier == "mc"`.
/// Up to macOS 15 the window buttons live inside it (`mc.display` > `mc.windows`).
/// From macOS 26/27 the group stays empty and the thumbnails are exposed by the
/// WindowManager process instead: `AXApplication "WindowManager"` > `mc.display` > `AXButton`.
/// The Spaces bar (`mc.spaces`) is skipped in both cases.
@MainActor
final class MissionControlMonitor {
    private(set) var isActive = false
    private(set) var thumbnails: [Thumbnail] = []

    var onActiveChange: ((Bool) -> Void)?
    var onThumbnailsChange: (() -> Void)?
    /// When set, the next time Mission Control opens the raw tree is passed here (diagnostics).
    var pendingDump: ((String) -> Void)?

    private var dockPID: pid_t = 0
    private var dockElement: AXUIElement?
    private var timer: Timer?
    private var activeSince: Date?

    func start() {
        schedule(interval: 0.2)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if isActive { setActive(false) }
    }

    /// Force a rescan soon (e.g. after closing a window the layout reflows).
    func refreshSoon() {
        for delay in [0.12, 0.35, 0.7] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.tick() }
        }
    }

    private func schedule(interval: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private var observer: AXObserver?

    private var windowManagerPID: pid_t = 0
    private var windowManagerElement: AXUIElement?

    func windowManager() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first else {
            windowManagerElement = nil
            return nil
        }
        if app.processIdentifier != windowManagerPID || windowManagerElement == nil {
            windowManagerPID = app.processIdentifier
            let element = AXUIElementCreateApplication(windowManagerPID)
            AXUIElementSetMessagingTimeout(element, 0.3)
            windowManagerElement = element
        }
        return windowManagerElement
    }

    func dock() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            dockElement = nil
            return nil
        }
        if app.processIdentifier != dockPID || dockElement == nil {
            dockPID = app.processIdentifier
            let element = AXUIElementCreateApplication(dockPID)
            AXUIElementSetMessagingTimeout(element, 0.3)
            dockElement = element
            installObserver(pid: dockPID, element: element)
        }
        return dockElement
    }

    /// Registering as an AX observer makes some processes build their full accessibility tree
    /// (it is how VoiceOver gets Mission Control content); it also wakes us up on changes.
    private func installObserver(pid: pid_t, element: AXUIElement) {
        if let old = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old), .commonModes)
        }
        observer = nil
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let me = Unmanaged<MissionControlMonitor>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { me.tick() }
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXCreatedNotification, kAXUIElementDestroyedNotification, kAXFocusedUIElementChangedNotification,
                     kAXLayoutChangedNotification, "AXExposeShowAllWindows", "AXExposeShowFrontWindows",
                     "AXExposeShowDesktop", "AXExposeExit"] {
            AXObserverAddNotification(obs, element, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        observer = obs
    }

    /// Fallback when the "mc" group has no children: ask the Dock which element is under `point`
    /// and climb to the first ancestor that looks like a window thumbnail.
    func thumbnail(at point: CGPoint) -> Thumbnail? {
        guard isActive else { return nil }
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              var current = hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(current, &pid)
        guard pid == dockPID || pid == windowManagerPID else { return nil }
        let screenWidth = NSScreen.screens.map(\.frame.width).max() ?? 10_000
        for _ in 0..<8 {
            let id = AX.identifier(current)
            if id == "mc" || id.hasPrefix("mc.spaces") || AX.role(current) == kAXApplicationRole as String { return nil }
            if let frame = AX.frame(current), frame.width > 40, frame.height > 30, frame.width < screenWidth * 0.95,
               frame.contains(point) {
                return Thumbnail(element: current, title: AX.title(current), identifier: id, frame: frame)
            }
            guard let parent = AX.element(current, kAXParentAttribute) else { return nil }
            current = parent
        }
        return nil
    }

    private func missionControlRoot() -> AXUIElement? {
        guard let dock = dock() else { return nil }
        return AX.children(dock).first { AX.identifier($0) == "mc" }
    }

    private func tick() {
        guard let root = missionControlRoot() else {
            if isActive { setActive(false) }
            return
        }
        if !isActive {
            setActive(true)
            if UserDefaults.standard.bool(forKey: "diagnose") && pendingDump == nil {
                pendingDump = Diagnostics.save
            }
            if let dump = pendingDump {
                pendingDump = nil
                UserDefaults.standard.set(false, forKey: "diagnose")
                Diagnostics.run(monitor: self, completion: dump)
            }
        }
        var fresh = collectThumbnails(in: root)
        if fresh.isEmpty, let wm = windowManager() {
            for group in AX.children(wm) where AX.identifier(group).hasPrefix("mc") {
                fresh += collectThumbnails(in: group)
            }
        }
        fresh = visibleOnly(fresh)
        if fresh != thumbnails {
            thumbnails = fresh
            onThumbnailsChange?()
        }
    }

    /// Mission Control also exposes thumbnails of other Spaces (e.g. a full-screen or Split View
    /// Space visited earlier), laid out over the current ones but not drawn. Their windows are not
    /// on screen, so keep only thumbnails whose window is.
    private func visibleOnly(_ thumbs: [Thumbnail]) -> [Thumbnail] {
        guard thumbs.contains(where: { $0.windowID != nil }) else { return thumbs }
        let onScreen = WindowResolver.onScreenWindowIDs()
        let kept = thumbs.filter { t in t.windowID.map { onScreen.contains($0) } ?? true }
        return kept.isEmpty ? thumbs : kept
    }

    private func setActive(_ active: Bool) {
        isActive = active
        if !active { thumbnails = [] }
        // Poll faster while open: the opening animation moves thumbnails around.
        schedule(interval: active ? 0.1 : 0.2)
        onActiveChange?(active)
    }

    private func collectThumbnails(in root: AXUIElement) -> [Thumbnail] {
        var result: [Thumbnail] = []
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 8 else { return }
            let id = AX.identifier(element)
            if id.hasPrefix("mc.spaces") { return }   // Spaces bar / desktops, not windows
            if AX.role(element) == kAXButtonRole as String,
               let frame = AX.frame(element), frame.width > 30, frame.height > 30 {
                result.append(Thumbnail(element: element, title: AX.title(element), identifier: id, frame: frame,
                                        windowID: AX.uint32(element, "wid")))
                return
            }
            for child in AX.children(element) { walk(child, depth: depth + 1) }
        }
        walk(root, depth: 0)
        return result
    }
}
