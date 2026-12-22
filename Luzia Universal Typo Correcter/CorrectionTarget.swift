import AppKit
import ApplicationServices
import Carbon

/// A selection is usable only while the process, window, field, range and selected text still match.
struct CorrectionTarget {
    let pid: pid_t
    private let window: AXUIElement
    private let field: AXUIElement
    private let range: CFRange
    let text: String

    static func allowed(role: String?, subrole: String?, secureInput: Bool, protected: Bool) -> Bool {
        guard let role, !role.isEmpty, !secureInput, !protected else { return false }
        return ![role, subrole ?? ""].contains {
            $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password")
        }
    }

    static func sameSelection(pid: pid_t, windowMatches: Bool, fieldMatches: Bool, range: CFRange,
                              text: String, nextPID: pid_t, nextRange: CFRange, nextText: String) -> Bool {
        pid == nextPID && windowMatches && fieldMatches
            && range.location == nextRange.location && range.length == nextRange.length
            && text.utf8.elementsEqual(nextText.utf8)
    }

    private static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let result = value(node, key), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }

    @MainActor static func current() -> CorrectionTarget? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let window = element(app, kAXFocusedWindowAttribute),
              let field = element(app, kAXFocusedUIElementAttribute),
              allowed(role: value(field, kAXRoleAttribute) as? String,
                      subrole: value(field, kAXSubroleAttribute) as? String,
                      secureInput: IsSecureEventInputEnabled(),
                      protected: value(field, "AXProtectedContent") as? Bool ?? false),
              let selected = value(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(selected) == AXValueGetTypeID() else { return nil }
        let axRange = selected as! AXValue
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetType(axRange) == .cfRange,
              AXValueGetValue(axRange, .cfRange, &range), (1...16000).contains(range.length), range.location >= 0,
              let text = value(field, kAXSelectedTextAttribute) as? String, !text.isEmpty
        else { return nil }
        return CorrectionTarget(pid: pid, window: window, field: field, range: range, text: text)
    }

    @MainActor func isCurrent() -> Bool {
        guard let target = Self.current() else { return false }
        return Self.sameSelection(pid: pid, windowMatches: CFEqual(window, target.window),
                                  fieldMatches: CFEqual(field, target.field), range: range, text: text,
                                  nextPID: target.pid, nextRange: target.range, nextText: target.text)
    }
}
