import Foundation

#if !WIDGET_EXTENSION
import AVFoundation
import CoreML
import FluidAudio

/// Parakeet TDT 0.6B v3 through FluidAudio (§8.2, D13): HoldFn's default
/// transcriber, any of its 25 languages, no language setting. HoldFn Mac's
/// `ParakeetTranscriber` calls; the speaker turns (D15) as Meetfacts'
/// `SpeakerDiarizer`. The only file that imports FluidAudio: the widget
/// extension compiles Shared/ but doesn't link it (the stub below).
///
/// Its models are downloaded once from Hugging Face by FluidAudio's own
/// downloader into `Library/Application Support/FluidAudio/Models/`, then it
/// makes no requests (D14, §7): FluidAudio is offline except inside `download`.
actor Parakeet {
    static let shared = Parakeet()

    /// Loaded, or loading: Stop finds it warm (acceptance 5).
    private var loading: Task<AsrManager, Error>?
    /// A transcription or a separation runs: nothing is released under it.
    private var busy = 0

    /// Every network path goes through this instance, so FluidAudio is
    /// offline before the first: a model that fails to load isn't deleted and
    /// downloaded again unseen (`loaded`).
    private init() { ModelHub.offlineMode = true }

    /// Parakeet on the iPhone, checked without a request. The speaker model
    /// is apart: without it a conversation has no speakers (D15).
    nonisolated static var isDownloaded: Bool { AsrModels.modelsExist(at: folder, version: .v3) }

    nonisolated static var hasSpeakerModel: Bool {
        let diarizer = models.appending(path: Repo.diarizer.folderName)
        return ModelNames.OfflineDiarizer.requiredModels.allSatisfy { FileManager.default.fileExists(atPath: diarizer.appending(path: $0).path) }
    }

    /// After a failed load, before Separate Speakers downloads it again.
    nonisolated static func deleteSpeakerModel() { try? FileManager.default.removeItem(at: models.appending(path: Repo.diarizer.folderName)) }

    /// Parakeet's own folder, for its size in Settings.
    nonisolated static var folder: URL { AsrModels.defaultCacheDirectory(for: .v3) }
    /// FluidAudio's `Models`, where both repos go.
    private nonisolated static var models: URL { MLModelConfigurationUtils.defaultModelsDirectory() }

    /// Onboarding's and Settings' Download, or after a Stop that found a model
    /// missing: whatever is missing of both models, then Parakeet's first load.
    func download(progress: @escaping @Sendable (SpeechModel.Status) -> Void) async throws {
        transcriberLog.info("speech model download started")
        // The files alone: a failed download keeps its partial files to
        // resume, where `downloadAndLoad` would delete the whole repo.
        if !Self.isDownloaded {
            try await online {
                try await ModelHub.download(.parakeetV3, to: Self.models, variant: ParakeetEncoderPrecision.int8.rawValue,
                                            progressHandler: { progress(Self.status($0)) })
            }
        }
        // The speaker model's 21 MB reports no progress: it comes under "Preparing…".
        progress(.preparing)
        if !Self.hasSpeakerModel {
            // Best effort: Parakeet works without it (D15); Settings' speaker
            // model row and the conversation say it's missing.
            do {
                try await downloadSpeakers()
            } catch {
                transcriberLog.error("speaker model download: \(error.localizedDescription, privacy: .public)")
            }
        }
        _ = try await loaded()
        transcriberLog.info("speech model downloaded")
    }

    /// The speaker model alone: Separate Speakers and its Settings row.
    func downloadSpeakers() async throws {
        try await online { try await ModelHub.download(.diarizer, to: Self.models, variant: "offline") }
    }

    /// The only place FluidAudio may reach Hugging Face. It can be downloaded
    /// again: not in iCloud Backup (§7), from the first partial file on. Not
    /// Caches, which the system may empty, costing another 500 MB.
    private func online(_ body: () async throws -> Void) async throws {
        var store = Self.models.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? store.setResourceValues(values)
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }
        try await body()
    }

    /// When a take starts in the foreground.
    func load() async throws { _ = try await loaded() }

    /// In the background with nothing left to do, and on a memory warning;
    /// never under a running job.
    func release() async {
        guard busy == 0, let loading else { return }
        self.loading = nil
        await (try? loading.value)?.cleanup()
        transcriberLog.info("parakeet released")
    }

    /// The whole file, batch (FluidAudio reads one over 30 s from disk in
    /// chunks); progress for files over 15 s, the only ones FluidAudio reports.
    func transcribe(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Segment] {
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        // Too short for the model: No speech, not a failure.
        guard seconds >= ASRConstants.minimumAudioDurationSeconds else { return [] }
        busy += 1
        defer { busy -= 1 }
        let manager = try await loaded()
        // Taken before the call, so it is the session the call reports to; FluidAudio ends it.
        let stream = await manager.transcriptionProgressStream
        let watch = seconds > 15 ? Task { for try await fraction in stream { progress(fraction) } } : nil
        defer { watch?.cancel() }
        var state = try TdtDecoderState(decoderLayers: AsrModelVersion.v3.decoderLayers)
        let result = try await manager.transcribe(url, decoderState: &state)
        transcriberLog.info("parakeet: \(Int(seconds)) s in \(result.processingTime, format: .fixed(precision: 1)) s")
        let words = buildWordTimings(from: result.tokenTimings ?? []).map { Word(text: $0.word, start: $0.startTime, end: $0.endTime) }
        guard !words.isEmpty else {
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [.init(speaker: "", start_ms: 0, end_ms: Int(result.duration * 1000), text: text)]
        }
        return Self.segments(from: words)
    }

    /// Who spoke when (D15): FluidAudio's offline diarizer, Meetfacts' pipeline.
    func speakers(_ url: URL) async throws -> [Turn] {
        // Not on the iPhone, or still downloading (FluidAudio writes into the final folder, and
        // a failed load online would delete it and download again): `Speakers.missing`.
        guard Self.hasSpeakerModel, ModelHub.offlineMode else { throw Speakers.Missing() }
        busy += 1
        defer { busy -= 1 }
        let started = Date()
        let diarizer: OfflineDiarizerManager
        do {
            diarizer = try await Self.diarizer()
        } catch where !(error is CancellationError) {
            // Kept: in the background a load can fail for a while (the Neural Engine);
            // Separate Speakers downloads it again (`Engine.runSeparation`).
            transcriberLog.error("speaker model didn't load: \(error.localizedDescription, privacy: .public)")
            throw Speakers.Unloadable()
        }
        let segments = try await diarizer.process(url).segments
        transcriberLog.info("speakers: \(segments.count) turns in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
        return segments.map { Turn(speaker: $0.speakerId, start: TimeInterval($0.startTimeSeconds), end: TimeInterval($0.endTimeSeconds)) }
    }

    /// FluidAudio's defaults: the encoder on the Neural Engine, the
    /// preprocessor on the CPU; never the GPU, which the background, where
    /// the finishing task runs, doesn't allow. `melChunkContext` off: the
    /// default context makes v3 drift into English at chunk seams (issue #594).
    private func loaded(progress: ProgressHandler? = nil) async throws -> AsrManager {
        if let loading { return try await loading.value }
        let task = Task {
            let started = Date()
            let models = try await AsrModels.downloadAndLoad(version: .v3, progressHandler: progress)
            let manager = AsrManager(config: ASRConfig(melChunkContext: false))
            try await manager.loadModels(models)
            transcriberLog.info("parakeet loaded in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
            return manager
        }
        loading = task
        do {
            return try await task.value
        } catch {
            if loading == task { loading = nil }
            // Offline, FluidAudio doesn't delete and download it again: HoldFn
            // deletes it, Settings shows Not downloaded, and the download's rules
            // apply. Only a complete one: partial files stay to resume.
            if !(error is CancellationError), Self.isDownloaded {
                transcriberLog.error("parakeet didn't load, deleted: \(error.localizedDescription, privacy: .public)")
                try? FileManager.default.removeItem(at: Self.folder)
            }
            throw error
        }
    }

    /// Loaded per use: 21 MB, and not Sendable, so it stays in this
    /// nonisolated call. `.cpuAndNeuralEngine`: its default, `.all`, may pick
    /// the GPU. Loaded and handed over rather than `prepareModels`, which
    /// deletes the whole speaker model after any one failed load, even
    /// offline, and hides that failure behind "required models missing".
    private nonisolated static func diarizer() async throws -> sending OfflineDiarizerManager {
        let models = try await OfflineDiarizerModels.load(
            configuration: MLModelConfigurationUtils.defaultConfiguration(computeUnits: .cpuAndNeuralEngine))
        let manager = OfflineDiarizerManager()
        manager.initialize(models: models)
        return manager
    }

    /// FluidAudio's phases: listing and downloading are "Downloading… 40 %",
    /// compiling is "Preparing…". A repo's download is the first half of its
    /// fraction (FluidAudio's `downloadPhaseWeight`, 0.5); no files to fetch means
    /// it was there already.
    private nonisolated static func status(_ progress: DownloadProgress) -> SpeechModel.Status {
        switch progress.phase {
        case .listing: .downloading(0)
        case .downloading(_, let total) where total > 0: .downloading(min(1, progress.fractionCompleted * 2))
        default: .preparing
        }
    }
}
#else
/// The widget extension compiles Shared/ but never runs the engine, and must
/// not carry FluidAudio (§8.1).
actor Parakeet {
    static let shared = Parakeet()
    nonisolated static var isDownloaded: Bool { false }
    nonisolated static var hasSpeakerModel: Bool { false }
    nonisolated static var folder: URL { .applicationSupportDirectory }
    nonisolated static func deleteSpeakerModel() {}
    func download(progress: @escaping @Sendable (SpeechModel.Status) -> Void) async throws {}
    func downloadSpeakers() async throws {}
    func load() async throws {}
    func release() async {}
    func transcribe(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Segment] { [] }
    func speakers(_ url: URL) async throws -> [Turn] { [] }
}
#endif

/// The pure part, checked by the self-test: words into lines, lines and
/// speaker turns into "Speaker 1", "Speaker 2".
extension Parakeet {
    /// The `engine` and `model` of its transcripts: Meetfacts' strings (§7).
    static let engineName = "parakeet"
    static let modelName = "parakeet-tdt-0.6b-v3-coreml"

    struct Word: Sendable {
        let text: String
        let start: TimeInterval
        let end: TimeInterval
    }

    /// One speaker's stretch of the recording, as the diarizer returns it.
    struct Turn: Sendable {
        let speaker: String
        let start: TimeInterval
        let end: TimeInterval
    }

    static func transcript(_ segments: [Transcript.Segment]) -> Transcript {
        Transcript(engine: engineName, model: modelName, created_at: Date.now.formatted(.iso8601), segments: segments)
    }

    /// Meetfacts' `ParakeetEngine.segments`: a line ends at a sentence end,
    /// before a silence over a second, or at 60 words. A number's full stop
    /// is German's ordinal ("am 14. November"), not a sentence end.
    static func segments(from words: [Word]) -> [Transcript.Segment] {
        var out: [Transcript.Segment] = []
        var current: [Word] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            out.append(.init(speaker: "", start_ms: Int((first.start * 1000).rounded()), end_ms: Int((last.end * 1000).rounded()),
                             text: current.map(\.text).joined(separator: " ")))
            current = []
        }
        for word in words {
            if let last = current.last, word.start - last.end > 1 { flush() }
            current.append(word)
            let ordinal = word.text.count > 1 && word.text.hasSuffix(".") && word.text.dropLast().allSatisfy(\.isNumber)
            if !ordinal && [".", "?", "!"].contains(where: { word.text.hasSuffix($0) }) || current.count >= 60 { flush() }
        }
        flush()
        return out
    }

    /// Meetfacts' `SpeakerLabeler.label`, without the voice registry: each
    /// line takes the speaker overlapping it most, else the nearest turn
    /// within 2 s; "Speaker N" by first appearance. One speaker found: no labels.
    static func label(_ segments: [Transcript.Segment], turns: [Turn]) -> [Transcript.Segment] {
        let clusters = segments.map { segment -> String? in
            let start = TimeInterval(segment.start_ms) / 1000, end = TimeInterval(segment.end_ms) / 1000
            var overlap: [String: TimeInterval] = [:]
            for turn in turns where min(end, turn.end) > max(start, turn.start) {
                overlap[turn.speaker, default: 0] += min(end, turn.end) - max(start, turn.start)
            }
            if let most = overlap.max(by: { $0.value < $1.value }) { return most.key }
            let nearest = turns.map { turn in (turn.speaker, max(turn.start - end, start - turn.end, 0)) }.min { $0.1 < $1.1 }
            return nearest.flatMap { $0.1 <= 2 ? $0.0 : nil }
        }
        var order: [String] = []
        for case let cluster? in clusters where !order.contains(cluster) { order.append(cluster) }
        guard order.count > 1 else { return segments }
        return zip(segments, clusters).map { segment, cluster in
            var labelled = segment
            labelled.speaker = cluster.flatMap { order.firstIndex(of: $0) }.map { "Speaker \($0 + 1)" } ?? ""
            return labelled
        }
    }
}

/// Why a conversation has no speakers (D15), in the Recording screen's words:
/// `meta.json`'s `speakers_error`, or read from the transcript.
enum Speakers {
    static let missing = "The speaker model isn't on this iPhone."
    static let one = "HoldFn heard only one speaker."
    static let apple = "Apple's transcriber can't tell speakers apart."
    /// Parakeet's, from before HoldFn kept the reason.
    static let unknown = "HoldFn didn't separate the speakers in this conversation."
    static let unloadable = "The speaker model didn't load."

    /// The speaker model is on the iPhone but didn't load.
    struct Unloadable: LocalizedError {
        var errorDescription: String? { Speakers.unloadable }
    }

    /// The speaker model isn't on the iPhone, or is downloading.
    struct Missing: LocalizedError {
        var errorDescription: String? { Speakers.missing }
    }

    static func failed(_ error: Error) -> String { "Speaker separation failed: \(error.localizedDescription)" }

    /// After the diarizer: its labels, or the lines as they were, one speaker heard.
    static func outcome(_ segments: [Transcript.Segment], labelled: [Transcript.Segment]) -> ([Transcript.Segment], String?) {
        labelled.contains { !$0.speaker.isEmpty } ? (labelled, nil) : (segments, one)
    }

    /// The diarizer failed: its model missing, or its own error.
    static func reason(_ error: Error, modelPresent: Bool) -> String {
        error is Unloadable ? unloadable : error is Missing || !modelPresent ? missing : failed(error)
    }

    /// The line under a transcript, with Separate Speakers: nil for a note,
    /// or for a conversation with speakers or without words.
    static func note(kind: Meta.Kind, transcript: Transcript?, error: String?) -> String? {
        guard kind == .conversation, let transcript, !transcript.segments.isEmpty,
              transcript.segments.allSatisfy({ $0.speaker.isEmpty }) else { return nil }
        return error ?? (transcript.engine == Parakeet.engineName ? unknown : apple)
    }
}
