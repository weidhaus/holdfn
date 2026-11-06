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
