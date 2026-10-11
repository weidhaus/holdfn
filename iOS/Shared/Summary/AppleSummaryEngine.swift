import Foundation
import FoundationModels

/// Apple's on-device model (Meetfacts' `AppleSummaryEngine`, copied): no
/// download, no network. `String` output with the permissive guardrails for
/// transforming text (§8.2), parsed by `SummaryPrompt.parse`; a fresh session
/// per request, measured against the context size (TN3193).
struct AppleSummaryEngine: SummaryEngine {
    var name: String { "Apple Intelligence on this iPhone" }

    /// Room kept for the reply: a summary's JSON, or a part's notes.
    static let replyTokens = 1_000

    private var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

    /// At every refresh: what iOS reports, as it reports it (D16).
    static func logAvailability() {
        summaryLog.notice("availability: \(String(describing: SystemLanguageModel.default.availability), privacy: .public)")
    }

    /// Why it can't summarise in `language`, in §5.7's words; nil when it can.
    static func unavailableReason(for language: Language) -> String? {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale(language.locale) ? nil : SummaryError.language.errorDescription
        case .unavailable(.appleIntelligenceNotEnabled):
            // Not only the switch (D16): iOS also says this when Siri is off or
            // speaks another language than the iPhone.
            return notEnabled
        case .unavailable(.deviceNotEligible):
            return "This iPhone can't run Apple Intelligence."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading its model. HoldFn summarises when it's ready."
        case .unavailable:
            return "Apple Intelligence isn't available right now."
        }
    }

    static let notEnabled = "iOS reports Apple Intelligence as unavailable to apps. Check that Apple Intelligence is on, that Siri (or Press Side Button for Siri) is on, and that Siri's language is the same as the iPhone's."

    func budget(_ language: Language) async -> Int {
        let fixed = await tokens(SummaryPrompt.instructions(language) + SummaryPrompt.build(transcript: ""))
        return max(500, model.contextSize - fixed - Self.replyTokens)
    }

    /// The model's own count from iOS 26.4; before, two characters a token: on the safe side for German.
    func tokens(_ text: String) async -> Int {
        if #available(iOS 26.4, *), let count = try? await model.tokenCount(for: text) {
            return count
        }
        return text.count / 2 + 1
    }

    func respond(_ prompt: String, language: Language) async throws -> String {
        let session = LanguageModelSession(model: model, instructions: SummaryPrompt.instructions(language))
        do {
            return try await session.respond(to: prompt).content
        } catch {
            throw Self.explain(error)
        }
    }

    /// The errors the Recording screen words (§5.7); others as they are.
    static func explain(_ error: Error) -> Error {
        if #available(iOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation, .refusal: return SummaryError.declined("Apple Intelligence")
            case .unsupportedLanguageOrLocale: return SummaryError.language
            case .rateLimited: return SummaryError.rateLimited
            default: return error
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: return SummaryError.declined("Apple Intelligence")
            case .unsupportedLanguageOrLocale: return SummaryError.language
            case .rateLimited: return SummaryError.rateLimited
            default: return error
            }
        }
        return error
    }
}
