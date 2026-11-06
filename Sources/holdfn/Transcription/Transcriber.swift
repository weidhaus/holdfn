import Foundation

protocol Transcriber: Sendable {
    var modelID: String { get }
    /// Loaded, so a take is transcribed now rather than after a download or
    /// load. Asked from the main actor at the end of a take, so it must not
    /// wait on the transcriber.
    var isReady: Bool { get }
    /// Loads the model into memory; downloads first if not already on disk.
    /// Call once at startup so the first hotkey press isn't blocked on model
    /// download/load.
    func warmUp() async throws
    func transcribe(_ audio: [Float]) async throws -> String
}

extension Transcriber {
    /// An engine with nothing to load here — oMLX's model lives on its server.
    var isReady: Bool { true }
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
