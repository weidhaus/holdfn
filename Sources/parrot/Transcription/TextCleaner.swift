import Foundation

/// Post-transcription cleanup that models don't do for us.
enum TextCleaner {
    /// Spoken disfluencies worth deleting. Deliberately short and
    /// conservative — "er"/"ah"/"hmm" are left alone because they collide
    /// with real words and intentional interjections.
    private static let fillerPattern = #"(?i)\b(?:um+|uh+|uhm|erm)\b[,.…]*\s*"#

    /// Strip filler words, tidy the punctuation/spacing damage that leaves
    /// behind, and re-capitalize the first letter (a leading "Um, so…"
    /// otherwise becomes "so…").
    static func removeFillers(_ text: String) -> String {
        var out = text.replacingOccurrences(
            of: fillerPattern, with: "", options: .regularExpression)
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