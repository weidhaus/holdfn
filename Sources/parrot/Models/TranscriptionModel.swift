import Foundation

enum Engine: String {
    case whisperKit
    case parakeet
}

struct TranscriptionModel {
    let id: String
    let displayName: String
    let engine: Engine
    /// Engine-specific identifier (e.g. "openai_whisper-base.en" for WhisperKit).
    let whisperKitID: String?
    let sizeMB: Int
    let languages: [String]
    let recommended: Bool
}
