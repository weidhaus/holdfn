import Foundation

/// Meetfacts' `MeetingSummary` (`Summary/MeetingSummary.swift`), copied: the
/// structured read-out of a recording, `summary.json` beside the transcript.
/// iPhone changes: action items are prose, so no ticks or reminder links
/// (Meetfacts decodes those leniently); `parts` records how many parts the
/// transcript was summarised in, for the footer (§5.4).
struct MeetingSummary: Codable, Hashable, Sendable {
    struct ActionItem: Codable, Hashable, Sendable {
        let task: String
        /// The owner, when the transcript makes it clear.
        let owner: String?
    }

    /// A short name the model suggested. The Library's title when the user
    /// named nothing (§5.2); never written over a name.
    var title: String? = nil
    var overview: String
    var keyPoints: [String] = []
    var decisions: [String] = []
    var actionItems: [ActionItem] = []
    /// Which engine wrote it, for the footer: a summary is a guess, the transcript the record.
    var engine: String = ""
    var generatedAt: Date = Date()
    /// The transcript was condensed in this many parts first; nil or 1 when it fitted whole.
    var parts: Int? = nil

    /// A title alone is not a summary.
    var isEmpty: Bool {
        overview.isEmpty && keyPoints.isEmpty && decisions.isEmpty && actionItems.isEmpty
    }

    /// summary.md, in the Recording screen's order (§5.4).
    func rendered(title: String) -> String {
        var out = "# \(title)\n\n"
        if !overview.isEmpty { out += "\(overview)\n\n" }
        func section(_ heading: String, _ lines: [String]) {
            guard !lines.isEmpty else { return }
            out += "## \(heading)\n\n" + lines.map { "- \($0)\n" }.joined() + "\n"
        }
        section("Key points", keyPoints)
        section("Decisions", decisions)
        section("Action items", actionItems.map { item in
            item.owner.map { "\(item.task) — \($0)" } ?? item.task
        })
        out += "---\n\n*Written by \(engine). Summaries can be wrong; transcript.md is the record.*\n"
        return out
    }

    /// Markdown first, JSON second, as the transcript: a crash between the
    /// two never leaves the canonical file without its readable twin.
    func write(to dir: URL, title: String) throws {
        try Data(rendered(title: title).utf8)
            .write(to: dir.appendingPathComponent("summary.md"), options: .atomic)
        try Store.encoder.encode(self)
            .write(to: dir.appendingPathComponent("summary.json"), options: .atomic)
    }
}
