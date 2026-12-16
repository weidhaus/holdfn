import AppKit
import ApplicationServices

/// The text selected in an app, read through Accessibility.
///
/// For Add Selection to Vocabulary. Its own file rather than a call into
/// `FocusTarget`, which belongs to the take and asks a different question.
enum SelectedText {
    enum Reading: Equatable {
        case text(String)
        /// A focused field that says nothing is selected.
        case nothingSelected
        /// No focused element, or one that does not report a selection: the
        /// app keeps its selection to itself.
        case unavailable
    }

    /// Seconds each Accessibility call may take before giving up. Every call
    /// here runs on the main thread from a menu action, so this is what
    /// bounds the stall: three calls, at most 0.3 s, when an app hangs.
    static let timeout: Float = 0.1

    /// Electron and Chromium apps (VS Code, Slack, Chrome) build no
    /// Accessibility tree until asked. `AXManualAccessibility` is Electron's
    /// documented way to ask; an app that does not know it refuses at once.
    /// `AXEnhancedUserInterface` would ask too, but it also changes how
    /// those apps animate and lay out windows, so it is not used.
    @MainActor
    static func read(from app: NSRunningApplication) -> Reading {
        // HoldFn's own window — the Command Mode lesson's box — is read
        // directly: an Accessibility call into this process from its own
        // main thread would wait on itself until it timed out.
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            guard let view = NSApp.keyWindow?.firstResponder as? NSTextView else { return .unavailable }
            let range = view.selectedRange()
            let all = view.string as NSString
            guard range.length > 0, NSMaxRange(range) <= all.length else { return .nothingSelected }
            return .text(all.substring(with: range))
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, timeout)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return .unavailable }
        let field = unsafeDowncast(focused, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(field, timeout)
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextAttribute as CFString, &selected) == .success,
            let text = selected as? String
        else { return .unavailable }
        return text.isEmpty ? .nothingSelected : .text(text)
    }
}
