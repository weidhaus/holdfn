import Foundation

/// Post-transcription cleanup that models don't do for us.
enum TextCleaner {
    /// Spoken disfluencies worth deleting, in English and German. Deliberately
    /// short and conservative — "er"/"ah"/"hmm" are left alone because they
    /// collide with real words and intentional interjections.
    private static let fillers = #"umm+|uh+m*|erm+|äh+m*|öhm+"#
    private static let fillerPattern = #"(?i)\b(?:"# + fillers + #")\b[,.…]*\s*"#
    /// A filler set off by commas takes both with it: "ich komme um, äh,
    /// drei" is "ich komme um drei", not "ich komme um, drei".
    private static func commaFillers(um: Bool) -> String {
        #"(?i),\s*\b(?:"# + fillers + (um ? "|um" : "") + #")\b\s*,\s*"#
    }

    /// Bare "um" is also the German "um" ("um 10 Uhr", "ich ziehe um"), so
    /// it goes only where it is plainly a hesitation — punctuation right
    /// after it — and never from a take that reads as German.
    private static let bareUmPattern = #"(?i)\bum\b(?=\s*[,.…!?;:])[,.…]*\s*"#

    /// Words common in German speech and rare in English, plus the letters
    /// only German has.
    /// ponytail: a word list, not language detection. A German take with
    /// none of these loses an "um" before punctuation; widen the list if
    /// that is ever seen.
    private static let germanPattern =
        #"(?i)[äöüß]|\b(?:ich|wir|uns|sich|und|nicht|ist|sind|das|dass|der|zu|mit|auch|noch|schon|ihn|sie|Uhr)\b"#

    /// Strip filler words, tidy the punctuation/spacing damage that leaves
    /// behind, and re-capitalize the first letter (a leading "Um, so…"
    /// otherwise becomes "so…").
    static func removeFillers(_ text: String) -> String {
        let german = text.range(of: germanPattern, options: .regularExpression) != nil
        var out = text
        out = out.replacingOccurrences(of: commaFillers(um: !german), with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: fillerPattern, with: "", options: .regularExpression)
        if !german { out = out.replacingOccurrences(of: bareUmPattern, with: "", options: .regularExpression) }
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
