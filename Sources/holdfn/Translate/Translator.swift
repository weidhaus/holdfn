import CoreGraphics
import Foundation

/// What one take asks of Translate, fixed as its key goes down.
struct TranslateRequest: Sendable, Equatable {
    let target: TranslateLanguage
    let settings: TranslateSettings
}

/// Translate's part of a take, held by `TakeSession`, as `Rephraser` is
/// Rephrase's: whether this take is translated, the model warmed for it,
/// and the translation itself, which Esc or the timeout ends.
@MainActor
final class Translator {
    private var request: TranslateRequest?
    /// What the Translate key, or its modifier, asks for (`ask`).
    private var asked: TranslateRequest?
    private var modifier: RephraseModifier?
    /// Whether the model may start loading as the take begins; not in `selftest`.
    private var warm = true
    private var running: (race: RephraseRace, text: String)?
    /// What does the translating. A stand-in in `selftest`.
    var engine: @Sendable (String, TranslateLanguage, TranslateLanguage, TranslateModel, Double) async throws -> String = Translation.attempt

    /// The key went down: whether this take is translated, from the page's
    /// settings and the app's tone. HoldFn's own model starts loading now.
    /// `hotkey`, `latch` and `taken` (Rephrase's and Command Mode's
    /// modifiers) decide which modifier asks for a translation.
    func begin(
        pro: Bool, tone: Tone?, settings: TranslateSettings = .fromFile(), warm: Bool = true,
        hotkey: Hotkey = .default, latch: LatchKey? = nil, taken: [RephraseModifier] = []
    ) {
        let target = TranslatePlan.target(pro: pro, settings: settings, tone: tone).flatMap(TranslateLanguage.find)
        request = target.map { TranslateRequest(target: $0, settings: settings) }
        asked = TranslatePlan.asked(pro: pro, settings: settings, tone: tone)
            .flatMap(TranslateLanguage.find).map { TranslateRequest(target: $0, settings: settings) }
        modifier = pro ? TranslateSettings.resolve(settings.modifier, hotkey: hotkey, latch: latch, taken: taken) : nil
        self.warm = warm
        if warm, request != nil { prewarm() }
    }

    /// A key of its own began this take (`HotkeyMonitor.Intent`): the
    /// Translate key's take is translated.
    func ask(_ intent: HotkeyMonitor.Intent) {
        if intent == .translate { use("translate key") }
    }

    /// A modifier event (`TakeSession.flagsChanged`): Translate's
    /// modifier, held once, translates the take.
    func flagsChanged(_ flags: CGEventFlags) {
        guard let modifier, flags.contains(modifier.flag) else { return }
        use("\(modifier.rawValue) held")
    }

    private func use(_ why: String) {
        guard let asked, request != asked else { return }
        request = asked
        logStamped("  \(why): this take will be translated to \(asked.target.name)")
        if warm { prewarm() }
    }

    private func prewarm() {
        guard let request, request.settings.model == .local, TranslateGemma.isDownloaded else { return }
        LocalTranslator.shared.prewarm()
    }

    /// This take's request, as its key comes up.
    func take() -> TranslateRequest? { request }

    /// The text to type, and why when it is the text as it was: translated
    /// and checked (`TranslateGuard`), or untouched when it already is in
    /// the target language. `cancel` makes it the text as it was at once.
    func translate(_ text: String, request: TranslateRequest, vocabulary: [String]) async -> (text: String, fallback: RephraseFallback?) {
        let race = RephraseRace()
        running = (race, text)
        defer { running = nil }
        return await Self.run(text, request: request, vocabulary: vocabulary, race: race, engine: engine)
    }

    /// `translate`, off the main actor: what the hidden `translate`
    /// command runs too.
    nonisolated static func run(
        _ text: String, request: TranslateRequest, vocabulary: [String], race: RephraseRace = RephraseRace(),
        engine: @escaping @Sendable (String, TranslateLanguage, TranslateLanguage, TranslateModel, Double) async throws -> String = Translation.attempt
    ) async -> (text: String, fallback: RephraseFallback?) {
        guard let source = TranslatePlan.source(of: text, target: request.target.code, fallback: TranslatePlan.macLanguage) else {
            logStamped("  translate: already \(request.target.name)")
            return (text, nil)
        }
        let started = Date()
        let (target, model, timeout) = (request.target, request.settings.model, request.settings.timeout)
        let result = await Translation.outcome(of: text, timeout: timeout, race: race) {
            try await engine(text, source, target, model, timeout)
        }
        let took = String(format: "%.2fs", Date().timeIntervalSince(started))
        if let fallback = result.fallback {
            logStamped("  translate \(source.code)→\(target.code) fell back after \(took): \(fallback)")
            return (text, fallback)
        }
        if let miss = TranslateGuard.verdict(
            source: text, translation: result.text, from: source.code, to: target.code, vocabulary: vocabulary)
        {
            logStamped("  translate \(source.code)→\(target.code) kept as spoken after \(took): guard")
            return (text, .kept(miss))
        }
        logStamped("  translated \(source.code)→\(target.code) in \(took) · \(text.count) → \(result.text.count) chars")
        return (result.text, nil)
    }

    func cancel() {
        running?.race.finish(.failure(.cancelled))
    }

    /// HoldFn is quitting mid-translation: the text goes on the clipboard.
    func quitting() {
        guard let text = running?.text else { return }
        let copied = TranscriptRecall.copy(text, recovery: true)
        logStamped("  quitting mid-translation — " + (copied ? "the take is on the clipboard" : "copying it failed"))
    }

    /// The pill while it works.
    nonisolated static func working(_ target: TranslateLanguage) -> String { "Translating to \(target.name)…" }
}

enum Translation {
    /// One attempt with the chosen model.
    static func attempt(
        _ text: String, from source: TranslateLanguage, to target: TranslateLanguage, model: TranslateModel, timeout: Double
    ) async throws -> String {
        switch model {
        case .local:
            let prompt = TranslatePrompt.gemma(text, from: source, to: target)
            do {
                return try await LocalTranslator.shared.complete(prompt, maxTokens: TranslatePrompt.maxTokens(input: text.utf8.count / 3 + 1))
            } catch let failure as LocalTranslator.Failure {
                switch failure {
                case .notDownloaded, .loadFailed: throw RephraseFallback.unavailable(failure.localizedDescription)
                case .tooLong, .failed: throw RephraseFallback.failed(failure.localizedDescription)
                }
            }
        case .omlx(let name):
            var task = TranslatePrompt.chat(text, from: source, to: target)
            task.tokens = OMLX.rephraseTokens
            return try await OMLX.chat(task, model: name, host: OMLX.host, key: OMLXKey.current, server: "oMLX", timeout: timeout)
        }
    }

    /// The translation, cleaned, or the text as it was and why. As
    /// `Rephrase.outcome`, but without its refusal check: a translated
    /// "I'm sorry" is the speaker's, not the model declining.
    static func outcome(
        of text: String, timeout: Double, race: RephraseRace = RephraseRace(),
        _ attempt: @escaping @Sendable () async throws -> String
    ) async -> (text: String, fallback: RephraseFallback?) {
        let result = await race.run(timeout: timeout) {
            do {
                let reply = Rephrase.clean(try await attempt())
                return reply.isEmpty ? .failure(.empty) : .success(reply)
            } catch let fallback as RephraseFallback {
                return .failure(fallback)
            } catch is CancellationError {
                return .failure(.cancelled)
            } catch {
                return .failure(.failed(error.localizedDescription))
            }
        }
        switch result {
        case .success(let translated): return (translated, nil)
        case .failure(let fallback): return (text, reworded(fallback))
        }
    }

    /// Rephrase's reasons, said of a translation. Pure.
    static func reworded(_ fallback: RephraseFallback) -> RephraseFallback {
        switch fallback {
        case .timedOut: return .kept("translating took too long")
        case .cancelled: return .kept("Translate cancelled")
        case .refused: return .kept("the model declined to translate it")
        case .truncated: return .kept("the translation was cut short")
        case .failed(let why): return .kept("couldn’t translate: " + RephraseFallback.clipped(why))
        case .empty, .unavailable, .kept: return fallback
        }
    }
}
