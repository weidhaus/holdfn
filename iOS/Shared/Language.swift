import Foundation

/// A recording's language. Apple's transcriber takes one locale per recording,
/// so the user picks it (§1, §5.5); the UI itself is English (D8).
enum Language: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case german = "de-DE"
    case english = "en-US"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    /// Each in its own language, as the spec writes them.
    var name: String {
        switch self {
        case .german: "Deutsch"
        case .english: "English"
        }
    }

    /// In the UI's English sentences: "Waiting for the German speech model".
    var english: String {
        switch self {
        case .german: "German"
        case .english: "English"
        }
    }

    /// Settings' default: the first of the iPhone's languages that HoldFn has, else English.
    static var preferred: Language {
        let codes = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        return codes.lazy.compactMap { code in allCases.first { $0.rawValue.hasPrefix(code + "-") } }.first ?? .english
    }
}
