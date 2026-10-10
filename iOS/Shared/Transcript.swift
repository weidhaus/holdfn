import Foundation

/// Meetfacts' canonical transcript (`Transcription/Transcript.swift`), copied:
/// the property names are the JSON schema, so Meetfacts reads HoldFn's folders
/// as they are (§7). The speaker is "Speaker 1", "Speaker 2" in a conversation
/// Parakeet transcribed (D15), else empty.
struct Transcript: Codable, Sendable {
    struct Segment: Codable, Hashable, Sendable {
        var speaker: String
        let start_ms: Int
        let end_ms: Int
        let text: String
    }

    let engine: String
    let model: String
    let created_at: String
    var segments: [Segment]

    static func read(from dir: URL) throws -> Transcript {
        let data = try Data(contentsOf: dir.appendingPathComponent("transcript.json"))
        return try JSONDecoder().decode(Transcript.self, from: data)
    }

    /// transcript.md, then transcript.json: the JSON's presence means "done",
    /// so it is written last, and a crash between the two is retried.
    func write(to dir: URL, title: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let json = try encoder.encode(self)
        try Data(rendered(title: title).utf8)
            .write(to: dir.appendingPathComponent("transcript.md"), options: .atomic)
        try json.write(to: dir.appendingPathComponent("transcript.json"), options: .atomic)
    }

    /// Readable rendering. With no speaker, a line is its time and its words.
    func rendered(title: String) -> String {
        var lines = ["# \(title)", "", "engine: \(engine) (\(model))", ""]
        for seg in segments {
            let who = seg.speaker.isEmpty ? "" : " \(seg.speaker):"
            lines.append("**[\(Self.clock(seg.start_ms))]\(who)** \(seg.text)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// The text, for Copy, Share and the summary: a line per segment,
    /// "Speaker 1: " where the speaker changes (§5.4).
    var plainText: String {
        var lines: [String] = []
        var speaker = ""
        for segment in segments {
            lines.append(segment.speaker.isEmpty || segment.speaker == speaker ? segment.text : "\(segment.speaker): \(segment.text)")
            speaker = segment.speaker
        }
        return lines.joined(separator: "\n")
    }

    static func clock(_ ms: Int) -> String {
        let total = ms / 1000
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
