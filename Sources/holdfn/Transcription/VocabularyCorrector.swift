import Foundation

/// User dictionary in ~/Library/Application Support/HoldFn — one term per line,
/// optionally "Term: alias1, alias2" (# for comments). Recognized words that
/// match a term case-insensitively, match an alias, or sit within edit
/// distance 1 of a term (length >= 5, same first letter — so "kanton" fixes
/// to "Canton" but "wanton" is left alone) are rewritten to the term's exact
/// spelling. This is output correction, not decoder biasing; the file format
/// matches FluidAudio's simple vocabulary format, so a later upgrade to CTC
/// vocabulary boosting can read the very same file.
struct VocabularyCorrector {
    private struct Term {
        let text: String
        let normalized: String
    }

    private let terms: [Term]
    /// normalized token sequence (spaces between words) -> canonical spelling
    private let exact: [String: String]
    private let maxAliasWords: Int

    /// Where a new dictionary goes. ~/.config is invisible in Finder, which
    /// is a poor home for a file whose whole purpose is that the user opens
    /// and edits it. An existing one there still works — see `resolvedURL`.
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HoldFn/vocabulary.txt")

    static let legacyURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/holdfn/vocabulary.txt")

    /// The dictionary actually in play: the new location when it exists, the
    /// old one otherwise. No copying — the user wrote this file by hand and
    /// gets to decide where it lives.
    static var resolvedURL: URL {
        FileManager.default.fileExists(atPath: defaultURL.path) ? defaultURL : legacyURL
    }

    init?(url: URL = VocabularyCorrector.resolvedURL) {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }

        var terms: [Term] = []
        var exact: [String: String] = [:]
        var maxWords = 1

        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            let word: String
            var aliases: [String] = []
            if let colon = line.firstIndex(of: ":") {
                word = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                aliases = line[line.index(after: colon)...]
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            } else {
                word = line
            }
            guard !word.isEmpty else { continue }

            let norm = Self.normalize(word)
            terms.append(Term(text: word, normalized: norm))
            exact[norm] = word
            for alias in aliases {
                let a = Self.normalizedPhrase(alias)
                exact[a] = word
                maxWords = max(maxWords, a.split(separator: " ").count)
            }
        }

        guard !terms.isEmpty else { return nil }
        self.terms = terms
        self.exact = exact
        self.maxAliasWords = maxWords
    }

    var count: Int { terms.count }

    /// Rewrite matching words/phrases to their canonical spelling, leaving
    /// everything else (punctuation, spacing) untouched.
    func correct(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"[\p{L}\p{N}'’-]+"#) else { return text }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        let words = matches.map { ns.substring(with: $0.range) }
        let norms = words.map { Self.normalize($0) }

        // For each position, prefer the longest alias/term phrase match, then
        // fall back to a fuzzy single-word match.
        var replacement = [Int: (span: Int, text: String)]()
        var i = 0
        while i < words.count {
            var matched = false
            for span in stride(from: min(maxAliasWords, words.count - i), through: 1, by: -1) {
                let key = norms[i..<(i + span)].joined(separator: " ")
                if let canonical = exact[key] {
                    replacement[i] = (span, canonical)
                    i += span
                    matched = true
                    break
                }
            }
            if matched { continue }
            if let canonical = fuzzyMatch(norms[i]) {
                replacement[i] = (1, canonical)
            }
            i += 1
        }
        guard !replacement.isEmpty else { return text }

        // Rebuild right-to-left so earlier ranges stay valid.
        var out = ns
        var idx = words.count - 1
        while idx >= 0 {
            if let (span, canonical) = replacement[idx] {
                let start = matches[idx].range.location
                let end = matches[idx + span - 1].range.location + matches[idx + span - 1].range.length
                out = out.replacingCharacters(
                    in: NSRange(location: start, length: end - start), with: canonical) as NSString
            }
            idx -= 1
        }
        return out as String
    }

    private func fuzzyMatch(_ norm: String) -> String? {
        guard norm.count >= 4 else { return nil }
        for term in terms where term.normalized.count >= 4 {
            if norm == term.normalized { return term.text }
            guard norm.first == term.normalized.first,
                abs(norm.count - term.normalized.count) <= 1,
                // Short terms get a tighter anchor: both ends must match, so
                // e.g. "eden" never rewrites to a 4-letter "edel".
                norm.count >= 5 || term.normalized.count >= 5
                    || norm.last == term.normalized.last,
                editDistanceAtMostOne(norm, term.normalized)
            else { continue }
            return term.text
        }
        return nil
    }

    /// True when the Damerau-Levenshtein distance between a and b is <= 1
    /// (one substitution, insertion, deletion, or adjacent transposition —
    /// "edle" -> "edel" counts as a single edit).
    private func editDistanceAtMostOne(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b)
        if x.count == y.count {
            var diffs: [Int] = []
            for i in 0..<x.count where x[i] != y[i] {
                diffs.append(i)
                if diffs.count > 2 { return false }
            }
            if diffs.count == 1 { return true }
            // Exactly one adjacent transposition.
            return diffs.count == 2 && diffs[1] == diffs[0] + 1
                && x[diffs[0]] == y[diffs[1]] && x[diffs[1]] == y[diffs[0]]
        }
        // Lengths differ by one: allow a single insertion/deletion.
        if abs(x.count - y.count) != 1 { return false }
        let (long, short) = x.count > y.count ? (x, y) : (y, x)
        var i = 0, j = 0, skipped = false
        while i < long.count, j < short.count {
            if long[i] == short[j] {
                i += 1
                j += 1
            } else if !skipped {
                skipped = true
                i += 1
            } else {
                return false
            }
        }
        return true
    }

    private static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func normalizedPhrase(_ s: String) -> String {
        s.split(separator: " ").map { normalize(String($0)) }.filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// The dictionary as of the next take.
///
/// Built once at launch it went stale on the first edit, and stayed nil for
/// the whole run when the file did not exist yet — which is exactly the state
/// someone is in when they open the Vocabulary pane for the first time. One
/// stat per take: reloaded when the modification time changes, picked up
/// when the file appears, dropped when it goes.
struct VocabularyFile {
    private var loaded: (url: URL, modified: Date)?
    private(set) var corrector: VocabularyCorrector?

    /// True when the dictionary in play changed.
    @discardableResult
    mutating func refresh(url: URL = VocabularyCorrector.resolvedURL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let modified = attributes?[.modificationDate] as? Date else {
            defer { loaded = nil; corrector = nil }
            return loaded != nil
        }
        if let loaded, loaded.url == url, loaded.modified == modified { return false }
        loaded = (url, modified)
        corrector = VocabularyCorrector(url: url)
        return true
    }
}