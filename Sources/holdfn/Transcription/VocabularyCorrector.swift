import Foundation
import Synchronization

/// User dictionary in ~/Library/Application Support/HoldFn — one term per line,
/// optionally "Term: alias1, alias2" (# for comments). Recognized words that
/// match a term case-insensitively, match an alias, or sit within edit
/// distance 1 of a term (length >= 5, same first letter — so "cantn" fixes
/// to "Canton" but "wanton" is left alone) are rewritten to the term's exact
/// spelling. A term or alias of several words matches those words in a row:
/// "new york times" becomes "New York Times". This is output correction, not decoder biasing; the file format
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
    /// The most words any term or alias has: the longest run `correct` tries.
    private let maxWords: Int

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
        // UTF-16 and Latin-1 files too, as the pane reads them.
        guard FileManager.default.fileExists(atPath: url.path),
            let contents = try? VocabularyText.read(url).text
        else { return nil }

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

            terms.append(Term(text: word, normalized: Self.normalize(word)))
            // Keyed by its words, as `correct` reads the text: keyed with
            // the spaces stripped, "Claude Weidhaus" was looked up as
            // "claude weidhaus" and never found.
            for phrase in [word] + aliases {
                let key = Self.normalizedPhrase(phrase)
                guard !key.isEmpty else { continue }
                exact[key] = word
                maxWords = max(maxWords, key.split(separator: " ").count)
            }
        }

        guard !terms.isEmpty else { return nil }
        self.terms = terms
        self.exact = exact
        self.maxWords = maxWords
    }

    var count: Int { terms.count }

    /// The terms as spelled, for Translate to keep (`TranslateGuard`).
    var spellings: [String] { terms.map(\.text) }

    /// Rewrite matching words/phrases to their canonical spelling, leaving
    /// everything else (punctuation, spacing) untouched.
    func correct(_ text: String) -> String {
        let found = Self.words(in: text)
        guard !found.isEmpty else { return text }
        let ns = text as NSString
        let matches = found.map(\.range)
        let words = found.map(\.text)
        let norms = words.map { Self.normalize($0) }

        // For each position, prefer the longest alias/term phrase match, then
        // fall back to a fuzzy single-word match.
        var replacement = [Int: (span: Int, text: String)]()
        var i = 0
        while i < words.count {
            var matched = false
            for span in stride(from: min(maxWords, words.count - i), through: 1, by: -1) {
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
                let start = matches[idx].location
                let end = matches[idx + span - 1].location + matches[idx + span - 1].length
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

    /// Compiled once: compiled per call, it was most of the 24 ms 300 terms
    /// took to load, twice per term with aliases.
    private static let word = try? NSRegularExpression(pattern: #"[\p{L}\p{N}'’-]+"#)

    /// The words of `text` as `correct` reads them, and where each one is.
    private static func words(in text: String) -> [(range: NSRange, text: String)] {
        guard let re = word else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ($0.range, ns.substring(with: $0.range)) }
    }

    /// How many words `correct` reads in `text`: what a term may have.
    static func wordCount(_ text: String) -> Int { words(in: text).count }

    /// A term or alias as `correct` looks it up: its words, normalised, one
    /// space between them.
    private static func normalizedPhrase(_ s: String) -> String {
        words(in: s).map { normalize($0.text) }.filter { !$0.isEmpty }.joined(separator: " ")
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

    /// True when the dictionary in play changed. Runs as the key goes down,
    /// so a changed file is taken parsed from `VocabularyCache`, and only
    /// parsed here when nothing has yet: an edit made outside HoldFn that a
    /// take follows before the minute check has seen it.
    @discardableResult
    mutating func refresh(url: URL = VocabularyCorrector.resolvedURL) -> Bool {
        guard let modified = VocabularyCache.modified(url) else {
            defer { loaded = nil; corrector = nil }
            return loaded != nil
        }
        if let loaded, loaded.url == url, loaded.modified == modified { return false }
        loaded = (url, modified)
        corrector = VocabularyCache.corrector(url, modified: modified)
        return true
    }
}

/// The dictionary parsed ahead of the take that needs it, by file and
/// modification date. Parsed as the key went down, an edit cost that take
/// 24 ms before it could start listening. The pane's Save and Add Selection
/// parse what they wrote, the daemon its file at launch and once a minute
/// (`prepare`), all off the main thread.
enum VocabularyCache {
    private struct State {
        var url: URL?
        var modified: Date?
        var corrector: VocabularyCorrector?
        /// How many times a file was parsed: how `selftest` sees that a key
        /// going down after `prepare` parsed nothing.
        var parses = 0
    }

    private static let state = Mutex(State())

    static var parses: Int { state.withLock { $0.parses } }

    static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// The file as of `modified`: parsed already, or parsed now and kept.
    /// Stat before reading, so content newer than its date is only ever
    /// parsed again, never kept under a newer date than it has.
    static func corrector(_ url: URL, modified: Date) -> VocabularyCorrector? {
        let kept: VocabularyCorrector?? = state.withLock {
            $0.url == url && $0.modified == modified ? .some($0.corrector) : nil
        }
        if let kept { return kept }
        let parsed = VocabularyCorrector(url: url)
        state.withLock {
            $0 = State(url: url, modified: modified, corrector: parsed, parses: $0.parses + 1)
        }
        return parsed
    }

    /// Parse the file in play now, off the main thread, unless it already is.
    static func prepare(_ url: URL = VocabularyCorrector.resolvedURL) {
        DispatchQueue.global(qos: .utility).async { warm(url) }
    }

    /// `prepare`, on the calling thread.
    static func warm(_ url: URL) {
        guard let modified = modified(url) else { return }
        _ = corrector(url, modified: modified)
    }
}