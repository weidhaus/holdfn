import AppKit
import ApplicationServices

/// The text selected in the app in front, read through Accessibility.
///
/// For Add Selection to Vocabulary. Its own file rather than a call into
/// `FocusTarget`, which belongs to the take and asks a different question.
enum SelectedText {
    /// The selection, or nil when there is none, the app does not say, or it
    /// takes longer than `timeout` seconds per call to answer — a hung app
    /// must not hang the menu.
    @MainActor
    static func current(timeout: Float = 0.1) -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let field = unsafeDowncast(focused, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(field, timeout)
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextAttribute as CFString, &selected) == .success
        else { return nil }
        return selected as? String
    }
}
