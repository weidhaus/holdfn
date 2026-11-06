import Foundation

/// Built-in transcription model registry.
///
/// The model list lives directly in source rather than as a JSON resource so
/// the binary stays self-contained — no `Bundle.module` lookup, no per-target
/// resource bundle to ship alongside the executable.
enum ModelRegistry {
    static let shared: [TranscriptionModel] = [
        TranscriptionModel(
            id: "whisper-base.en",
            displayName: "Whisper Base (English)",
            engine: .whisperKit,
            whisperKitID: "openai_whisper-base.en",
            sizeMB: 145,
            languages: ["en"],
            recommended: false
        ),
        TranscriptionModel(
            id: "whisper-large-v3-turbo",
            displayName: "Whisper Large v3 Turbo",
            engine: .whisperKit,
            whisperKitID: "openai_whisper-large-v3-v20240930_turbo",
            sizeMB: 1620,
            languages: ["multi"],
            recommended: false
        ),
        TranscriptionModel(
            id: "whisper-small.en",
            displayName: "Whisper Small (English)",
            engine: .whisperKit,
            whisperKitID: "openai_whisper-small.en",
            sizeMB: 488,
            languages: ["en"],
            recommended: false
        ),
        TranscriptionModel(
            id: "parakeet-tdt-0.6b",
            displayName: "Parakeet Multilingual",
            engine: .parakeet,
            whisperKitID: nil,
            sizeMB: 483,
            languages: ["multi"],
            recommended: true,
            technicalName: "Parakeet TDT 0.6B v3 · 25 European languages"
        ),
        TranscriptionModel(
            id: "parakeet-tdt-0.6b-v2",
            displayName: "Parakeet English",
            engine: .parakeet,
            whisperKitID: nil,
            sizeMB: 464,
            languages: ["en"],
            recommended: false,
            technicalName: "Parakeet TDT 0.6B v2"
        ),
    ]

    static func find(_ id: String) -> TranscriptionModel? {
        // Resolved from the id alone, without asking the server. Startup
        // reads the stored model before anything is known to be reachable,
        // and a nil here means "unknown model" and exits.
        if let name = OMLX.name(in: id) {
            return TranscriptionModel(
                id: id, displayName: name, engine: .omlx, whisperKitID: nil, sizeMB: 0,
                languages: ["multi"], recommended: false)
        }
        return shared.first { $0.id == id }
    }

    static func recommended() -> TranscriptionModel? {
        shared.first { $0.recommended } ?? shared.first
    }
}
