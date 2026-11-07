import AppKit
import Carbon
import CoreGraphics
import Foundation

/// Posts a string of text at the current cursor location by synthesizing
/// keyboard events with `CGEventKeyboardSetUnicodeString`. Works in nearly
/// every text field on macOS; some Electron apps and secure password fields
/// can drop characters (platform constraint).
enum TextInjector {
    /// Key-downs HoldFn has posted so far, wrapping: its own share of the
    /// session's count (`TakeSession.othersInputs`). Every post is made on
    /// the main thread, from a take's landing.
    nonisolated(unsafe) static var posted: UInt32 = 0

    /// Inject the given text at the current cursor location.
    /// Splits long strings into chunks because the underlying API has a
    /// per-event character limit (~20 chars).
    ///
    /// False when an event could not even be created. True is not proof the
    /// text arrived — posting has no receipt — only that nothing failed here.
    @discardableResult
    static func inject(_ text: String) -> Bool {
        var posted = true
        for var chunk in chunks(typeable(text)) { posted = postChunk(&chunk) && posted }
        return posted
    }

    /// The text in pieces of at most `limit` UTF-16 units, cut only between
    /// characters as a person sees them: an emoji, a flag or an accented
    /// letter split across two events arrives as two broken halves. A
    /// single character longer than `limit` goes on its own, cut between
    /// its scalars only then. Pure, so `selftest` can drive it.
    static func chunks(_ text: String, limit: Int = 20) -> [[UniChar]] {
        var out: [[UniChar]] = []
        var chunk: [UniChar] = []
        for character in text {
            let units = Array(String(character).utf16)
            if chunk.count + units.count > limit, !chunk.isEmpty {
                out.append(chunk)
                chunk = []
            }
            guard units.count > limit else {
                chunk += units
                continue
            }
            for scalar in character.unicodeScalars {
                let piece = Array(String(scalar).utf16)
                if chunk.count + piece.count > limit { out.append(chunk); chunk = [] }
                chunk += piece
            }
        }
        if !chunk.isEmpty { out.append(chunk) }
        return out
    }

    /// The text with every character that could act as a key rather than as
    /// typed text removed. The transcript can come from a server holdfn does
    /// not control (oMLX) or from files any process of this user can write
    /// (vocabulary, cached models), and a CR, ESC or Ctrl-C posted into a
    /// terminal is a command, not dictation. Line, paragraph and tab breaks
    /// become a space so words stay apart; other controls (Unicode Cc) and
    /// invisible format characters (Cf, which includes the bidi overrides) are
    /// dropped. ZWJ and ZWNJ stay: emoji sequences and Persian, Hindi and
    /// other scripts need them.
    ///
    /// With `lines` — a rewrite, outside a code editor, going in by paste —
    /// line and paragraph breaks stay, each as one "\n": an email keeps its
    /// layout. Pure, so `selftest` can drive it.
    static func typeable(_ text: String, lines: Bool = false) -> String {
        var out = String.UnicodeScalarView()
        let breaks: Set<Unicode.Scalar> = ["\u{0A}", "\u{0D}", "\u{85}"]
        for scalar in (lines ? text.replacingOccurrences(of: "\r\n", with: "\n") : text).unicodeScalars {
            switch scalar.properties.generalCategory {
            case .lineSeparator, .paragraphSeparator:
                out.append(lines ? "\n" : " ")
            case .control:
                if lines, breaks.contains(scalar) {
                    out.append("\n")
                } else if scalar == "\t" || scalar == "\u{0B}" || scalar == "\u{0C}" || breaks.contains(scalar) {
                    out.append(" ")
                }
            case .format:
                if scalar == "\u{200C}" || scalar == "\u{200D}" { out.append(scalar) }
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    // MARK: - Pasting, for Chromium

    enum Insertion: Equatable {
        case type, paste
        /// Pasted with nothing read or put back: the clipboard is left
        /// holding the text (`insertion`, `lines`).
        case replace
    }

    /// Chromium browsers, lowercased — bundle ids compare without case —
    /// which drop characters typed this fast as Electron apps do. Electron
    /// apps are found by their framework instead, so a new one needs no
    /// entry here.
    static let chromiumBrowsers: Set<String> = [
        "com.google.chrome", "com.google.chrome.beta", "com.google.chrome.dev", "com.google.chrome.canary",
        "org.chromium.chromium",
        "com.microsoft.edgemac", "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev",
        "com.microsoft.edgemac.canary",
        "com.brave.browser", "com.brave.browser.beta", "com.brave.browser.nightly",
        "company.thebrowser.browser", "company.thebrowser.dia",
        "com.vivaldi.vivaldi", "com.operasoftware.opera", "com.operasoftware.operagx",
    ]

    /// Paste into Chromium, type everywhere else — and into Chromium too
    /// when the clipboard could not be put back without asking. Pure, so
    /// `selftest` can drive it.
    ///
    /// Putting it back means reading it first, and on macOS 26 a read the
    /// person did not start puts up the paste-access alert, mid-dictation,
    /// unless HoldFn is set to Always Allow; denied, the read comes back
    /// empty and the "restore" would wipe the clipboard. Pasting without
    /// restoring would overwrite it on every take. A dropped character
    /// costs less than a lost clipboard, and the transcript is in Copy Last
    /// Transcript either way. With `keepCopy` the clipboard is the
    /// transcript's by the person's choice: nothing is read or put back.
    ///
    /// `lines`: a rewrite with line breaks to keep — an email — which is
    /// always pasted, because a line break typed is Return, which sends a
    /// chat message or a form. Where the clipboard cannot be put back
    /// without the alert it replaces what was there: the owner's choice,
    /// for a rewrite asked for, and said in the pill. Pure.
    static func insertion(
        bundleID: String?, electron: Bool, keepCopy: Bool, readsSilently: Bool, lines: Bool = false
    ) -> Insertion {
        let chromium = electron || bundleID.map { chromiumBrowsers.contains($0.lowercased()) } == true
        if (chromium || lines) && (keepCopy || readsSilently) { return .paste }
        return lines ? .replace : .type
    }

    @MainActor
    static func insertion(for pid: pid_t, keepCopy: Bool, lines: Bool = false) -> Insertion {
        let app = NSRunningApplication(processIdentifier: pid)
        return insertion(
            bundleID: app?.bundleIdentifier, electron: isElectron(app), keepCopy: keepCopy,
            readsSilently: NSPasteboard.general.accessBehavior == .alwaysAllow, lines: lines)
    }

    /// A Chromium browser or an Electron app: where typed text can drop
    /// characters, whichever way it is inserted this time.
    @MainActor
    static func dropsTyping(_ pid: pid_t) -> Bool {
        let app = NSRunningApplication(processIdentifier: pid)
        return isElectron(app) || app?.bundleIdentifier.map { chromiumBrowsers.contains($0.lowercased()) } == true
    }

    private static func isElectron(_ app: NSRunningApplication?) -> Bool {
        app?.bundleURL.map {
            FileManager.default.fileExists(
                atPath: $0.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        } ?? false
    }

    /// Long enough for a busy Electron app to read the pasteboard before
    /// what was there is put back; restoring sooner pastes the old text.
    /// ponytail: a fixed wait, no receipt; an app slower than this pastes
    /// the old clipboard. Raise it if that is ever seen.
    static let restoreAfter: Double = 1

    /// Paste the transcript: onto the pasteboard as a transient, concealed
    /// item, ⌘V, and what was there before put back after `restoreAfter`
    /// (see `TranscriptRecall.Ledger`) — or at quit, if that comes first.
    /// With `keepCopy` the transcript is an ordinary copy and stays, and
    /// nothing is read. Only reached where reading is silent (`insertion`).
    /// `lines` keeps a rewrite's line breaks. `replaces`: nothing is read —
    /// the read is what puts up the alert — and nothing put back; the text
    /// goes on as a paste's does, this Mac's only, transient and concealed,
    /// then ⌘V. False when nothing could be pasted; true is no proof it
    /// landed.
    @MainActor
    static func paste(_ text: String, keepCopy: Bool, lines: Bool = false, replaces: Bool = false) -> Bool {
        let text = typeable(text, lines: lines)
        guard !text.isEmpty else { return true }
        guard !keepCopy else { return TranscriptRecall.copy(text, as: .ordinary) && postCommandV() }
        guard !replaces else { return TranscriptRecall.copy(text, as: .paste) && postCommandV() }
        let board = TranscriptRecall.board
        let now = board.changeCount
        var restore = TranscriptRecall.ledger.owed(now: now) ?? snapshot(board, ours: TranscriptRecall.ledger.isOwn(now))
        guard TranscriptRecall.copy(text, as: .paste) else { return false }
        restore.written = board.changeCount
        // Not posted: the caller puts it on the clipboard for ⌘V.
        guard postCommandV() else { return false }
        TranscriptRecall.ledger.pasted(restore)
        TranscriptRecall.settlesOnQuit
        let written = restore.written
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(restoreAfter))
            TranscriptRecall.putBack(written: written)
        }
        return true
    }

    /// What the clipboard holds now, read in full. Reading makes an app
    /// that promised a large item render it, so it happens only when it
    /// will be put back.
    @MainActor
    private static func snapshot(_ board: NSPasteboard, ours: Bool) -> TranscriptRecall.Ledger.Restore {
        let concealed = board.types?.contains(TranscriptRecall.concealedType) ?? false
        let saved = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        return .init(saved: saved, restorable: TranscriptRecall.Ledger.restorable(ours: ours, concealed: concealed), ours: ours)
    }

    /// On the main thread: the layout lookup is Text Input Sources, which
    /// asserts it.
    @MainActor
    private static func postCommandV() -> Bool {
        let v = keyCode(for: "v")
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: v, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: v, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgSessionEventTap)
        posted &+= 1
        up.post(tap: .cgSessionEventTap)
        return true
    }

    /// The key that types `character` with ⌘ held in the current layout:
    /// on Dvorak that is not the QWERTY key, and on "Dvorak – QWERTY ⌘" it
    /// is again. The QWERTY key when the layout cannot be read.
    @MainActor
    private static func keyCode(for character: Character) -> CGKeyCode {
        let qwertyV: CGKeyCode = 9
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return qwertyV }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let wanted = Array(String(character).utf16)
        return data.withUnsafeBytes { bytes -> CGKeyCode in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return qwertyV }
            for code in 0..<128 {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDown), UInt32((cmdKey >> 8) & 0xFF),
                    UInt32(LMGetKbdType()), OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &dead, chars.count,
                    &length, &chars)
                if status == noErr, Array(chars.prefix(length)) == wanted { return CGKeyCode(code) }
            }
            return qwertyV
        }
    }

    private static func postChunk(_ chunk: inout [UniChar]) -> Bool {
        let length = chunk.count
        guard length > 0 else { return true }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
        else { return false }

        // No modifiers, whatever is held: the push-to-talk key or a ⌘ still
        // down would otherwise make each chunk a shortcut instead of text.
        down.flags = []
        up.flags = []
        down.keyboardSetUnicodeString(stringLength: length, unicodeString: &chunk)
        down.post(tap: .cgSessionEventTap)
        posted &+= 1
        up.keyboardSetUnicodeString(stringLength: length, unicodeString: &chunk)
        up.post(tap: .cgSessionEventTap)
        return true
    }
}
