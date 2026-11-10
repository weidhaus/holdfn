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
    private var version: AsrModelVersion { Self.version(of: model) }

    static func version(of model: TranscriptionModel) -> AsrModelVersion {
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
        if !present { try ModelSpace.checkRoom(for: model) }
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
    /// extra space. Only a copy Meetfacts imported at the revision HoldFn was
    /// tested with (`testedRevision`, named in its receipt beside it) and
    /// that has every file FluidAudio loads is taken, and it is moved in
    /// whole, so a copy that stops halfway leaves nothing behind. Any other
    /// is left, and the model downloads as it would without Meetfacts.
    ///
    /// Under Meetfacts' store lock, shared: its imports and removals hold
    /// the store folder itself, exclusively (`HeldFolder.lock` in its
    /// LocalModels.swift), so the copy never lands in the middle of a swap.
    /// A lock not given within `wait` seconds is a copy not taken.
    ///
    /// Not a folder or receipt that is a symbolic link: the folder copied as
    /// a link, and taking the receipt out of the copy deleted Meetfacts' own.
    ///
    /// First, the copies cut short beside `folder` go (`sweepCopies`). In
    /// this process one copy at a time, so none sweeps away another under way.
    static func copyFromMeetfacts(
        _ version: AsrModelVersion, into folder: URL, from models: URL = meetfactsModels, waitingAtMost wait: TimeInterval = 30
    ) -> Bool {
        copying.withLock { _ in
            sweepCopies(beside: folder)
            return copy(version, into: folder, from: models, waitingAtMost: wait)
        }
    }

    private static let copying = Mutex(())

    /// What a copy killed part way left — its `defer` never ran — beside
    /// `folder`: each `.holdfn-copy-*` that is a folder itself. Never a link,
    /// nor what one points to.
    private static func sweepCopies(beside folder: URL) {
        let fm = FileManager.default
        let parent = folder.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix(stagingPrefix) {
            let dead = parent.appendingPathComponent(name)
            // lstat: a link is a link here, whatever it points to.
            guard (try? fm.attributesOfItem(atPath: dead.path)[.type] as? FileAttributeType) == .typeDirectory else { continue }
            try? fm.removeItem(at: dead)
        }
    }

    private static let stagingPrefix = ".holdfn-copy-"

    private static func copy(
        _ version: AsrModelVersion, into folder: URL, from models: URL, waitingAtMost wait: TimeInterval
    ) -> Bool {
        let fm = FileManager.default
        // Opened as Meetfacts opens it, never through a link; closing it lets go of the lock.
        let store = open(models.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard store >= 0 else { return false }
        defer { close(store) }
        let until = Date() + wait
        while flock(store, LOCK_SH | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date() < until else { return false }
            usleep(100_000)
        }
        let source = models.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        guard takes(version, from: source) else { return false }
        let staging = folder.deletingLastPathComponent()
            .appendingPathComponent("\(stagingPrefix)\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: staging)
            try fm.removeItem(at: staging.appendingPathComponent(meetfactsReceipt))
            try fm.moveItem(at: staging, to: folder)
        } catch {
            return false
        }
        return AsrModels.modelsExist(at: folder, version: version)
    }

    static let meetfactsReceipt = "meetfacts-import.json"

    /// The revision of FluidInference's repository HoldFn was tested with,
    /// as Meetfacts pins it (its LocalModelPins.swift). A copy of another,
    /// or of none (`meetfacts models import --allow-unpinned`), may not run
    /// on this FluidAudio, and HoldFn would have no way back from it.
    static func testedRevision(_ version: AsrModelVersion) -> String? {
        switch version {
        case .v3: return "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"
        case .v2: return "ee09c569f73759e6d44c9bd16766f477b2b36d39"
        default: return nil
        }
    }

    /// Meetfacts has a copy of `model` that `copyFromMeetfacts` takes: a
    /// clone, which needs no room for a download (`ModelSpace.shortfall`).
    static func meetfactsHas(_ model: TranscriptionModel, in models: URL = meetfactsModels) -> Bool {
        guard model.engine == .parakeet, let folder = model.weightsURL?.lastPathComponent else { return false }
        return takes(version(of: model), from: models.appendingPathComponent(folder, isDirectory: true))
    }

    /// Meetfacts' copy at `source` is one `copyFromMeetfacts` takes:
    /// neither it nor its receipt a link, the receipt naming the tested
    /// revision, and every file FluidAudio loads there.
    static func takes(_ version: AsrModelVersion, from source: URL) -> Bool {
        struct Receipt: Decodable { let revision: String? }
        let fm = FileManager.default
        let receipt = source.appendingPathComponent(meetfactsReceipt)
        func isLink(_ url: URL) -> Bool {
            // lstat: the item itself, not what it points to.
            (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
        }
        guard !isLink(source), !isLink(receipt), let tested = testedRevision(version),
            let data = try? Data(contentsOf: receipt),
            (try? JSONDecoder().decode(Receipt.self, from: data))?.revision == tested
        else { return false }
        return AsrModels.modelsExist(at: source, version: version)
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