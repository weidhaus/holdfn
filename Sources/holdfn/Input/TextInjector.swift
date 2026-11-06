import AppKit
import Carbon
import CoreGraphics
import Foundation

/// Posts a string of text at the current cursor location by synthesizing
/// keyboard events with `CGEventKeyboardSetUnicodeString`. Works in nearly
/// every text field on macOS; some Electron apps and secure password fields
/// can drop characters (platform constraint).
enum TextInjector {
    /// Inject the given text at the current cursor location.
    /// Splits long strings into chunks because the underlying API has a
    /// per-event character limit (~20 chars).
    ///
    /// False when an event could not even be created. True is not proof the
    /// text arrived — posting has no receipt — only that nothing failed here.
    @discardableResult
    static func inject(_ text: String) -> Bool {
        let text = typeable(text)
        guard !text.isEmpty else { return true }

        let utf16 = Array(text.utf16)
        let chunkSize = 20
        var index = 0
        var posted = true

        while index < utf16.count {
            let end = min(index + chunkSize, utf16.count)
            var chunk = Array(utf16[index..<end])
            posted = postChunk(&chunk) && posted
            index = end
        }
        return posted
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
    static func typeable(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .lineSeparator, .paragraphSeparator:
                out.append(" ")
            case .control:
                if scalar == "\t" || scalar == "\u{0A}" || scalar == "\u{0B}"
                    || scalar == "\u{0C}" || scalar == "\u{0D}" || scalar == "\u{85}" {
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
    }

    /// Chromium browsers, which drop characters typed this fast as Electron
    /// apps do. Electron apps are found by their framework instead, so a
    /// new one needs no entry here.
    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]

    /// Paste into Chromium, type everywhere else. Pure, so `selftest` can
    /// drive it.
    static func insertion(bundleID: String?, electron: Bool) -> Insertion {
        electron || bundleID.map(chromiumBrowsers.contains) == true ? .paste : .type
    }

    @MainActor
    static func insertion(for pid: pid_t) -> Insertion {
        let app = NSRunningApplication(processIdentifier: pid)
        let electron = app?.bundleURL.map {
            FileManager.default.fileExists(
                atPath: $0.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        } ?? false
        return insertion(bundleID: app?.bundleIdentifier, electron: electron)
    }

    /// Long enough for a busy Electron app to read the pasteboard before
    /// what was there is put back; restoring sooner pastes the old text.
    /// ponytail: a fixed wait, no receipt; an app slower than this pastes
    /// the old clipboard. Raise it if that is ever seen.
    static let restoreAfter: Double = 1

    /// Whether to put the clipboard back: only if nothing has written to it
    /// since the transcript went on — a copy made meanwhile is the person's,
    /// not ours to undo — and never a concealed one, a password a manager
    /// put there and means to clear itself. Pure, so `selftest` can drive it.
    static func shouldRestore(changeCount now: Int, written: Int, concealed: Bool) -> Bool {
        now == written && !concealed
    }

    /// Paste the transcript: onto the pasteboard as a transient, concealed
    /// item, ⌘V, and what was there before put back after `restoreAfter`.
    /// With `keepCopy` the transcript is an ordinary copy and stays. False
    /// when nothing could be pasted; true is no proof it landed.
    @MainActor
    static func paste(_ text: String, keepCopy: Bool) -> Bool {
        let text = typeable(text)
        guard !text.isEmpty else { return true }
        let board = NSPasteboard.general
        let concealed = board.types?.contains(TranscriptRecall.concealedType) ?? false
        // Read only when it will be put back: reading makes an app that
        // promised a large item render it.
        let saved: [NSPasteboardItem] = keepCopy ? [] : (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        guard TranscriptRecall.copy(text, recovery: !keepCopy) else { return false }
        let written = board.changeCount
        // Not posted: the caller leaves it on the clipboard for ⌘V.
        guard postCommandV() else { return false }
        guard !keepCopy else { return true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(restoreAfter))
            guard shouldRestore(changeCount: board.changeCount, written: written, concealed: concealed) else { return }
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
        return true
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
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count,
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

        down.keyboardSetUnicodeString(stringLength: length, unicodeString: &chunk)
        down.post(tap: .cgSessionEventTap)
        up.keyboardSetUnicodeString(stringLength: length, unicodeString: &chunk)
        up.post(tap: .cgSessionEventTap)
        return true
    }
}
