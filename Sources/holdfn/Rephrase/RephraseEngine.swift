import Foundation
import Synchronization

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Why a take was typed as spoken instead of rewritten. Every one of them
/// types the original: the words are never lost to a model that could not
/// help.
enum RephraseFallback: Error, Equatable, Sendable {
    case timedOut
    /// Why the model cannot run at all, in a few plain words.
    case unavailable(String)
    /// The model's guardrails, or the model itself, declined.
    case refused
    /// It answered with nothing to type.
    case empty
    /// It ran out of room before it finished (`finish_reason` "length").
    case truncated
    /// Esc, while it worked, or the take interrupted.
    case cancelled
    case failed(String)
    /// The rewrite dropped or made up a fact (`RephraseGuard`): its note.
    case kept(String)

    /// The pill's note, once the take as spoken has landed — typed, or
    /// `copied` when it could not be — then why. The outcome first: the
    /// pill holds two lines, and a long server message used to push it off
    /// the end.
    func line(copied: Bool = false) -> String {
        (copied ? "Copied as spoken · " : "Typed as spoken · ") + reason
    }

    /// Why, in a few words.
    var reason: String {
        switch self {
        case .timedOut: return "rephrasing took too long"
        case .unavailable(let why): return why
        case .refused: return "the model declined to rewrite it"
        case .empty: return "the model sent nothing back"
        case .truncated: return "the rewrite was cut short"
        case .cancelled: return "Rephrase cancelled"
        case .failed(let why): return "couldn’t rephrase: " + Self.clipped(why)
        case .kept(let note): return note
        }
    }

    /// A server's own words, cut to what fits beside the outcome.
    nonisolated static func clipped(_ text: String, to limit: Int = 60) -> String {
        guard text.count > limit else { return text }
        return text.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// One rewrite, raced against its timeout and Esc: whichever ends first
/// decides, and what the others say after is ignored. The model is never
/// waited for once the race is over — a session that ignores cancellation
/// cannot hold the take back.
final class RephraseRace: Sendable {
    typealias Outcome = Result<String, RephraseFallback>
    private let state = Mutex<(waiting: CheckedContinuation<Outcome, Never>?, over: Outcome?)>((nil, nil))

    /// End the race, unless it is already over.
    func finish(_ outcome: Outcome) {
        let waiting = state.withLock { state -> CheckedContinuation<Outcome, Never>? in
            guard state.over == nil else { return nil }
            state.over = outcome
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(returning: outcome)
    }

    func run(timeout: Double, _ attempt: @escaping @Sendable () async -> Outcome) async -> Outcome {
        let work = Task { finish(await attempt()) }
        let clock = Task {
            guard (try? await Task.sleep(for: .seconds(timeout))) != nil else { return }
            finish(.failure(.timedOut))
        }
        defer {
            work.cancel()
            clock.cancel()
        }
        return await withCheckedContinuation { continuation in
            let over = state.withLock { state -> Outcome? in
                if state.over == nil { state.waiting = continuation }
                return state.over
            }
            if let over { continuation.resume(returning: over) }
        }
    }
}

enum Rephrase {
    /// What to type: the rewrite, cleaned (`clean`) — or the take as spoken,
    /// and why, when the model fails, declines, answers nothing, times out
    /// or is cancelled through `race`.
    static func outcome(
        of text: String, timeout: Double, race: RephraseRace = RephraseRace(),
        clean: @escaping @Sendable (String) -> String = { clean($0) },
        _ attempt: @escaping @Sendable () async throws -> String
    ) async -> (text: String, fallback: RephraseFallback?) {
        let result = await race.run(timeout: timeout) {
            do {
                let reply = clean(try await attempt())
                if reply.isEmpty { return .failure(.empty) }
                return declines(reply, original: text) ? .failure(.refused) : .success(reply)
            } catch let fallback as RephraseFallback {
                return .failure(fallback)
            } catch {
                return .failure(.failed(error.localizedDescription))
            }
        }
        switch result {
        case .success(let rewritten): return (rewritten, nil)
        case .failure(let fallback): return (text, fallback)
        }
    }

    /// The model's reply as plain text to type: no reasoning block, no code
    /// fence, no "Here is…:" line or "Rewrite:" label, no quotes around the
    /// whole of it, no markdown emphasis or headings. A small model does all
    /// of these now and then, whatever the prompt says. `markup`: a command
    /// asked for a format (`CommandPrompt.wantsMarkup`), so emphasis, code
    /// and headings stay. Pure.
    static func clean(_ reply: String, markup: Bool = false) -> String {
        var text = reply.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^```[\w-]*[ \t]*\n?"#, with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The prompt's examples echoed back, "Transcript: …" and all: the
        // answer is what follows the last "Rewrite:" line, which the label
        // below then takes off.
        let lines = text.components(separatedBy: "\n")
        if let last = lines.lastIndex(where: { $0.range(of: #"(?i)^\s*rewrite\s*:"#, options: .regularExpression) != nil }) {
            text = lines[last...].joined(separator: "\n").trimmingCharacters(in: .whitespaces)
        }
        // "Here is the rewritten text:", "Sure! Here's a shorter version:".
        // Only a line about the rewrite itself: "Here are the three points:"
        // is the speaker's own.
        let preamble = #"(?i)^(?:here|sure|certainly|of course|okay|ok|gerne|klar|hier|natürlich)\b[^\n]*(?:rewrit|rephras|revis|version|e-?mail|text|shorter|condens|überarbeit|umformul|kürzer|fassung)[^\n]*:[ \t]*\n+"#
        text = text.replacingOccurrences(of: preamble, with: "", options: .regularExpression)
        // The labels the prompt's own examples use, and a subject line.
        let label = #"(?i)^(?:rewrite|rewritten(?: text)?|revised(?: text)?|rephrased(?: text)?|transcript|email|e-mail|shorter|text|subject|betreff|umformuliert|überarbeitet|kürzer)[ \t]*:[ \t]*"#
        if let line = text.range(of: label, options: .regularExpression) {
            let subject = text[line].lowercased().hasPrefix("subject") || text[line].lowercased().hasPrefix("betreff")
            text = subject ? String(text[(text[line.upperBound...].firstIndex(of: "\n") ?? text.endIndex)...]) : String(text[line.upperBound...])
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("„", "“"), ("«", "»"), ("'", "'"), ("‘", "’"), ("‚", "‘")]
        if text.count > 1, let first = text.first, let last = text.last,
            pairs.contains(where: { $0 == (first, last) }),
            !text.dropFirst().dropLast().contains(first), !text.dropFirst().dropLast().contains(last)
        {
            text = String(text.dropFirst().dropLast())
        }
        if markup { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        text = text.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<![\w_])__(.+?)__(?![\w_])"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^#{1,6}[ \t]+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "`", with: "")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A reply that is the model declining in prose — "I'm sorry, but I
    /// can't help with that" — rather than with an error: typed, it would
    /// land in the email. Not when the speaker said those words themselves.
    /// "I can't" and "Ich kann das nicht" only with a verb about the text
    /// after them: "Ich kann das leider nicht bis Freitag schaffen" is a
    /// sentence. ponytail: a list of openings, which is how a small model
    /// words every refusal; widen it if one gets through.
    static func declines(_ reply: String, original: String) -> Bool {
        let opening = #"(?i)^(?:i'm sorry|i am sorry|sorry, (?:but )?i\b|i apologi[sz]e|unfortunately, i\b|(?:i can't|i cannot|i'm (?:not able|unable) to|i am (?:not able|unable) to) (?:help|assist|rewrite|rephrase|edit|revise|rework|comply|fulfil)|as an? (?:ai|language model)\b|es tut mir leid|leider kann ich|ich kann (?:dir|ihnen) (?:dabei |hier )?nicht|ich kann (?:das|dies|diesen text) (?:leider )?nicht (?:für (?:dich|sie) )?(?:umformulieren|bearbeiten|umschreiben|überarbeiten|helfen)\b)"#
        func folded(_ text: String) -> String { text.replacingOccurrences(of: "’", with: "'").lowercased() }
        // Compared without commas: Parakeet's "sorry I missed" is the
        // speaker's own "Sorry, I missed" once tidied.
        func bare(_ text: some StringProtocol) -> String { String(text.filter { $0 != "," }) }
        let reply = folded(reply)
        guard let found = reply.range(of: opening, options: .regularExpression) else { return false }
        return !bare(folded(original)).contains(bare(reply[found]))
    }

    /// One attempt with the chosen model, given as long as the settings'
    /// timeout gives the whole rewrite.
    static func attempt(
        _ task: RewriteTask, model: RephraseModel, warm: AppleRephrase.Warm?, timeout: Double
    ) async throws -> String {
        switch model {
        case .apple: return try await AppleRephrase.rewrite(task, warm: warm)
        case .omlx(let name): return try await OMLX.rephrase(task, model: name, timeout: timeout)
        case .local(let server, let name): return try await server.rephrase(task, model: name, timeout: timeout)
        }
    }
}

/// One job for the model: what it is told, and the message it works on. A
/// take to rephrase, in a style and an app's tone, or a command.
struct RewriteTask: Equatable, Sendable {
    let instructions: String
    let message: String
    /// What oMLX may write back: a command on a long selection needs more
    /// room than a take.
    var tokens = OMLX.rephraseTokens

    static func rephrase(_ text: String, style: RephraseStyle, tone: Tone? = nil) -> RewriteTask {
        RewriteTask(instructions: RephrasePrompt.instructions(style, tone: tone), message: RephrasePrompt.message(text))
    }

    static func command(_ instruction: String, selection: String?) -> RewriteTask {
        RewriteTask(
            instructions: CommandPrompt.instructions(editing: selection != nil),
            message: CommandPrompt.message(instruction: instruction, selection: selection),
            tokens: OMLX.commandTokens)
    }
}

// MARK: - Apple's on-device model

/// Apple Intelligence's on-device model, as Meetfacts uses it for
/// summaries: nothing leaves the Mac, nothing to install — and nothing at all
/// unless Apple Intelligence is on, so it says exactly why when it cannot run.
enum AppleRephrase {
    /// Why it cannot run.
    enum Problem: Equatable, Sendable {
        case off, unsupported, downloading, other(String)

        /// For the pill: a few words.
        var short: String {
            switch self {
            case .off: return "Apple Intelligence is off"
            case .unsupported: return "this Mac can’t run Apple’s model"
            case .downloading: return "Apple’s model is still downloading"
            case .other: return "Apple’s model isn’t available"
            }
        }

        /// For Settings: what to do about it.
        var detail: String {
            switch self {
            case .off: return "Apple Intelligence is off. Turn it on in System Settings › Apple Intelligence & Siri, or choose another model."
            case .unsupported: return "This Mac doesn’t support Apple Intelligence. Choose another model instead."
            case .downloading: return "Apple’s model is still downloading. Rephrase works once it has arrived."
            case .other(let why): return "Apple’s model isn’t available right now (\(why))."
            }
        }
    }

    /// A session started — and its model loaded — before the take's text is
    /// known, for the instructions it is likely to need.
    struct Warm: Sendable {
        let instructions: String
        #if canImport(FoundationModels)
            let session: LanguageModelSession
        #endif
    }

    /// nil when it can run.
    static var problem: Problem? {
        #if canImport(FoundationModels)
            switch model.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return .off
            case .unavailable(.deviceNotEligible): return .unsupported
            case .unavailable(.modelNotReady): return .downloading
            case .unavailable(let other): return .other("\(other)")
            @unknown default: return .other("unknown")
            }
        #else
            return .other("this copy of HoldFn was built without it")
        #endif
    }

    #if canImport(FoundationModels)
        /// Guardrails meant for rewriting text the user wrote rather than
        /// generating new text: dictation is the user's own words, and a
        /// default guardrail refused them often enough to matter.
        static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

        static func session(_ instructions: String) -> LanguageModelSession {
            LanguageModelSession(model: model, instructions: instructions)
        }
    #endif

    /// Start the model loading for `style`, now, so the rewrite does not wait
    /// for it; nil when it cannot run. Kept only by the take it was warmed
    /// for, and dropped with it.
    static func prewarm(_ style: RephraseStyle) -> Warm? {
        prewarm(instructions: RephrasePrompt.instructions(style))
    }

    static func prewarm(instructions: String) -> Warm? {
        #if canImport(FoundationModels)
            guard problem == nil else { return nil }
            let session = session(instructions)
            session.prewarm()
            return Warm(instructions: instructions, session: session)
        #else
            return nil
        #endif
    }

    static func rewrite(_ text: String, style: RephraseStyle, warm: Warm?) async throws -> String {
        try await rewrite(.rephrase(text, style: style), warm: warm)
    }

    static func rewrite(_ task: RewriteTask, warm: Warm?) async throws -> String {
        #if canImport(FoundationModels)
            if let problem { throw RephraseFallback.unavailable(problem.short) }
            let session = warm.flatMap { $0.instructions == task.instructions ? $0.session : nil } ?? session(task.instructions)
            do {
                return try await session.respond(
                    to: task.message, options: GenerationOptions(temperature: 0.2)
                ).content
            } catch let error as LanguageModelSession.GenerationError {
                throw fallback(for: error)
            } catch {
                if #available(macOS 27, *), let error = error as? LanguageModelError {
                    switch error {
                    case .guardrailViolation, .refusal: throw RephraseFallback.refused
                    case .contextSizeExceeded: throw RephraseFallback.failed("too long for Apple’s model")
                    default: break
                    }
                }
                throw error
            }
        #else
            throw RephraseFallback.unavailable(Problem.other("").short)
        #endif
    }

    #if canImport(FoundationModels)
        static func fallback(for error: LanguageModelSession.GenerationError) -> RephraseFallback {
            switch error {
            case .guardrailViolation, .refusal: return .refused
            case .assetsUnavailable: return .unavailable(Problem.downloading.short)
            case .exceededContextWindowSize: return .failed("too long for Apple’s model")
            case .unsupportedLanguageOrLocale: return .failed("Apple’s model doesn’t support this language")
            case .rateLimited, .concurrentRequests: return .failed("Apple’s model is busy")
            default: return .failed(error.localizedDescription)
            }
        }
    #endif
}

// MARK: - oMLX

extension OMLX {
    /// What oMLX may write in a reply: room for a long take as an email,
    /// and a ceiling on a model that will not stop.
    static let rephraseTokens = 2_048
    /// A command may rewrite a long selection whole.
    static let commandTokens = 8_192

    /// The text models oMLX is serving — the pattern `speechModels` uses for
    /// speech, by the type `/v1/models/status` reports.
    static func languageModels() async throws -> [String] {
        guard let status = try await get("/v1/models/status"),
            let models = status["models"] as? [[String: Any]]
        else { throw Trouble.noStatus }
        return chatModels(models)
    }

    /// The ones that answer a chat: text models ("llm"), and vision-language
    /// models ("vlm"), which chat as well — a Mac whose oMLX serves only a
    /// Qwen VL offered nothing to Rephrase or Translate. Not an OCR model,
    /// which only reads text off images. Pure.
    static func chatModels(_ models: [[String: Any]]) -> [String] {
        models.compactMap {
            guard ["llm", "vlm"].contains($0["model_type"] as? String ?? ""), let id = $0["id"] as? String,
                !id.lowercased().contains("ocr")
            else { return nil }
            return id
        }
    }

    /// The chat request for one take. The key is handed in, never looked
    /// up here, so `selftest` can build one without the keychain. Pure.
    static func rephraseRequest(
        _ text: String, style: RephraseStyle, model: String, host: URL, key: String?, timeout: Double = 60
    ) throws -> URLRequest {
        try rephraseRequest(.rephrase(text, style: style), model: model, host: host, key: key, timeout: timeout)
    }

    static func rephraseRequest(
        _ task: RewriteTask, model: String, host: URL, key: String?, timeout: Double = 60
    ) throws -> URLRequest {
        var request = URLRequest(url: host.appending(path: "/v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "messages": [
                ["role": "system", "content": task.instructions],
                ["role": "user", "content": task.message],
            ],
            "max_tokens": task.tokens,
            "temperature": 0.2,
            "stream": false,
            // A thinking model would spend the timeout reasoning about a
            // paragraph that needs none.
            "chat_template_kwargs": ["enable_thinking": false],
        ] as [String: Any])
        return request
    }

    /// Send one take's text and get the rewrite back. A reply that stopped
    /// at `max_tokens` is a failure, never a result: half an email typed as
    /// if it were the whole of it would be worse than the take as spoken.
    /// `timeout` is the settings' (3 to 120 s); the request waits 5 s
    /// longer, so the race in `Rephrase.outcome` ends it, not URLSession's
    /// 60 s default.
    static func rephrase(
        _ text: String, style: RephraseStyle, model: String, timeout: Double, session: URLSession = .noRedirects,
        key: String? = OMLXKey.current
    ) async throws -> String {
        try await rephrase(.rephrase(text, style: style), model: model, timeout: timeout, session: session, key: key)
    }

    static func rephrase(
        _ task: RewriteTask, model: String, timeout: Double, session: URLSession = .noRedirects,
        key: String? = OMLXKey.current
    ) async throws -> String {
        try await chat(task, model: model, host: host, key: key, server: "oMLX", timeout: timeout, session: session)
    }

    /// One rewrite from an OpenAI-style server: oMLX's, or Ollama or LM
    /// Studio on this Mac (`LocalModelServer`). `server` is its name for
    /// the pill.
    static func chat(
        _ task: RewriteTask, model: String, host: URL, key: String?, server: String, timeout: Double,
        session: URLSession = .noRedirects
    ) async throws -> String {
        let request = try rephraseRequest(task, model: model, host: host, key: key, timeout: timeout + 5)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send(request, session: session)
        } catch let trouble as Trouble {
            // `send` throws only these, and the pill gets a few words:
            // `.untrusted`'s own description is a paragraph.
            switch trouble {
            case .timedOut: throw RephraseFallback.timedOut
            case .untrusted: throw RephraseFallback.unavailable("\(server)’s HTTPS couldn’t be verified")
            default: throw RephraseFallback.unavailable("\(server) isn’t answering")
            }
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        switch code {
        case 200: break
        case 401, 403: throw RephraseFallback.unavailable("\(server) wants an API key")
        case 300...399: throw RephraseFallback.failed("\(server) answered with a redirect, which HoldFn doesn’t follow")
        default:
            let detail = (object?["error"] as? [String: Any])?["message"] as? String
            throw RephraseFallback.failed(detail ?? "\(server) returned \(code)")
        }
        guard let choice = (object?["choices"] as? [[String: Any]])?.first else { throw RephraseFallback.empty }
        if choice["finish_reason"] as? String == "length" { throw RephraseFallback.truncated }
        return (choice["message"] as? [String: Any])?["content"] as? String ?? ""
    }
}
