import Foundation
import NaturalLanguage

/// A recording's language: the one Parakeet's transcript is in (D13), or the
/// one Apple's transcriber was given (the live preview's, §5.5). The UI itself
/// is English (D8).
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

    /// Parakeet names no language (§8.2), so the transcript's text decides,
    /// between the two HoldFn has; nil when there is no text to tell.
    /// ponytail: two languages; a French recording counts as the nearer one. Add cases for a third.
    static func recognised(in text: String) -> Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(text)
        switch recognizer.dominantLanguage {
        case .german?: return .german
        case .english?: return .english
        default: return nil
        }
    }

    /// Settings' default: the first of the iPhone's languages that HoldFn has, else English.
    static var preferred: Language {
        let codes = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        return codes.lazy.compactMap { code in allCases.first { $0.rawValue.hasPrefix(code + "-") } }.first ?? .english
    }
}
