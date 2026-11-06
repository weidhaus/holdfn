import AppKit
import ApplicationServices

/// Where typed text would land: the frontmost app and, where Accessibility
/// answers, its focused window.
///
/// Taken when the key goes down and again just before typing. A hands-free
/// take can run for minutes, and the text used to be typed into whatever had
/// focus when it ended — a different app, a different chat, a terminal.
/// Comparing the two is what lets the take copy instead of typing there.
///
/// The window, not the focused element: Chromium and Electron rebuild their
/// Accessibility tree, and a React field remounts, so the element compares
/// unequal while the person never moved — and locking hands-free, then
/// clicking into the field, is ordinary use. The window's title as well: a
/// browser tab or a chat channel changes inside the same window, and its
/// title is what says so.
struct FocusTarget {
    let pid: pid_t
    let window: AXUIElement?
    /// The focused window's title, nil where Accessibility does not say.
    var title: String? = nil

    /// The frontmost app and its focused window, nil with no frontmost app.
    @MainActor
    static func current() -> FocusTarget? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let window = element(app(pid), kAXFocusedWindowAttribute)
        return FocusTarget(pid: pid, window: window, title: window.flatMap { copy($0, kAXTitleAttribute) as? String })
    }

    /// Whether the text should no longer be typed: another app, or another
    /// window or title where both ends know theirs. Not knowing is not a
    /// move — an app that answers no Accessibility queries must still be
    /// typed into.
    static func moved(from start: FocusTarget?, to end: FocusTarget?) -> Bool {
        guard let start, let end else { return false }
        if start.pid != end.pid { return true }
        if let before = start.window, let after = end.window, !CFEqual(before, after) { return true }
        guard let before = start.title, let after = end.title else { return false }
        return settled(before) != settled(after)
    }

    /// A title without what changes while nobody moves: an unread count —
    /// "(3) Inbox", "Slack [2]" — an unread dot, and the "— Edited" a
    /// document gains from the take's own typing (TextEdit, Pages; German
    /// "Bearbeitet").
    /// ponytail: other title churn (a ticking clock) reads as a move, and
    /// the take is copied rather than typed — the safe side.
    static func settled(_ title: String) -> String {
        title.replacingOccurrences(
            of: #"[(\[]\d+\+?[)\]]|[•●*]|(?:\s*[—–-])?\s*\b(?:Edited|Bearbeitet)\s*$"#, with: "",
            options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The same app and the same window, where both ends know theirs.
    static func sameWindow(_ a: FocusTarget, _ b: FocusTarget) -> Bool {
        guard a.pid == b.pid, let one = a.window, let other = b.window else { return false }
        return CFEqual(one, other)
    }

    /// `start`, with the title `landed` read, when both are the same window:
    /// what a take typed there did to the title is no move for the next.
    static func rebased(_ start: FocusTarget, on landed: FocusTarget) -> FocusTarget {
        guard sameWindow(start, landed) else { return start }
        var start = start
        start.title = landed.title
        return start
    }

    // MARK: - What is just before the caret

    /// Up to two characters before the caret in the element that has the
    /// keyboard: "" at the very start of the text, nil when Accessibility
    /// cannot tell. Its three questions share one 100 ms: a hung app costs a
    /// delivery that, not 100 ms a question.
    @MainActor
    static func textBeforeCaret() -> String? {
        let budget = Budget(now: ProcessInfo.processInfo.systemUptime)
        func timed(_ element: AXUIElement) -> AXUIElement? {
            guard let left = budget.left(now: ProcessInfo.processInfo.systemUptime) else { return nil }
            AXUIElementSetMessagingTimeout(element, left)
            return element
        }
        var range = CFRange()
        guard let focused = focusedElement().flatMap(timed), let value = copy(focused, kAXSelectedTextRangeAttribute),
            CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cfRange, &range),
            range.location >= 0
        else { return nil }
        guard range.location > 0 else { return "" }
        var before = CFRange(location: max(0, range.location - 2), length: min(2, range.location))
        var out: CFTypeRef?
        guard timed(focused) != nil, let parameter = AXValueCreate(.cfRange, &before),
            AXUIElementCopyParameterizedAttributeValue(
                focused, kAXStringForRangeParameterizedAttribute as CFString, parameter, &out) == .success,
            let text = out as? String, !text.isEmpty
        else { return nil }
        return text
    }

    /// One allowance of Accessibility time, spent across several questions.
    /// Pure, so `selftest` can drive it.
    struct Budget {
        static let total: Double = 0.1
        private let deadline: Double
        init(now: Double) { deadline = now + Self.total }

        /// The timeout for the next question, or nil when there is no time
        /// left worth asking with.
        func left(now: Double) -> Float? {
            let left = deadline - now
            return left > 0.005 ? Float(left) : nil
        }
    }

    // MARK: - Whether typing there makes text

    enum Editability: Equatable {
        case editable, notEditable, unknown
    }

    /// Roles that take typed text.
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    /// Roles that are certainly not text, where a typed space presses a
    /// button and a letter jumps a list or fires a shortcut. Only these
    /// count as "not editable": containers — AXGroup, AXWindow, AXWebArea,
    /// AXScrollArea, AXLayoutArea — are also how terminals and editors that
    /// draw their own text answer, and they must still be typed into. So
    /// must tables, cells and grids: typing into a selected Numbers or Excel
    /// cell starts editing it.
    static let controlRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXSlider",
        "AXIncrementor", "AXDisclosureTriangle", "AXColorWell", "AXLink", "AXImage", "AXStaticText",
        "AXList", "AXOutline", "AXRow", "AXBrowser", "AXTabGroup", "AXRadioGroup",
        "AXToolbar", "AXMenuItem", "AXMenuBarItem", "AXScrollBar",
    ]

    /// Editable if any sign says so; not editable only for a role that is
    /// certainly a control; otherwise unknown, and typed as before. Pure,
    /// so `selftest` can drive it.
    static func editability(role: String?, valueSettable: Bool, editable: Bool) -> Editability {
        if valueSettable || editable { return .editable }
        guard let role else { return .unknown }
        if textRoles.contains(role) { return .editable }
        return controlRoles.contains(role) ? .notEditable : .unknown
    }

    /// The element that has the keyboard, system-wide, asked with the same
    /// 100 ms timeout as every other query. No answer is `unknown`, and so
    /// is an element outside the frontmost app: Spotlight and Raycast's
    /// panels take the keyboard without becoming frontmost, and the
    /// frontmost app's own focus — a Finder list behind Spotlight — is not
    /// where the text goes.
    @MainActor
    static func focusedEditability() -> Editability {
        guard let focused = focusedElement() else { return .unknown }
        var settable: DarwinBoolean = false
        let canSet = AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &settable) == .success
        return editability(
            role: copy(focused, kAXRoleAttribute) as? String, valueSettable: canSet && settable.boolValue,
            editable: copy(focused, "AXEditable") as? Bool == true)
    }

    /// The element that has the keyboard, asked system-wide, when it is in
    /// the frontmost app (see `focusedEditability`).
    @MainActor
    private static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        var owner: pid_t = 0
        guard let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier,
            let focused = element(system, kAXFocusedUIElementAttribute),
            AXUIElementGetPid(focused, &owner) == .success, owner == frontmost
        else { return nil }
        return focused
    }

    // MARK: - Where the pill goes

    /// The caret's line and the focused window, in screen coordinates with
    /// the origin bottom-left. Either is nil where the app does not say —
    /// most Electron apps and every app that draws its own text.
    struct Anchors: Equatable {
        var caret: CGRect?
        var window: CGRect?
    }

    /// Asked once per pill state, never per frame; each query gives up after
    /// 100 ms, so a hung app delays the pill rather than freezing holdfn.
    @MainActor
    static func anchors() -> Anchors {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return Anchors() }
        let app = app(pid)
        let window = element(app, kAXFocusedWindowAttribute).flatMap(windowFrame)
        let caret = element(app, kAXFocusedUIElementAttribute).flatMap { caretLine(in: $0, window: window) }
        return Anchors(caret: caret, window: window)
    }

    /// A caret worth placing the pill by: some height, and inside the focused
    /// window when that is known. Apps that do not track one answer a
    /// zero-sized rect at the origin, or one in another coordinate space.
    static func believable(_ caret: CGRect, in window: CGRect?) -> Bool {
        guard caret.height > 0, caret.height < 400 else { return false }
        guard let window else { return true }
        return window.insetBy(dx: -1, dy: -1).contains(CGPoint(x: caret.midX, y: caret.midY))
    }

    private static func caretLine(in focused: AXUIElement, window: CGRect?) -> CGRect? {
        var range = CFRange()
        guard let value = copy(focused, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
            AXValueGetValue(value as! AXValue, .cfRange, &range)
        else { return nil }
        // An empty selection is the caret itself; some apps only measure a
        // character, so fall back to the one before it, on the same line.
        if let rect = bounds(of: range, in: focused), believable(rect, in: window) { return rect }
        guard range.location > 0,
            let rect = bounds(of: CFRange(location: range.location - 1, length: 1), in: focused),
            believable(rect, in: window)
        else { return nil }
        return rect
    }

    private static func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        var out: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &range),
            AXUIElementCopyParameterizedAttributeValue(
                element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &out) == .success,
            let out, CFGetTypeID(out) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        // The origin is where an app that keeps no caret answers from.
        guard AXValueGetValue(out as! AXValue, .cgRect, &rect), rect.origin != .zero else { return nil }
        return cocoa(rect)
    }

    private static func windowFrame(_ window: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = copy(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
            let extent = copy(window, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
            AXValueGetValue(position as! AXValue, .cgPoint, &origin),
            AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else { return nil }
        return cocoa(CGRect(origin: origin, size: size))
    }

    /// Accessibility measures from the top-left of the primary display, y
    /// down; AppKit from its bottom-left, y up.
    private static func cocoa(_ rect: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first?.frame else { return nil }
        return CGRect(x: rect.minX, y: primary.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        return app
    }

    /// Every element handed out carries the 100 ms timeout; without it each
    /// query against a hung app waits the system default of about six seconds.
    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(parent, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.1)
        return element
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}
