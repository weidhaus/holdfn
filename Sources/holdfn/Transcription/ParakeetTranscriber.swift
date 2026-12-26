import ArgumentParser
import FluidAudio
import Foundation
import Synchronization

actor ParakeetTranscriber: Transcriber {
    let modelID: String
    private let model: TranscriptionModel
    /// False for oMLX's fallback: a take must not wait for a download.
    private let mayDownload: Bool
    private var manager: AsrManager?
    private var models: AsrModels?
    private let ready = Atomic<Bool>(false)
    /// The load in progress. Startup warms the model while a take that
    /// arrives meanwhile asks for it too; both wait on this one, rather than
    /// the take starting a second download of the same weights.
    private var loading: Task<Void, Error>?

    nonisolated var isReady: Bool { ready.load(ordering: .acquiring) }

    init(model: TranscriptionModel, mayDownload: Bool = true) {
        self.modelID = model.id
        self.model = model
        self.mayDownload = mayDownload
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
        guard onDisk || mayDownload else { throw TranscriberError.notLoaded }
        // Not on disk yet: the download is HoldFn's, and once it is whole,
        // Uninstall's to remove — whether or not it then loads.
        defer { if !onDisk, AsrModels.modelsExist(at: folder, version: version) { DownloadedModels.add(id) } }
        let present = onDisk || Self.copyFromMeetfacts(version, into: folder)
        if present, !onDisk { logStamped("\(id): copied from Meetfacts' models instead of downloading") }
        if !present { try ModelSpace.checkRoom(for: model) }
        let mayDownload = self.mayDownload
        // nil: the weights on disk do not open.
        var opened = try await Self.oneAtATime(downloads: !present, waitsForDownloads: mayDownload) { () -> AsrModels? in
            do {
                return try await Self.fetch(version, offline: present)
            } catch where present && mayDownload && !(error is CancellationError) {
                guard try await !AsrModels.isModelValid(version: version) else { throw error }
                return nil
            }
        }
        if opened == nil {
            logStamped("\(id): the weights on disk do not open — downloading them again")
            // A turn of its own, behind any load that came meanwhile: one
            // that must not wait for a download is never caught by this one.
            opened = try await Self.oneAtATime(downloads: true) { try await Self.fetch(version, offline: false) }
        }
        guard let loaded = opened else { throw TranscriberError.notLoaded }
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
    /// tested with (`testedRevision`, named in its receipt beside it), whose
    /// files still have the sizes it recorded, and that has every file
    /// FluidAudio loads is taken (`refusal`), and it is moved in
    /// whole, so a copy that stops halfway leaves nothing behind. Any other
    /// is left, the reason logged, and the model downloads as it would
    /// without Meetfacts.
    ///
    /// Under Meetfacts' store lock, shared: its imports and removals hold
    /// the store folder itself, exclusively (`HeldFolder.lock` in its
    /// LocalModels.swift), so the copy never lands in the middle of a swap.
    /// A lock not given within `wait` seconds is a copy not taken.
    ///
    /// Not a folder or receipt that is a symbolic link: the folder copied as
    /// a link, and taking the receipt out of the copy deleted Meetfacts' own.
    ///
    /// First, the copies cut short beside `folder` go (`sweepCopies`).
    static func copyFromMeetfacts(
        _ version: AsrModelVersion, into folder: URL, from models: URL = meetfactsModels, waitingAtMost wait: TimeInterval = 30
    ) -> Bool {
        sweepCopies(beside: folder)
        return copy(version, into: folder, from: models, waitingAtMost: wait)
    }

    /// What a copy killed part way left — its `defer` never ran — beside
    /// `folder`: each `.holdfn-copy-<pid>-<uuid>` whose process is gone, and
    /// each named as 1.2.22 to 1.2.24 name it, `.holdfn-copy-<uuid>`, ten minutes old.
    /// One another HoldFn is still making (`holdfn models download` while
    /// the app loads) stays. A folder itself, never a link nor what one
    /// points to.
    private static func sweepCopies(beside folder: URL) {
        let fm = FileManager.default
        let parent = folder.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix(stagingPrefix) {
            let dead = parent.appendingPathComponent(name)
            // lstat: a link is a link here, whatever it points to.
            guard let info = try? fm.attributesOfItem(atPath: dead.path),
                info[.type] as? FileAttributeType == .typeDirectory,
                abandoned(String(name.dropFirst(stagingPrefix.count)), modified: info[.modificationDate] as? Date)
            else { continue }
            try? fm.removeItem(at: dead)
        }
    }

    /// A staging name's `<pid>-<uuid>` whose process has gone, or a bare
    /// `<uuid>` last changed ten minutes ago.
    private static func abandoned(_ tag: String, modified: Date?) -> Bool {
        if UUID(uuidString: tag) != nil { return modified.map { Date().timeIntervalSince($0) > 600 } ?? false }
        let parts = tag.split(separator: "-", maxSplits: 1)
        guard parts.count == 2, let pid = Int32(parts[0]), pid > 0, UUID(uuidString: String(parts[1])) != nil else { return false }
        return kill(pid, 0) == -1 && errno == ESRCH
    }

    private static let stagingPrefix = ".holdfn-copy-"

    private static func copy(
        _ version: AsrModelVersion, into folder: URL, from models: URL, waitingAtMost wait: TimeInterval
    ) -> Bool {
        let fm = FileManager.default
        // Why not, said once in the log, by name only: no path but HoldFn's.
        func refused(_ why: String) -> Bool {
            logStamped("\(folder.lastPathComponent): not copied from Meetfacts' models (\(why)), downloading instead")
            return false
        }
        // Opened as Meetfacts opens it, never through a link; closing it lets go of the lock.
        let store = open(models.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard store >= 0 else {
            return refused(errno == ENOENT ? "Meetfacts has none" : "its models folder: \(String(cString: strerror(errno)))")
        }
        defer { close(store) }
        let until = Date() + wait
        while flock(store, LOCK_SH | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date() < until else {
                return refused("Meetfacts kept its models locked for \(Int(wait)) s")
            }
            usleep(100_000)
        }
        let source = models.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        if let why = refusal(version, from: source) { return refused(why) }
        let staging = folder.deletingLastPathComponent()
            .appendingPathComponent("\(stagingPrefix)\(getpid())-\(UUID().uuidString)", isDirectory: true)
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
        return refusal(version(of: model), from: models.appendingPathComponent(folder, isDirectory: true)) == nil
    }

    /// Why Meetfacts' copy at `source` is not one `copyFromMeetfacts`
    /// takes, or nil when it is: neither it nor its receipt a link, the
    /// receipt naming the tested revision, every file it lists still a
    /// file of the size it records, and every file FluidAudio loads there.
    static func refusal(_ version: AsrModelVersion, from source: URL) -> String? {
        struct Receipt: Decodable {
            struct File: Decodable {
                let path: String
                let size: Int64
            }
            let revision: String?
            let files: [File]
        }
        let fm = FileManager.default
        let receipt = source.appendingPathComponent(meetfactsReceipt)
        // lstat: the item itself, not what it points to.
        func info(_ url: URL) -> [FileAttributeKey: Any]? { try? fm.attributesOfItem(atPath: url.path) }
        func isLink(_ url: URL) -> Bool { info(url)?[.type] as? FileAttributeType == .typeSymbolicLink }
        guard !isLink(source), !isLink(receipt) else { return "its folder or import record is a link" }
        guard let data = try? Data(contentsOf: receipt) else { return "Meetfacts has none it imported" }
        guard let read = try? JSONDecoder().decode(Receipt.self, from: data), !read.files.isEmpty else {
            return "its import record does not read"
        }
        guard let tested = testedRevision(version), let revision = read.revision else { return "it was imported unpinned" }
        guard revision == tested else { return "revision \(revision.prefix(12)), not \(tested.prefix(12)) as tested" }
        for file in read.files {
            let names = file.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !names.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
                return "its import record names a file outside it"
            }
            let found = info(source.appendingPathComponent(file.path))
            guard found?[.type] as? FileAttributeType == .typeRegular, (found?[.size] as? NSNumber)?.int64Value == file.size else {
                return "\(file.path) is not the size Meetfacts recorded"
            }
        }
        return AsrModels.modelsExist(at: source, version: version) ? nil : "files FluidAudio loads are missing"
    }

    private static func fetch(_ version: AsrModelVersion, offline: Bool) async throws -> AsrModels {
        ModelHub.offlineMode = offline
        defer { ModelHub.offlineMode = false }
        return try await AsrModels.downloadAndLoad(version: version)
    }

    /// FluidAudio's offline switch is process-wide, so Parakeet loads take
    /// turns: a model being downloaded never runs with another's switch on.
    private static let loads = Mutex(Loads())

    private struct Loads {
        var last: Task<Void, Never>?
        /// Turns that download, running or waiting.
        var downloads = 0
    }

    /// `waitsForDownloads` false: throws at once with a download ahead,
    /// which can take minutes. A load from disk takes seconds, and is
    /// waited for all the same.
    static func oneAtATime<T: Sendable>(
        downloads: Bool, waitsForDownloads: Bool = true, _ body: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let turn = try loads.withLock { queue -> Task<T, Error> in
            guard waitsForDownloads || queue.downloads == 0 else { throw TranscriberError.notLoaded }
            if downloads { queue.downloads += 1 }
            let earlier = queue.last
            let turn = Task<T, Error> {
                defer { if downloads { loads.withLock { $0.downloads -= 1 } } }
                await earlier?.value
                return try await body()
            }
            queue.last = Task { _ = try? await turn.value }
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

    /// A whole recording from an iPhone (HoldFn Link), in timed lines.
    /// FluidAudio reads a file over 30 s from disk in chunks and reports
    /// progress for ones over 15 s.
    func transcribeFile(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [MacLink.Transcript.Segment] {
        if manager == nil { try await warmUp() }
        guard let manager, let models else { throw TranscriberError.notLoaded }
        let stream = await manager.transcriptionProgressStream
        let watch = Task { for try await fraction in stream { progress(fraction) } }
        defer { watch.cancel() }
        var state = try TdtDecoderState(decoderLayers: models.version.decoderLayers)
        let result = try await manager.transcribe(url, decoderState: &state)
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            LinkLines.Word(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
        guard !words.isEmpty else {
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [.init(speaker: "", start_ms: 0, end_ms: Int(result.duration * 1000), text: text)]
        }
        return LinkLines.segments(from: words)
    }

    /// Lets the copy made for one phone job go.
    func release() async {
        await manager?.cleanup()
        manager = nil
        models = nil
        ready.store(false, ordering: .releasing)
    }
}