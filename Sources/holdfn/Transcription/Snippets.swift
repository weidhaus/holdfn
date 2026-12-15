import Foundation

/// A phrase you say, and the text HoldFn types in its place: "my email"
/// becomes your address, "my phone number" your number.
struct Snippet: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var trigger: String
    var text: String
}

/// Your snippets, matched in a take after the vocabulary has had its go
/// (`TakeSession.polish`): a term like "Weidhaus" never rewrites the address
/// a snippet typed. Kept in ~/Library/Application Support/HoldFn/snippets.json,
/// readable by you alone, and never sent anywhere.
enum Snippets {
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HoldFn/snippets.json")

    /// The snippets in the file; none when there is no file or it does not read.
    static func read(_ url: URL = defaultURL) -> [Snippet] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Snippet].self, from: data)) ?? []
    }

    /// Written whole and atomically, owner-only: it holds your own details.
    static func write(_ snippets: [Snippet], to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snippets).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// `text` with every trigger said in it replaced by its snippet. A
    /// trigger matches its words in a row, ignoring case and punctuation, so
    /// "My e-mail." matches "my email"; the longest trigger wins where two
    /// start at the same word. A take that is only a trigger is typed as the
    /// snippet alone, without the full stop the model put after it. Pure.
    static func expand(_ text: String, with snippets: [Snippet]) -> String {
        var table: [String: String] = [:]
        var longest = 0
        for snippet in snippets where !snippet.text.isEmpty {
            let words = words(in: snippet.trigger).map { normalize($0.text) }.filter { !$0.isEmpty }
            guard !words.isEmpty else { continue }
            table[words.joined()] = snippet.text
            longest = max(longest, words.count)
        }
        guard !table.isEmpty else { return text }

        let found = words(in: text)
        let norms = found.map { normalize($0.text) }
        // A word the model split ("e mail", "phone-number") still matches:
        // the words are compared joined, so a run may be a little longer.
        let reach = longest + 2
        var hits: [(start: Int, end: Int, text: String)] = []
        var i = 0
        while i < found.count {
            var matched = false
            for span in stride(from: min(reach, found.count - i), through: 1, by: -1) {
                if let snippet = table[norms[i..<(i + span)].joined()] {
                    hits.append((i, i + span - 1, snippet))
                    i += span
                    matched = true
                    break
                }
            }
            if !matched { i += 1 }
        }
        guard !hits.isEmpty else { return text }

        let ns = text as NSString
        if hits.count == 1, hits[0].start == 0, hits[0].end == found.count - 1 {
            let first = found[0].range.location
            let last = found[found.count - 1].range
            let before = ns.substring(to: first), after = ns.substring(from: last.location + last.length)
            let filler = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
            if before.trimmingCharacters(in: filler).isEmpty, after.trimmingCharacters(in: filler).isEmpty {
                return hits[0].text
            }
        }
        var out = ns
        for hit in hits.reversed() {
            let start = found[hit.start].range.location
            let end = found[hit.end].range.location + found[hit.end].range.length
            out = out.replacingCharacters(in: NSRange(location: start, length: end - start), with: hit.text) as NSString
        }
        return out as String
    }

    private static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static let word = try? NSRegularExpression(pattern: #"[\p{L}\p{N}'’-]+"#)

    private static func words(in text: String) -> [(range: NSRange, text: String)] {
        guard let re = word else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ($0.range, ns.substring(with: $0.range)) }
    }
}

/// The snippets as of the next take: read again when the file's date
/// changes, one stat per take, as `VocabularyFile` is.
struct SnippetFile {
    private var modified: Date?
    private(set) var snippets: [Snippet] = []

    /// True when the snippets in play changed.
    @discardableResult
    mutating func refresh(url: URL = Snippets.defaultURL) -> Bool {
        let now = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard now != modified else { return false }
        modified = now
        snippets = now == nil ? [] : Snippets.read(url)
        return true
    }
}
