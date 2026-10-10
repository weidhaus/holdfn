import Foundation

/// Meetfacts' `SummaryPrompt` (`Summary/SummaryPrompt.swift`), copied: the
/// prompt and the reply's parsing, apart from any engine, so the parsing can
/// be tested without a model. iPhone changes: a recording rather than a
/// meeting (no speakers, no calendar), and the language pinned (§8.2).
enum SummaryPrompt {
    /// The session's instructions: the output language is the recording's,
    /// whatever language the model would otherwise drift into.
    static func instructions(_ language: Language) -> String {
        """
        You summarise transcripts recorded on an iPhone: spoken notes and conversations. \
        Write every value in \(language == .german ? "German" : "English"), the language of the transcript.
        """
    }

    static func build(transcript: String) -> String {
        """
        Summarise this transcript of a recording: a spoken note or a conversation.

        Transcript:
        \"\"\"
        \(transcript)
        \"\"\"

        Reply with JSON only, in exactly this shape:
        {
          "title": "a short name for this recording, three to six words, no date",
          "overview": "two or three sentences on what it was about and what came of it",
          "keyPoints": ["the points worth remembering"],
          "decisions": ["decisions actually made, not topics discussed"],
          "actionItems": [{"task": "what someone committed to do", "owner": "who, or null"}]
        }

        Rules:
        - Use only what the transcript says. Invent nothing.
        - A decision is something settled, not merely raised.
        - An action item is a commitment someone made, not a suggestion.
        - Attribute an owner only when the transcript makes it clear; otherwise null.
        - Any list may be empty. An empty list is a better answer than a guess.
        - The title names the subject, the way a person would label the recording
          afterwards. Not a sentence, no trailing full stop.
        """
    }

    /// First pass for a transcript too long for one request.
    static func condense(chunk: String) -> String {
        """
        Condense this section of a transcript into terse notes. Keep every \
        decision, commitment, name and number. Drop small talk and repetition. \
        Write notes, not prose, and invent nothing.

        \"\"\"
        \(chunk)
        \"\"\"
        """
    }

    /// Models wrap JSON in prose or code fences however firmly they are asked
    /// not to, so the object is extracted rather than assumed.
    static func parse(_ reply: String) throws -> MeetingSummary {
        guard let data = jsonObject(in: reply) else {
            throw SummaryError.unreadable("no JSON object in the reply")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SummaryError.unreadable("the JSON did not parse")
        }

        let overview = (object["overview"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let items = (object["actionItems"] as? [[String: Any]] ?? []).compactMap { item -> MeetingSummary.ActionItem? in
            guard let task = (item["task"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty
            else { return nil }
            let owner = (item["owner"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return MeetingSummary.ActionItem(task: task, owner: (owner?.isEmpty ?? true) ? nil : owner)
        }

        var summary = MeetingSummary(overview: overview)
        summary.title = title(object["title"])
        summary.keyPoints = strings(object["keyPoints"])
        summary.decisions = strings(object["decisions"])
        summary.actionItems = items
        guard !summary.isEmpty else {
            throw SummaryError.unreadable("the reply contained no summary content")
        }
        return summary
    }

    /// A model's suggested name, cleaned up enough to use as one, or nil when
    /// what came back is a paragraph.
    static func title(_ value: Any?) -> String? {
        guard var text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        for prefix in ["recording:", "meeting:", "meeting about", "title:", "subject:"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”„.·-–— "))
        guard !text.isEmpty, text.count <= 60, !text.contains("\n") else { return nil }
        return text
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap {
            ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    /// The outermost JSON object, ignoring fences and commentary.
    static func jsonObject(in reply: String) -> Data? {
        guard let start = reply.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < reply.endIndex {
            let character = reply[index]
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                inString.toggle()
            } else if !inString {
                if character == "{" { depth += 1 }
                if character == "}" {
                    depth -= 1
                    if depth == 0 { return String(reply[start ... index]).data(using: .utf8) }
                }
            }
            index = reply.index(after: index)
        }
        return nil
    }
}
