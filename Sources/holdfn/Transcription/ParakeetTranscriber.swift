import ArgumentParser
import FluidAudio
import Foundation
import Synchronization

actor ParakeetTranscriber: Transcriber {
    let modelID: String
    private let model: TranscriptionModel
    private var manager: AsrManager?
    private var models: AsrModels?
    private let ready = Atomic<Bool>(false)
    /// The load in progress. Startup warms the model while a take that
    /// arrives meanwhile asks for it too; both wait on this one, rather than
    /// the take starting a second download of the same weights.
    private var loading: Task<Void, Error>?

    nonisolated var isReady: Bool { ready.load(ordering: .acquiring) }

    init(model: TranscriptionModel) {
        self.modelID = model.id
        self.model = model
    }

    /// v2 is the English-only release; every other registry id maps to the
    /// multilingual v3 weights, so new ids don't silently fall back to v2.
    private var version: AsrModelVersion {
        model.id.hasSuffix("-v2") ? .v2 : .v3
    }

    func warmUp() async throws {
        if manager != nil { return }
        if let loading { return try await loading.value }
        let load = Task { try await self.load() }
        loading = load
        defer { loading = nil }
        try await load.value
    }

    private func load() async throws {
        FileHandle.standardError.write(Data("loading \(model.id)...\n".utf8))
        let loaded = try await AsrModels.downloadAndLoad(version: version)
        let asrManager = AsrManager(config: .default)
        try await asrManager.loadModels(loaded)
        models = loaded
        manager = asrManager
        ready.store(true, ordering: .releasing)
        FileHandle.standardError.write(Data("✓ \(model.id) ready\n".utf8))
    }

    nonisolated static func validateSampleCount(_ count: Int) throws {
        guard count >= ASRConstants.minimumRequiredSamples(forSampleRate: ASRConstants.sampleRate) else {
            throw ValidationError("Recording too short: Parakeet needs at least \(ASRConstants.minimumAudioDurationSeconds)s of audio. Hold the key while you speak.")
        }
    }

    func transcribe(_ audio: [Float]) async throws -> String {
        try Self.validateSampleCount(audio.count)
        if manager == nil { try await warmUp() }
        guard let manager, let models else { throw TranscriberError.notLoaded }

        // Fresh decoder state per utterance: push-to-talk captures are
        // independent, so no context should leak between them.
        var state = try TdtDecoderState(decoderLayers: models.version.decoderLayers)
        let result = try await manager.transcribe(audio, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}