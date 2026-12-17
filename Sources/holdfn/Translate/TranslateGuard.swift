import Foundation

/// What a translation must keep of the take, checked before it is typed:
/// a translation that lost a number, a name the vocabulary spells, an
/// address, a product name or a "not" is worse than the take as spoken.
/// Pure.
enum TranslateGuard {
    /// The first thing the translation lost, as the pill says it; nil when
    /// it kept everything.
    static func verdict(source: String, translation: String, from: String, to: String, vocabulary: [String] = []) -> String? {
        if let lost = missing(source: source, translation: translation, vocabulary: vocabulary).first {
            return "the translation dropped \(lost)"
        }
        if negated(source, in: from) == true, negated(translation, in: to) == false {
            return "the translation lost a “not”"
        }
        return nil
    }

    /// What of the source is not in the translation, in the source's order:
    /// numbers, vocabulary terms, emails and web addresses, and words with
    /// a capital inside or in capitals (API, iPhone, HoldFn).
    static func missing(source: String, translation: String, vocabulary: [String] = []) -> [String] {
        var lost: [String] = []
        // Either way round: "15 Uhr" translated as "3 pm" keeps it too.
        let kept = Set(numbers(in: translation).flatMap { [$0.digits] + ($0.clock24.map { [$0] } ?? []) })
        for number in numbers(in: source)
        where !kept.contains(number.digits) && !(number.clock24.map(kept.contains) ?? false) && !lost.contains(number.text) {
            lost.append(number.text)
        }
        let verbatim = vocabulary.filter { !$0.isEmpty && contains(source, $0) }
            + addresses(in: source) + marked(in: source)
        for term in verbatim where !contains(translation, term) && !lost.contains(term) {
            lost.append(term)
        }
        return lost
    }

    /// A run of digits, written as it was, and its digits alone: "4.500",
    /// "4,500", "4'500" and "4 500" are all 4500.
    struct Number: Equatable {
        let text: String
        let digits: String
        /// "3 pm" and "3:00 PM" are 15 in a language that writes the
        /// 24-hour clock.
        var clock24: String?
    }

    static func numbers(in text: String) -> [Number] {
        text.matches(of: /\d+(?:[.,'’ \u{00A0}\u{202F}]\d+)*/).map { match in
            let written = String(match.output)
            let digits = written.filter(\.isNumber)
            let after = text[match.range.upperBound...].prefix(9).lowercased()
            var clock24: String?
            if let hour = Int(digits), (1...11).contains(hour), after.range(of: #"^(?::\d\d)?\s?p\.?m\b"#, options: .regularExpression) != nil {
                clock24 = String(hour + 12)
            }
            return Number(text: written, digits: digits, clock24: clock24)
        }
    }

    /// Emails and web addresses.
    static func addresses(in text: String) -> [String] {
        let email = /[\w.+-]+@[\w-]+(?:\.[\w-]+)+/
        let web = /(?:https?:\/\/|www\.)[^\s]+/
        let found = text.matches(of: email).map { String($0.output) } + text.matches(of: web).map { String($0.output) }
        // A sentence's full stop is not part of the address.
        return found.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)\"'”’")) }
    }

    /// Words in capitals (two letters or more) or with a capital after the
    /// first letter: product names and acronyms a translation must not
    /// touch. Not a part of an email or a web address, which are kept whole.
    static func marked(in text: String) -> [String] {
        var stripped = text
        for address in addresses(in: text) { stripped = stripped.replacingOccurrences(of: address, with: " ") }
        return stripped.matches(of: /[\p{L}\p{N}]+/).map { String($0.output) }.filter { word in
            let letters = word.filter(\.isLetter)
            guard letters.count >= 2 else { return false }
            if letters.allSatisfy(\.isUppercase) { return true }
            return word.dropFirst().contains { $0.isUppercase }
        }
    }

    /// Whether `text` says "not" in `language`'s words; nil when there is
    /// no list for that language.
    static func negated(_ text: String, in language: String) -> Bool? {
        guard let pattern = negations[language] else { return nil }
        let folded = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return folded.range(of: pattern, options: .regularExpression) != nil
    }

    /// Each language's ways of saying "not", whole words. "no" and "nein"
    /// too: "No, I can't make it" said as "Nein, …" keeps its meaning.
    static let negations: [String: String] = [
        "en": #"(?<![\p{L}])(?:not|never|no|nobody|nothing|none)(?![\p{L}])|n't(?![\p{L}])"#,
        "de": #"(?<![\p{L}])(?:nicht|kein\p{L}*|nie|niemals|nein|nichts|niemand)(?![\p{L}])"#,
        "fr": #"(?<![\p{L}])(?:ne|pas|jamais|aucun|aucune|non|rien|personne)(?![\p{L}])|(?<![\p{L}])n'"#,
        "es": #"(?<![\p{L}])(?:no|nunca|jamás|ningún|ninguno|ninguna|nada|nadie)(?![\p{L}])"#,
        "it": #"(?<![\p{L}])(?:non|mai|nessun|nessuno|nessuna|niente|nulla|no)(?![\p{L}])"#,
        "pt": #"(?<![\p{L}])(?:não|nunca|nenhum|nenhuma|nada|ninguém)(?![\p{L}])"#,
        "nl": #"(?<![\p{L}])(?:niet|nooit|geen|nee|niets|niemand)(?![\p{L}])"#,
    ]

    /// `term` in `text` as written, and not inside a longer word: "Tom" is
    /// not in "Tomorrow". A plural "s" after it is allowed: "APIs".
    private static func contains(_ text: String, _ term: String) -> Bool {
        var start = text.startIndex
        while let found = text.range(of: term, range: start..<text.endIndex) {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let after = found.upperBound == text.endIndex ? nil : text[found.upperBound]
            let joined = { (c: Character?) in c.map { $0.isLetter || $0.isNumber } ?? false }
            if !joined(before), !joined(after) || after == "s" { return true }
            start = text.index(after: found.lowerBound)
        }
        return false
    }
}
