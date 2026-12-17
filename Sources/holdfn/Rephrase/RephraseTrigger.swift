import CoreGraphics
import Foundation

/// How a take is rewritten before it is typed.
///
/// Asked for by a word said after a pause at the very end of the take, or
/// by holding a modifier during it (`RephraseModifier`), which always means
/// `.rephrase`.
/// The text already typed is never touched: only this take, before it lands.
enum RephraseStyle: String, CaseIterable, Sendable {
    /// Rambling, repeats and false starts out, grammar fixed: what was said,
    /// as written text.
    case rephrase
    /// The same, laid out as an email.
    case email
    /// Condensed.
    case shorter

    /// As Settings names it.
    var title: String {
        switch self {
        case .rephrase: return "Rephrase"
        case .email: return "As email"
        case .shorter: return "Shorter"
        }
    }

    /// The pill while the model works.
    var working: String {
        switch self {
        case .rephrase: return "Rephrasing…"
        case .email: return "As email…"
        case .shorter: return "Shortening…"
        }
    }

    /// What it does, under its words in Settings.
    var blurb: String {
        switch self {
        case .rephrase: return "Removes rambling, repeats and false starts, and fixes the grammar. Keeps your meaning, tone and language."
        case .email: return "Lays it out as an email: greeting, paragraphs, and a sign-off only if you implied one."
        case .shorter: return "Condenses it, keeping every name, number and decision."
        }
    }

    /// The words that ask for it, English first, then German: matched in a
    /// take of either language.
    var defaultWords: [String] {
        switch self {
        case .rephrase: return ["rephrase", "umformulieren"]
        case .email: return ["as email", "als E-Mail"]
        case .shorter: return ["shorter", "kürzer"]
        }
    }

    /// Where its words are kept in the settings file, as a list.
    var key: String { "rephrase_words_\(rawValue)" }
}

/// The modifier that, held with the key at any moment of a take — or as
/// the tap that ends a locked one — has it rephrased with nothing said.
/// Read from the hotkey tap's flagsChanged events, which it already reads;
/// never a keyDown (`HotkeyMonitor.modifierCounts`).
enum RephraseModifier: String, CaseIterable, Sendable {
    case shift, option, control

    var flag: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        }
    }

    var label: String {
        switch self {
        case .shift: return "⇧ Shift"
        case .option: return "⌥ Option"
        case .control: return "⌃ Control"
        }
    }

    /// The ones that do not clash. Not the push-to-talk key's own modifier —
    /// held, it is the take — and not the hands-free latch's, which held
    /// past `HotkeyMonitor.latchDwell` locks the take open instead.
    static func options(hotkey: Hotkey, latch: LatchKey?) -> [RephraseModifier] {
        allCases.filter { !hotkey.flag.contains($0.flag) && $0.flag != latch?.flag }
    }

    /// The modifier this take listens for: nil when it is switched off
    /// ("off"), the stored one while it still fits, otherwise the first that
    /// does — ⇧, unless ⇧ is the hotkey or the latch. Pure.
    static func resolve(_ stored: String?, hotkey: Hotkey, latch: LatchKey?) -> RephraseModifier? {
        guard stored != off else { return nil }
        let fits = options(hotkey: hotkey, latch: latch)
        if let stored, let chosen = RephraseModifier(rawValue: stored), fits.contains(chosen) { return chosen }
        return fits.first
    }

    static let off = "off"
}

/// What does the rewriting: Apple's on-device model, a text model the
/// user's oMLX server serves, or one Ollama or LM Studio serves on this Mac.
/// Stored as "apple", or with its server's prefix as oMLX's speech models
/// are ("omlx:qwen3-8b", "ollama:llama3.2").
enum RephraseModel: Equatable, Sendable {
    case apple
    case omlx(String)
    case local(LocalModelServer, String)

    init(stored: String?) {
        let stored = stored ?? ""
        if let name = OMLX.name(in: stored) {
            self = .omlx(name)
        } else if let found = LocalModelServer.parse(stored) {
            self = .local(found.server, found.model)
        } else {
            self = .apple
        }
    }

    var stored: String {
        switch self {
        case .apple: return "apple"
        case .omlx(let name): return OMLX.id(for: name)
        case .local(let server, let name): return server.id(for: name)
        }
    }
}

/// Rephrase's settings, read from the file as each take's key goes down, so
/// a change in Settings applies from the next take.
struct RephraseSettings: Equatable, Sendable {
    var on = true
    var words: [RephraseStyle: [String]] = Dictionary(uniqueKeysWithValues: RephraseStyle.allCases.map { ($0, $0.defaultWords) })
    /// As stored: a `RephraseModifier`, "off", or nil for the default.
    var modifier: String?
    var model = RephraseModel.apple
    /// Seconds before the take is typed as spoken.
    var timeout = RephraseSettings.defaultTimeout

    static let defaultTimeout: Double = 15

    /// The settings file's keys; each style's words are under `style.key`.
    static let onKey = "rephrase", modifierKey = "rephrase_modifier", modelKey = "rephrase_model"
    static let timeoutKey = "rephrase_timeout"

    static func fromFile() -> RephraseSettings {
        let file = Config.load() ?? [:]
        var settings = RephraseSettings()
        settings.on = file[onKey] as? Bool ?? true
        for style in RephraseStyle.allCases {
            if let list = file[style.key] as? [String] { settings.words[style] = list }
        }
        settings.modifier = file[modifierKey] as? String
        settings.model = RephraseModel(stored: file[modelKey] as? String)
        if let seconds = (file[timeoutKey] as? NSNumber)?.doubleValue {
            settings.timeout = min(max(seconds, 3), 120)
        }
        return settings
    }

    /// The words Settings shows in one field, as a list: split at commas,
    /// trimmed, blanks dropped.
    static func words(from typed: String) -> [String] {
        typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Settings' field for a style's words, written back. Emptied, the style
    /// is back on its defaults — which the empty field shows as its
    /// placeholder — rather than left with no words at all.
    static func save(words typed: String, for style: RephraseStyle) throws {
        let list = words(from: typed)
        if list.isEmpty { try Config.remove(style.key) } else { try Config.set(style.key, to: list) }
    }
}

/// Finding the words that ask for a rewrite at the end of a take.
enum RephraseTrigger {
    /// One word of a transcript, folded for matching, and where it is.
    struct Word: Equatable {
        let text: String
        let range: Range<String.Index>
    }

    /// Words skipped between a phrase's own: "as an email" is "as email".
    static let articles: Set<String> = ["a", "an", "eine"]

    /// The words of `text`, lower-cased, with punctuation, quotes and the
    /// commas Parakeet and Whisper put in between them gone. "e-mail", "E
    /// Mail" and "mail" are all "email".
    static func words(_ text: String) -> [Word] {
        var out: [Word] = []
        for match in text.matches(of: /[\p{L}\p{M}\p{N}]+/) {
            var word = match.output.lowercased()
            var range = match.range
            if word == "mail", let last = out.last, last.text == "e",
                text[last.range.upperBound..<range.lowerBound].allSatisfy({ $0 == " " || $0 == "-" || $0 == "\u{2011}" })
            {
                range = last.range.lowerBound..<range.upperBound
                out.removeLast()
            }
            if word == "mail" { word = "email" }
            out.append(Word(text: word, range: range))
        }
        return out
    }

    /// The style the take's last words ask for, and the take without them —
    /// or nil when they ask for none. Only at the very end, only after a
    /// pause the transcript shows (`pauses`), and only with something before
    /// it: "…the invoice as an email?" and "…getting shorter." are what was
    /// said, and a take that is nothing but a trigger is typed. Pure.
    static func match(_ text: String, words triggers: [RephraseStyle: [String]]) -> (style: RephraseStyle, text: String)? {
        let spoken = words(text)
        // Longest first, so a phrase is never beaten by its own last word.
        let phrases = RephraseStyle.allCases.flatMap { style in
            (triggers[style] ?? []).map { (style, words($0).map(\.text)) }
        }
        .filter { !$0.1.isEmpty }
        .sorted { $0.1.count > $1.1.count }
        for (style, phrase) in phrases {
            guard let start = start(of: phrase, endingAt: spoken), start > 0,
                pauses(text[spoken[start - 1].range.upperBound..<spoken[start].range.lowerBound])
            else { continue }
            return (style, before(spoken[start].range.lowerBound, in: text))
        }
        return nil
    }

    /// Whether what stands between the take and its trigger is a clause
    /// break — a comma, full stop, question or exclamation mark, semicolon,
    /// colon, dash or ellipsis — which is how Parakeet and Whisper write the
    /// pause before it. A hyphen joining two words is none.
    private static func pauses(_ gap: Substring) -> Bool {
        gap.contains { ",.!?;:…–—".contains($0) } || (gap.contains("-") && gap.contains(where: \.isWhitespace))
    }

    /// Where `phrase` begins in `spoken` if `spoken` ends with it, an article
    /// allowed between its words.
    private static func start(of phrase: [String], endingAt spoken: [Word]) -> Int? {
        var i = spoken.count - 1
        var j = phrase.count - 1
        while j >= 0 {
            guard i >= 0 else { return nil }
            if spoken[i].text == phrase[j] {
                j -= 1
            } else if j == phrase.count - 1 || !articles.contains(spoken[i].text) {
                return nil
            }
            i -= 1
        }
        return i + 1
    }

    /// The take up to the trigger, without the comma, dash or opening quote
    /// that led into it. A full stop, question or exclamation mark stays: it
    /// ended the sentence before the trigger.
    private static func before(_ end: String.Index, in text: String) -> String {
        var kept = text[..<end]
        while let last = kept.last, last.isWhitespace || ",;:–—-\"'“„‘‚«‹(".contains(last) { kept.removeLast() }
        return String(kept)
    }
}

/// What one take asks of the rewrite: its settings as the key went down,
/// whether the modifier was held, and the Apple session warmed for it.
struct RephraseRequest: Sendable {
    let settings: RephraseSettings
    let modifierHeld: Bool
    var warm: AppleRephrase.Warm?
    /// The app's tone, which shapes the rewrite and formats what is typed.
    var tone: Tone?
    /// Set when the command modifier was held: the take is a command.
    var command: CommandRequest?
}

extension TakeSession {
    /// The order a transcript is worked on: the stop phrase off its end,
    /// then a rephrase trigger, and only then `polish` — fillers and the
    /// vocabulary — which would otherwise reach the trigger first and could
    /// spell it into something that no longer matches. The modifier asks for
    /// `.rephrase` with nothing said. `text` loses only a trigger that
    /// matched, and keeps it when nothing else would be left; `spoken` keeps
    /// it either way, as Rephrase off would type it — what Copy Last
    /// Transcript has. Pure, so `selftest` can drive it.
    nonisolated static func prepare(
        _ raw: String, stopPhrase: String?, rephrase: RephraseRequest?, polish: (String) -> String
    ) -> (text: String, style: RephraseStyle?, spoken: String) {
        var draft = raw
        if let phrase = stopPhrase.flatMap(StopPhrase.init) { draft = phrase.strip(from: draft) }
        let spoken = polish(draft)
        guard let rephrase else { return (spoken, nil, spoken) }
        if let found = RephraseTrigger.match(draft, words: rephrase.settings.words) {
            let text = polish(found.text)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (text, found.style, spoken) }
        }
        // A tone set to shape every take here asks for the rewrite itself.
        let always = rephrase.modifierHeld || rephrase.tone.map { $0.everyTake && $0.shapesRewrite } == true
        return (spoken, always ? .rephrase : nil, spoken)
    }
}
