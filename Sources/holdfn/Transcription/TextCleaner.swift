import Foundation

/// Post-transcription cleanup that models don't do for us.
enum TextCleaner {
    /// Spoken disfluencies worth deleting, in English and German. Deliberately
    /// short and conservative — "er"/"ah"/"hmm" are left alone because they
    /// collide with real words and intentional interjections. Bare "um" is
    /// one only outside German (`removeFillers`).
    private static let fillers = #"umm+|uh+m*|erm+|äh+m*|öhm+"#
    private static func fillerPattern(_ fillers: String) -> String { #"(?i)\b(?:"# + fillers + #")\b[,.…]*\s*"# }
    /// A filler set off by commas leaves one: "Ich glaube, äh, dass" is
    /// "Ich glaube, dass" — German needs that comma, and so does a list.
    private static func commaFillers(_ fillers: String) -> String { #"(?i),\s*\b(?:"# + fillers + #")\b\s*,\s*"# }
    /// Except right after the German "um": "ich komme um, äh, drei" is "ich
    /// komme um drei", not "ich komme um, drei".
    private static let afterUm = #"(?i)\b(um)\s*,\s*\b(?:"# + fillers + #")\b\s*,\s*"#

    /// Words common in German speech and rare in English, as German writes
    /// them: lower case, or capitalised to start a sentence — never in
    /// capitals, so "MIT" is not "mit".
    private static let germanWords: Set<String> = [
        "ich", "wir", "uns", "sich", "und", "nicht", "ist", "sind", "das", "dass", "der", "zu", "mit", "auch",
        "noch", "schon", "ihn", "sie", "uhr", "ein", "eine", "einen", "nach", "bei", "oder", "aber", "wenn",
        "dann", "bitte", "heute", "morgen", "jetzt", "hier", "doch", "kann", "muss", "habe", "haben", "wird",
        "gibt", "wie", "es",
    ]

    /// A take reads as German with two different German words in it, or
    /// one and a letter only German has. One alone is a name or a borrowing:
    /// "Das Boot", "MIT".
    /// ponytail: a word list, not language detection. A German take this
    /// short ("Um 10 Uhr") reads as English and loses its "um"; widen the
    /// list if that is ever seen.
    static func readsGerman(_ text: String) -> Bool {
        let found = Set(text.split { !$0.isLetter }.compactMap { word -> String? in
            let lower = word.lowercased()
            guard germanWords.contains(lower), word.dropFirst().allSatisfy(\.isLowercase) else { return nil }
            return lower
        })
        return found.count >= 2 || (!found.isEmpty && text.contains { "äöüßÄÖÜ".contains($0) })
    }

    /// Strip filler words, tidy the punctuation/spacing damage that leaves
    /// behind, and re-capitalize the first letter (a leading "Um, so…"
    /// otherwise becomes "so…"). Bare "um" goes anywhere in a take that does
    /// not read as German, and never from one that does: there it is "um 10
    /// Uhr" and "ich ziehe um".
    static func removeFillers(_ text: String) -> String {
        let german = readsGerman(text)
        let words = german ? fillers : "um+|" + fillers
        var out = text
        if german { out = out.replacingOccurrences(of: afterUm, with: "$1 ", options: .regularExpression) }
        out = out.replacingOccurrences(of: commaFillers(words), with: ", ", options: .regularExpression)
        out = out.replacingOccurrences(of: fillerPattern(words), with: "", options: .regularExpression)
        out = out.replacingOccurrences(
            of: #"\s+([,.!?;:])"#, with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(
            of: #"\s{2,}"#, with: " ", options: .regularExpression)
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return capitalizeFirst(out)
    }

    static func capitalizeFirst(_ s: String) -> String {
        guard let i = s.firstIndex(where: { $0.isLetter }), s[i].isLowercase else { return s }
        return s.replacingCharacters(in: i...i, with: String(s[i]).uppercased())
    }
}
