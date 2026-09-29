import Foundation

protocol Transcriber: Sendable {
    var modelID: String { get }
    /// Loads the model into memory; downloads first if not already on disk.
    /// Call once at startup so the first hotkey press isn't blocked on model
    /// download/load.
    func warmUp() async throws
    func transcribe(_ audio: [Float]) async throws -> String
}

enum TranscriberFactory {
    static func make(for model: TranscriptionModel) -> any Transcriber {
        switch model.engine {
        case .whisperKit:
            return WhisperKitTranscriber(model: model)
        case .parakeet:
            return ParakeetTranscriber(model: model)
        case .omlx:
            return OMLXTranscriber(model: model)
        }
    }
}
