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
        let present = onDisk || Self.copyFromMeetfacts(version, into: folder)
        if present, !onDisk { logStamped("\(id): copied from Meetfacts' models instead of downloading") }
        let loaded = try await Self.oneAtATime {
            do {
                return try await Self.fetch(version, offline: present)
            } catch where present && !(error is CancellationError) {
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

    static let meetfactsModels = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Meetfacts/Models", isDirectory: true)

    /// Meetfacts keeps the same Parakeet files in a folder of its own, each
    /// checked against a pinned SHA-256 when it imported them and again on
    /// every load. With none here yet and a copy there, HoldFn copies that
    /// instead of downloading 480 MB; on APFS the copy is a clone and takes no
    /// extra space. Only a copy Meetfacts imported (its receipt is beside it)
    /// and that has every file FluidAudio loads is taken, and it is moved in
    /// whole, so a copy that stops halfway leaves nothing behind.
    ///
    /// Not a folder or receipt that is a symbolic link: the folder copied as
    /// a link, and taking the receipt out of the copy deleted Meetfacts' own.
    static func copyFromMeetfacts(_ version: AsrModelVersion, into folder: URL, from models: URL = meetfactsModels) -> Bool {
        let fm = FileManager.default
        let source = models.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        let receipt = "meetfacts-import.json"
        func isLink(_ url: URL) -> Bool {
            // lstat: the item itself, not what it points to.
            (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
        }
        guard !isLink(source), !isLink(source.appendingPathComponent(receipt)),
            fm.fileExists(atPath: source.appendingPathComponent(receipt).path),
            AsrModels.modelsExist(at: source, version: version)
        else { return false }
        let staging = folder.deletingLastPathComponent()
            .appendingPathComponent(".holdfn-copy-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: staging)
            try fm.removeItem(at: staging.appendingPathComponent(receipt))
            try fm.moveItem(at: staging, to: folder)
        } catch {
            return false
        }
        return AsrModels.modelsExist(at: folder, version: version)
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