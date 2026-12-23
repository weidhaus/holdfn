import Foundation

/// A language you dictate in, chosen in setup and in Settings › General.
/// HoldFn's ready-made commands come in the languages chosen; HoldFn's own
/// words stay English.
struct SpokenLanguage: Equatable, Sendable, Identifiable {
    let code: String
    /// Written in the language itself: someone looking for theirs reads it.
    let name: String
    var id: String { code }

    static let all: [SpokenLanguage] = [
        SpokenLanguage(code: "en", name: "English"),
        SpokenLanguage(code: "de", name: "Deutsch"),
        SpokenLanguage(code: "fr", name: "Français"),
        SpokenLanguage(code: "es", name: "Español"),
        SpokenLanguage(code: "it", name: "Italiano"),
    ]

    static let key = "languages"

    /// The ones chosen, in `all`'s order: what is stored, or else the Mac's
    /// own languages that are offered, or else English. Pure.
    static func chosen(stored: Any?, preferred: [String]) -> [String] {
        let picked = (stored as? [String]) ?? preferred.map { Locale(identifier: $0).language.languageCode?.identifier ?? $0 }
        let offered = all.map(\.code).filter(picked.contains)
        return offered.isEmpty ? ["en"] : offered
    }

    static func fromFile() -> [String] {
        chosen(stored: Config.load()?[key], preferred: Locale.preferredLanguages)
    }

    /// Store a new choice, and bring the saved commands along
    /// (`SavedCommands.adopt`).
    static func save(_ codes: [String], commands url: URL = SavedCommands.defaultURL) throws {
        let before = fromFile()
        let now = chosen(stored: codes, preferred: [])
        try Config.set(key, to: now)
        try SavedCommands.adopt(from: before, to: now, at: url)
    }
}
