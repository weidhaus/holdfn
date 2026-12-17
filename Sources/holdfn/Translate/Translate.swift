import Foundation
import NaturalLanguage

/// A language Translate can write in. Stored by its ISO code.
struct TranslateLanguage: Equatable, Hashable, Identifiable, Sendable {
    /// ISO 639-1, and "zh-Hans" for Simplified Chinese.
    let code: String
    /// As the pickers and the pill name it.
    let name: String

    var id: String { code }

    /// The languages the pickers offer, in this order.
    static let all: [TranslateLanguage] = [
        .init(code: "de", name: "German"),
        .init(code: "en", name: "English"),
        .init(code: "fr", name: "French"),
        .init(code: "es", name: "Spanish"),
        .init(code: "it", name: "Italian"),
        .init(code: "pt", name: "Portuguese"),
        .init(code: "nl", name: "Dutch"),
        .init(code: "pl", name: "Polish"),
        .init(code: "sv", name: "Swedish"),
        .init(code: "da", name: "Danish"),
        .init(code: "cs", name: "Czech"),
        .init(code: "tr", name: "Turkish"),
        .init(code: "uk", name: "Ukrainian"),
        .init(code: "ja", name: "Japanese"),
        .init(code: "zh-Hans", name: "Chinese (Simplified)"),
        .init(code: "ko", name: "Korean"),
    ]

    static func find(_ code: String?) -> TranslateLanguage? {
        guard let code else { return nil }
        return all.first { $0.code == code }
    }

    /// Any language NaturalLanguage names, for the source of a take: one of
    /// ours by its own name, any other by its English name.
    static func named(_ code: String) -> TranslateLanguage {
        if let ours = find(code) { return ours }
        let name = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        return TranslateLanguage(code: code, name: name)
    }

    /// The name TranslateGemma's prompt uses: "Chinese" alone would leave
    /// the script to chance.
    var promptName: String { code == "zh-Hans" ? "Simplified Chinese" : name }

    /// What NaturalLanguage calls it.
    var natural: NLLanguage { code == "zh-Hans" ? .simplifiedChinese : NLLanguage(rawValue: code) }

    /// The language of `text`, as NaturalLanguage reads it; nil when it
    /// cannot tell. Pure.
    static func detect(_ text: String) -> TranslateLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage, found != .undetermined else { return nil }
        if found == .simplifiedChinese || found == .traditionalChinese { return named("zh-Hans") }
        return named(found.rawValue)
    }
}

/// What does the translating: HoldFn's own model, run on this Mac, or a
/// text model the user's oMLX serves. Stored as "holdfn", or as oMLX's
/// models are ("omlx:qwen3-8b").
enum TranslateModel: Equatable, Sendable {
    case local
    case omlx(String)

    init(stored: String?) {
        if let stored, let name = OMLX.name(in: stored) { self = .omlx(name) } else { self = .local }
    }

    var stored: String {
        switch self {
        case .local: return "holdfn"
        case .omlx(let name): return OMLX.id(for: name)
        }
    }
}

/// Translate's settings, read from the file as each take's key goes down,
/// so a change applies from the next take.
struct TranslateSettings: Equatable, Sendable {
    var on = false
    var target = "de"
    var model = TranslateModel.local
    /// Seconds before the take is typed as spoken. Longer than Rephrase's:
    /// the first take after a while loads the model.
    var timeout = TranslateSettings.defaultTimeout

    static let defaultTimeout: Double = 20

    static let onKey = "translate", targetKey = "translate_to", modelKey = "translate_model"
    static let timeoutKey = "translate_timeout"

    static func fromFile() -> TranslateSettings { from(Config.load() ?? [:]) }

    /// Pure, so `selftest` can read a file it made up.
    static func from(_ file: [String: Any]) -> TranslateSettings {
        var settings = TranslateSettings()
        settings.on = file[onKey] as? Bool ?? false
        if let code = file[targetKey] as? String, TranslateLanguage.find(code) != nil { settings.target = code }
        settings.model = TranslateModel(stored: file[modelKey] as? String)
        if let seconds = (file[timeoutKey] as? NSNumber)?.doubleValue {
            settings.timeout = min(max(seconds, 3), 120)
        }
        return settings
    }

    /// The keys as `from` reads them back.
    var file: [String: Any] {
        [Self.onKey: on, Self.targetKey: target, Self.modelKey: model.stored, Self.timeoutKey: timeout]
    }
}

/// Whether a take is translated, and into what.
enum TranslatePlan {
    /// The language a take is written in: the tone's choice where it makes
    /// one, the Translate page's otherwise; nil when it is typed as spoken.
    /// Pro only. Pure.
    static func target(pro: Bool, settings: TranslateSettings, tone: Tone?) -> String? {
        guard pro else { return nil }
        switch tone?.writeIn {
        case nil: return settings.on ? settings.target : nil
        case Tone.writeInOff?: return nil
        case let code?: return TranslateLanguage.find(code)?.code
        }
    }

    /// The take's own language, or nil when it already is `target` and
    /// needs no translation. A take whose language cannot be told is taken
    /// to be in `fallback`'s. Pure but for NaturalLanguage.
    static func source(of text: String, target: String, fallback: String) -> TranslateLanguage? {
        let source = TranslateLanguage.detect(text) ?? TranslateLanguage.named(fallback)
        return source.code == target ? nil : source
    }

    /// The Mac's own language, for a take too short to tell.
    static var macLanguage: String {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "en" } ?? "en"
        return code == "zh" ? "zh-Hans" : code
    }
}
