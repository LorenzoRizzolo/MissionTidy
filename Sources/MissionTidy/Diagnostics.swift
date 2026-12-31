import ApplicationServices
import Cocoa

/// Collects everything we can learn about how Mission Control is exposed on this macOS version.
/// Triggered from the menu, or with `defaults write local.missiontidy diagnose -bool true`.
@MainActor
enum Diagnostics {
    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MissionTidy/mission-control-tree.txt")
    }

    static func save(_ text: String) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func run(monitor: MissionControlMonitor, completion: @escaping (String) -> Void) {
        var report = "MissionTidy diagnostics — macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        report += "trusted=\(AX.isTrusted(prompt: false))\n"
        let delays: [Double] = [0.3, 1.2, 2.5]
        for (i, delay) in delays.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                report += "\n\n================ t=\(delay)s ================\n"
                report += snapshot(monitor: monitor, experiments: i == delays.count - 1)
                if i == delays.count - 1 { completion(report) }
            }
        }
    }

    private static func describe(_ e: AXUIElement) -> String {
        let f = AX.frame(e).map { "(\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height)))" } ?? "-"
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        return "\(AX.role(e))/\(AX.subrole(e)) id=\"\(AX.identifier(e))\" title=\"\(AX.title(e))\" desc=\"\(AX.string(e, kAXDescriptionAttribute) ?? "")\" \(f) pid=\(pid)"
    }

    private static func chain(_ e: AXUIElement) -> String {
        var lines: [String] = []
        var current: AXUIElement? = e
        var depth = 0
        while let c = current, depth < 10 {
            lines.append(String(repeating: "  ", count: depth) + describe(c))
            current = AX.element(c, kAXParentAttribute)
            depth += 1
        }
        return lines.joined(separator: "\n")
    }

    private static func snapshot(monitor: MissionControlMonitor, experiments: Bool) -> String {
        var out = ""
        guard let dock = monitor.dock() else { return "Dock not found\n" }

        out += "monitor.isActive=\(monitor.isActive) thumbnails=\(monitor.thumbnails.count)\n"
        for t in monitor.thumbnails {
            let window = WindowResolver.resolve(t, among: monitor.thumbnails)
            out += "  thumb id=\"\(t.identifier)\" wid=\(t.windowID.map(String.init) ?? "-") \"\(t.title)\" \(t.frame) -> \(window.map { "\($0.bundleID) \"\($0.title)\" \($0.size)" } ?? "NOT RESOLVED")\n"
        }

        // 0. Every window the apps expose, with Space-related state.
        out += "\n--- App windows (AX) ---\n"
        let onScreenIDs = Set(((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []).compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            for win in AX.elements(appElement, kAXWindowsAttribute) {
                let id = AX.windowID(win)
                let f = AX.frame(win).map { "(\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height)))" } ?? "-"
                out += "  \(app.bundleIdentifier ?? "?") \"\(AX.title(win))\" \(AX.subrole(win)) \(f) "
                out += "id=\(id.map(String.init) ?? "-") onScreen=\(id.map { onScreenIDs.contains($0) } ?? false) "
                out += "fullScreen=\(AX.bool(win, "AXFullScreen") ?? false) minimized=\(AX.bool(win, kAXMinimizedAttribute) ?? false)\n"
            }
        }
        out += "\n--- CGWindowList (all, layer 0) ---\n"
        if let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for w in info where (w[kCGWindowLayer as String] as? Int ?? -1) == 0 {
                let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
                out += "  id=\(id) owner=\(w[kCGWindowOwnerName as String] ?? "") name=\(w[kCGWindowName as String] ?? "") "
                out += "onScreen=\(onScreenIDs.contains(id)) bounds=\(w[kCGWindowBounds as String] ?? "")\n"
            }
        }

        // 1. Tree
        out += "\n--- Dock tree ---\n"
        var tree = ""
        AX.dump(dock, maxDepth: 12, into: &tree)
        out += tree.split(separator: "\n").filter { !$0.contains("AXDockItem") }.joined(separator: "\n") + "\n"

        out += "\n--- WindowManager tree ---\n"
        if let wm = monitor.windowManager() {
            var wmTree = ""
            AX.dump(wm, maxDepth: 8, into: &wmTree)
            out += wmTree
        } else { out += "WindowManager not found\n" }

        if let mc = AX.children(dock).first(where: { AX.identifier($0) == "mc" }) {
            var value: AnyObject?
            let err = AXUIElementCopyAttributeValue(mc, kAXChildrenAttribute as CFString, &value)
            var count: CFIndex = -1
            AXUIElementGetAttributeValueCount(mc, kAXChildrenAttribute as CFString, &count)
            out += "mc AXChildren err=\(err.rawValue) count=\(count) value=\(String(describing: value))\n"
            for attr in ["AXVisibleChildren", "AXContents", "AXChildrenInNavigationOrder", kAXWindowAttribute] {
                out += "mc \(attr) = \(String(describing: AX.value(mc, attr)))\n"
            }
        }

        // 2. Focus
        out += "\n--- Dock focused element ---\n"
        if let f = AX.element(dock, kAXFocusedUIElementAttribute) { out += chain(f) + "\n" } else { out += "none\n" }
        let system = AXUIElementCreateSystemWide()
        out += "\n--- System focused element ---\n"
        if let f = AX.element(system, kAXFocusedUIElementAttribute) { out += chain(f) + "\n" } else { out += "none\n" }

        // 3. Hit tests
        let mouse = CGEvent(source: nil)?.location ?? .zero
        out += "\n--- Hit test at mouse \(mouse) ---\n"
        out += hit(dock, mouse, label: "dock") + hit(system, mouse, label: "system")
        if let t = monitor.thumbnail(at: mouse) { out += "fallback thumbnail: \"\(t.title)\" \(t.frame)\n" }

        out += "\n--- Hit-test grid (dock app) ---\n"
        var seen = Set<String>()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for screen in NSScreen.screens {
            let f = screen.frame
            let top = primaryHeight - f.maxY
            for gx in 1...9 {
                for gy in 1...7 {
                    let p = CGPoint(x: f.minX + f.width * CGFloat(gx) / 10, y: top + f.height * CGFloat(gy) / 8)
                    var e: AXUIElement?
                    let err = AXUIElementCopyElementAtPosition(dock, Float(p.x), Float(p.y), &e)
                    let line = e.map { describe($0) } ?? "err=\(err.rawValue)"
                    if seen.insert(line).inserted {
                        out += "@\(Int(p.x)),\(Int(p.y)):\n" + (e.map { chain($0) } ?? line) + "\n"
                    }
                }
            }
        }

        // 4. Windows owned by the Dock
        out += "\n--- CGWindowList (Dock-owned and layer != 0) ---\n"
        if let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            for w in info {
                let owner = w[kCGWindowOwnerName as String] as? String ?? ""
                let layer = w[kCGWindowLayer as String] as? Int ?? 0
                guard owner == "Dock" || layer != 0 else { continue }
                out += "owner=\(owner) layer=\(layer) id=\(w[kCGWindowNumber as String] ?? "") bounds=\(w[kCGWindowBounds as String] ?? "") name=\(w[kCGWindowName as String] ?? "")\n"
            }
        }

        // 5. Experiments: flags that make some apps expose a richer tree.
        if experiments {
            for attr in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
                let before = AX.value(dock, attr)
                let err = AXUIElementSetAttributeValue(dock, attr as CFString, kCFBooleanTrue)
                Thread.sleep(forTimeInterval: 0.3)
                let mc = AX.children(dock).first { AX.identifier($0) == "mc" }
                let count = mc.map { AX.children($0).count } ?? -1
                out += "\nset \(attr)=true err=\(err.rawValue) (before=\(String(describing: before))) -> mc children=\(count)\n"
                if count > 0, let mc {
                    var sub = ""
                    AX.dump(mc, maxDepth: 6, into: &sub)
                    out += sub
                }
                if let before { AXUIElementSetAttributeValue(dock, attr as CFString, before) }
            }
        }
        return out
    }

    private static func hit(_ root: AXUIElement, _ p: CGPoint, label: String) -> String {
        var e: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &e)
        guard let e else { return "\(label): err=\(err.rawValue)\n" }
        return "\(label):\n" + chain(e) + "\n"
    }
}
