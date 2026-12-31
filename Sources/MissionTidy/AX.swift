import ApplicationServices
import Cocoa

/// Private but long-stable HIServices call that maps an AX window to its CGWindowID.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Thin helpers over the Accessibility C API.
enum AX {
    static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        (value(element, attribute) as? NSNumber)?.boolValue
    }

    static func uint32(_ element: AXUIElement, _ attribute: String) -> UInt32? {
        switch value(element, attribute) {
        case let n as NSNumber: return n.uint32Value
        case let s as String: return UInt32(s)
        default: return nil
        }
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v = value(element, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        guard let array = value(element, attribute) as? [AnyObject] else { return [] }
        return array.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        elements(element, kAXChildrenAttribute)
    }

    static func role(_ element: AXUIElement) -> String { string(element, kAXRoleAttribute) ?? "" }
    static func subrole(_ element: AXUIElement) -> String { string(element, kAXSubroleAttribute) ?? "" }
    static func identifier(_ element: AXUIElement) -> String { string(element, "AXIdentifier") ?? "" }
    static func title(_ element: AXUIElement) -> String { string(element, kAXTitleAttribute) ?? "" }

    /// Frame in global "top-left origin" coordinates (same space as CGEvent locations).
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func windowID(_ element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return nil }
        return id
    }

    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    static func set(_ element: AXUIElement, _ attribute: String, _ value: AnyObject) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }

    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Human-readable dump of a subtree, used for diagnostics.
    static func dump(_ element: AXUIElement, depth: Int = 0, maxDepth: Int = 10, into out: inout String) {
        guard depth <= maxDepth else { return }
        let frameText = frame(element).map { "(\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height)))" } ?? ""
        var names: CFArray?
        AXUIElementCopyAttributeNames(element, &names)
        let attrs = (names as? [String])?.joined(separator: ",") ?? ""
        out += String(repeating: "  ", count: depth)
        out += "\(role(element))/\(subrole(element)) id=\"\(identifier(element))\" title=\"\(title(element))\" "
        out += "desc=\"\(string(element, kAXDescriptionAttribute) ?? "")\" \(frameText) [\(attrs)]\n"
        for child in children(element) {
            dump(child, depth: depth + 1, maxDepth: maxDepth, into: &out)
        }
    }
}
