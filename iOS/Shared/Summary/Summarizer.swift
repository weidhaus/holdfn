import Foundation
import os

let summaryLog = Logger(subsystem: "com.holdfn.HoldFn", category: "summary")

/// What can turn a transcript into a summary. Meetfacts' `SummaryEngine`,
/// reshaped for token budgets (TN3193): Apple's on-device model, the
/// summary model (D18), Claude and ChatGPT (D19), the self-test's fake.
protocol SummaryEngine: Sendable {
    /// Recorded in the summary and named in its footer.
    var name: String { get }
    /// Tokens of transcript one request can hold, after the instructions, the
    /// prompt and room for the reply.
    func budget(_ language: Language) async -> Int
    func tokens(_ text: String) async -> Int
    /// One request in a fresh session: nothing earlier fills the window.
    func respond(_ prompt: String, language: Language) async throws -> String
}

/// Why a summary didn't come: the Recording screen's words (§5.7).
enum SummaryError: LocalizedError, Equatable {
    case unavailable(String)
    /// A guardrail or a refusal, by the engine named.
    case declined(String)
    case language
    case unreadable(String)
    /// Apple's, only in the background: try again in the foreground.
    case rateLimited
    /// The reply hit its token limit.
    case cutOff
    /// Too little free memory to load the summary model.
    case memory
    /// A launch found an on-device run unfinished (§8.2).
    case stopped
    /// Claude's or ChatGPT's answer, in §5.7's words.
    case provider(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let why), .provider(let why): why
        case .declined(let engine): "\(engine) declined to summarise this transcript."
        case .language: "Apple Intelligence can't summarise in this language."
        case .unreadable: "The reply couldn't be read as a summary."
        case .rateLimited: "Apple Intelligence is busy. HoldFn summarises when it's open."
        case .cutOff: "The summary was cut off."
        case .memory: "This iPhone doesn't have enough free memory for the summary model right now. Close other apps and try again."
        case .stopped: "HoldFn stopped while the summary model was running."
        }
    }
}

/// Settings › Summaries › Engine (§5.5, D18, D19).
enum SummaryChoice: String, CaseIterable, Identifiable, Sendable {
    case automatic, mac, onDevice, claude, chatGPT

    var id: String { rawValue }

    var name: String {
        switch self {
        case .automatic: "Automatic"
        case .mac: "Your Mac"
        case .onDevice: "On-device Model"
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        }
    }

    var provider: CloudProvider? {
        switch self {
        case .claude: .anthropic
        case .chatGPT: .openAI
        case .automatic, .mac, .onDevice: nil
        }
    }
}

/// The engine a summary job gets.
enum SummaryRoute: Equatable, Sendable {
    case apple, onDevice, cloud(CloudProvider)
    /// Meetfacts on the owner's Mac (`MacLinkStore`), before the others under Automatic.
    case mac
}

/// Meetfacts' `Summarizer` (`Summary/Summarizer.swift`), copied with the one
/// change §8.2 asks for: a transcript too long for one request is split by
/// the model's own token count against its context size, each part is
/// condensed, and the notes are summarised (TN3193), instead of the end being
/// cut off at 8,000 characters. Goes back to Meetfacts.
enum Summarizer {
    /// Recordings of 2 minutes or more are summarised automatically (§1).
    static let automaticFrom: TimeInterval = 120

    /// Which engine a job gets (§8.2), decided when it starts, or why there
    /// is none. Automatic is Apple Intelligence, else the summary model, never
    /// a cloud engine; a chosen engine never falls back to another.
    /// `model` is the summary model's state, `.unavailable` in a build without it.
    static func route(_ choice: SummaryChoice, appleReason: String?, model: SpeechModel.Status,
                      keys: Set<CloudProvider>) -> Result<SummaryRoute, SummaryError> {
        let download = "download the summary model in Settings › Summaries, about \(SummaryModel.size)."
        switch choice {
        case .automatic:
            guard let appleReason else { return .success(.apple) }
            if model == .downloaded { return .success(.onDevice) }
            return .failure(.unavailable(model == .unavailable ? appleReason : "\(appleReason) Or \(download)"))
        case .onDevice:
            if model == .downloaded { return .success(.onDevice) }
            return .failure(.unavailable(model == .unavailable ? "This build of HoldFn doesn't include the summary model."
                                                               : "D" + download.dropFirst()))
        case .mac:
            // The engine routes to the Mac before asking here; reaching this means there is none.
            return .failure(.unavailable("Pair Meetfacts on your Mac in Settings › Your Mac to summarise there."))
        case .claude, .chatGPT:
            let provider = choice.provider ?? .anthropic
            return keys.contains(provider) ? .success(.cloud(provider))
                : .failure(.unavailable("Add your \(provider.company) API key in Settings › Summaries."))
        }
    }

    /// Where a summary has got to: "Summarising — part 2 of 4" (§5.7). Only
    /// the condensing has a known length, because the parts are counted first.
    enum Stage: Equatable, Sendable {
        case starting
        case condensing(part: Int, of: Int)
        case writing
    }

    static func summarize(text: String, language: Language, engine: some SummaryEngine,
                          onProgress: @Sendable (Stage) -> Void = { _ in }) async throws -> MeetingSummary {
        onProgress(.starting)
        let budget = await engine.budget(language)
        var input = text
        var parts = 1
        // Condense until the notes fit: once for nearly everything; again for
        // a recording so long that its notes overflow too. Bounded, in case a
        // model answers at greater length than it was given.
        for round in 0 ..< 3 {
            guard await engine.tokens(input) > budget else { break }
            let pieces = await split(input, budget: budget, engine: engine)
            if round == 0 { parts = pieces.count }
            var notes: [String] = []
            for (index, piece) in pieces.enumerated() {
                if round == 0 { onProgress(.condensing(part: index + 1, of: pieces.count)) }
                notes.append(try await engine.respond(SummaryPrompt.condense(chunk: piece), language: language))
            }
            input = notes.joined(separator: "\n\n")
        }
        onProgress(.writing)
        var summary = try SummaryPrompt.parse(try await engine.respond(SummaryPrompt.build(transcript: input), language: language))
        summary.engine = engine.name
        summary.parts = parts
        summaryLog.info("summarised \(text.count) characters in \(parts) part(s)")
        return summary
    }

    /// Parts that each fit `budget`: sized from the text's characters per
    /// token, then checked with the model's count, smaller until they fit.
    static func split(_ text: String, budget: Int, engine: some SummaryEngine) async -> [String] {
        let total = max(1, await engine.tokens(text))
        var size = max(200, Int(Double(budget) * Double(text.count) / Double(total) * 0.9))
        var pieces = chunks(of: text, size: size)
        for _ in 0 ..< 4 {
            var fits = true
            for piece in pieces {
                if await engine.tokens(piece) > budget {
                    fits = false
                    break
                }
            }
            if fits { break }
            size = max(200, size * 4 / 5)
            pieces = chunks(of: text, size: size)
        }
        return pieces
    }

    /// Meetfacts' chunking: on line boundaries, so a sentence is never cut in
    /// half. A line longer than `size` is cut at a space.
    static func chunks(of text: String, size: Int) -> [String] {
        guard size > 0 else { return [text] }
        var chunks: [String] = []
        var current = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).flatMap({ wrap($0, size) }) {
            if current.count + line.count + 1 > size, !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            current += line + "\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    private static func wrap(_ line: Substring, _ size: Int) -> [String] {
        guard line.count > size else { return [String(line)] }
        var out: [String] = []
        var current = ""
        for word in line.split(separator: " ") {
            if current.count + word.count + 1 > size, !current.isEmpty {
                out.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : " ") + word
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
