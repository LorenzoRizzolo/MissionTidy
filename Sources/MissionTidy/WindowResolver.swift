import ApplicationServices
import Cocoa

/// A real application window, reachable through its owning app's accessibility tree.
struct AppWindow {
    let element: AXUIElement
    let pid: pid_t
    let appName: String
    let bundleID: String
    let title: String
    let size: CGSize
    let windowID: CGWindowID?
}

/// Maps Mission Control thumbnails (Dock AX buttons) back to the real windows.
///
/// The Dock buttons only carry the window title and the thumbnail frame, so we match on
/// title first and break ties by aspect ratio (a thumbnail is a scaled copy of its window).
@MainActor
enum WindowResolver {
    static func resolve(_ target: Thumbnail, among thumbnails: [Thumbnail]) -> AppWindow? {
        let windows = allWindows()
        guard !windows.isEmpty else { return nil }
        if let id = target.windowID, let exact = windows.first(where: { $0.windowID == id }) { return exact }

        let onScreen = onScreenWindowIDs()
        func visible(_ list: [AppWindow]) -> [AppWindow] {
            let filtered = list.filter { w in w.windowID.map { onScreen.contains($0) } ?? true }
            return filtered.isEmpty ? list : filtered
        }

        func candidates(for thumb: Thumbnail) -> [AppWindow] {
            // macOS 27: identifier is "<bundle id>.space.<n>" — restrict to that app's windows.
            let owned = windows.filter { !$0.bundleID.isEmpty && thumb.identifier.hasPrefix($0.bundleID + ".") }
            if !owned.isEmpty {
                let longest = owned.map(\.bundleID.count).max() ?? 0
                let appWindows = owned.filter { $0.bundleID.count == longest }
                let byTitle = appWindows.filter { $0.title == thumb.title }
                return visible(byTitle.isEmpty ? appWindows : byTitle)
            }
            let byTitle = windows.filter { $0.title == thumb.title }
            if !byTitle.isEmpty { return visible(byTitle) }
            // Some windows are listed under their app name (untitled windows).
            let byApp = windows.filter { $0.appName == thumb.title }
            if !byApp.isEmpty { return visible(byApp) }
            return []
        }

        // Greedy global assignment so identical titles get distinct windows.
        var pairs: [(thumb: Int, window: Int, score: CGFloat)] = []
        for (ti, thumb) in thumbnails.enumerated() {
            let cands = candidates(for: thumb)
            for w in cands {
                guard let wi = windows.firstIndex(where: { CFEqual($0.element, w.element) }) else { continue }
                pairs.append((ti, wi, aspectDistance(thumb.frame.size, w.size)))
            }
        }
        pairs.sort { $0.score < $1.score }

        var usedThumbs = Set<Int>()
        var usedWindows = Set<Int>()
        let targetIndex = thumbnails.firstIndex(of: target)
        for pair in pairs where !usedThumbs.contains(pair.thumb) && !usedWindows.contains(pair.window) {
            usedThumbs.insert(pair.thumb)
            usedWindows.insert(pair.window)
            if pair.thumb == targetIndex { return windows[pair.window] }
        }

        // Target not in the current list (layout changed mid-action): best direct match.
        return candidates(for: target).min { aspectDistance(target.frame.size, $0.size) < aspectDistance(target.frame.size, $1.size) }
    }

    // MARK: Actions

    static func close(_ window: AppWindow) -> Bool {
        if let button = AX.element(window.element, kAXCloseButtonAttribute), AX.press(button) { return true }
        return false
    }

    static func minimize(_ window: AppWindow) -> Bool {
        if AX.set(window.element, kAXMinimizedAttribute, kCFBooleanTrue) { return true }
        if let button = AX.element(window.element, kAXMinimizeButtonAttribute), AX.press(button) { return true }
        return false
    }

    static func quitApp(_ window: AppWindow) -> Bool {
        NSRunningApplication(processIdentifier: window.pid)?.terminate() ?? false
    }

    // MARK: Enumeration

    private static func allWindows() -> [AppWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var result: [AppWindow] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != ownPID && !app.isTerminated {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            for win in AX.elements(appElement, kAXWindowsAttribute) {
                if AX.bool(win, kAXMinimizedAttribute) == true { continue }
                let subrole = AX.subrole(win)
                guard subrole == kAXStandardWindowSubrole as String || subrole == kAXDialogSubrole as String else { continue }
                guard let frame = AX.frame(win), frame.width > 0, frame.height > 0 else { continue }
                result.append(AppWindow(
                    element: win,
                    pid: app.processIdentifier,
                    appName: app.localizedName ?? "",
                    bundleID: app.bundleIdentifier ?? "",
                    title: AX.title(win),
                    size: frame.size,
                    windowID: AX.windowID(win)
                ))
            }
        }
        return result
    }

    static func onScreenWindowIDs() -> Set<CGWindowID> {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return Set(info.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
    }

    private static func aspectDistance(_ a: CGSize, _ b: CGSize) -> CGFloat {
        guard a.height > 0, b.height > 0 else { return .greatestFiniteMagnitude }
        return abs(log(a.width / a.height) - log(b.width / b.height))
    }
}
