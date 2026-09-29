import Foundation

/// Spoken end-of-take trigger for hands-free dictation: when the live preview
/// hypothesis ends with this phrase, the take finishes as if fn were tapped,
/// and the phrase itself is stripped from the injected text. Matching is
/// case- and punctuation-insensitive.
struct StopPhrase {
    private let tokens: [String]

    init?(_ phrase: String) {
        let toks = Self.normalize(phrase)
        guard !toks.isEmpty else { return nil }
        tokens = toks
    }

    func matchesTail(of text: String) -> Bool {
        let t = Self.normalize(text)
        guard t.count >= tokens.count else { return false }
        return Array(t.suffix(tokens.count)) == tokens
    }

    /// Remove the trailing spoken phrase (plus surrounding punctuation and
    /// whitespace) from a final transcript. Returns the text unchanged when
    /// the tail doesn't match.
    func strip(from text: String) -> String {
        let sep = #"[\s\p{P}]+"#
        let pattern =
            #"[\s\p{P}]*"#
            + tokens.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: sep)
            + #"[\s\p{P}]*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return re.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalize(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}