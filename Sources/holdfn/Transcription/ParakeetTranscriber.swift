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

    /// Weights already on disk load with FluidAudio offline: online, any
    /// failed load — memory pressure, a busy Neural Engine — deletes the
    /// 460 MB cache and downloads it again. They are fetched again only when
    /// they are verifiably corrupt: CoreML cannot open them even on the CPU.
    /// Any other failure fails this load and leaves them for the next retry.
    private func load() async throws {
        FileHandle.standardError.write(Data("loading \(model.id)...\n".utf8))
        let version = self.version
        let id = model.id
        let folder = AsrModels.defaultCacheDirectory(for: version)
        let onDisk = AsrModels.modelsExist(at: folder, version: version)
        // Not on disk yet: the download is HoldFn's, and once it is whole,
        // Uninstall's to remove — whether or not it then loads.
        defer { if !onDisk, AsrModels.modelsExist(at: folder, version: version) { DownloadedModels.add(id) } }
        let loaded = try await Self.oneAtATime {
            do {
                return try await Self.fetch(version, offline: onDisk)
            } catch where onDisk && !(error is CancellationError) {
                guard try await !AsrModels.isModelValid(version: version) else { throw error }
                logStamped("\(id): the weights on disk do not open — downloading them again")
                return try await Self.fetch(version, offline: false)
            }
        }
        let asrManager = AsrManager(config: .default)
        try await asrManager.loadModels(loaded)
        models = loaded
        manager = asrManager
        ready.store(true, ordering: .releasing)
        FileHandle.standardError.write(Data("✓ \(model.id) ready\n".utf8))
    }

    private static func fetch(_ version: AsrModelVersion, offline: Bool) async throws -> AsrModels {
        ModelHub.offlineMode = offline
        defer { ModelHub.offlineMode = false }
        return try await AsrModels.downloadAndLoad(version: version)
    }

    /// FluidAudio's offline switch is process-wide, so Parakeet loads take
    /// turns: a model being downloaded never runs with another's switch on.
    private static let loads = Mutex<Task<Void, Never>?>(nil)

    private static func oneAtATime<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        let turn = loads.withLock { tail -> Task<T, Error> in
            let earlier = tail
            let turn = Task { await earlier?.value; return try await body() }
            tail = Task { _ = try? await turn.value }
            return turn
        }
        return try await turn.value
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