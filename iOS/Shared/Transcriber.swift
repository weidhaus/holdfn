import AVFoundation
import CoreMedia
import Speech
import os

let transcriberLog = Logger(subsystem: "com.holdfn.HoldFn", category: "transcriber")

/// Apple's speech to text on the iPhone (§8.2), the live preview and
/// Parakeet's fallback: `SpeechAnalyzer` with `SpeechTranscriber` for the
/// recording's locale, the model through `AssetInventory`. Not in the
/// Simulator (`isAvailable` is false there).
enum Transcriber {
    enum Failure: LocalizedError {
        case unavailable, unsupported(Language), modelMissing(Language)

        var errorDescription: String? {
            switch self {
            case .unavailable: "Speech recognition isn't available on this iPhone."
            case .unsupported(let language): "This iPhone can't transcribe \(language.name)."
            case .modelMissing(let language): "The \(language.name) speech model isn't downloaded."
            }
        }
    }

    static let engineName = "Apple SpeechTranscriber"

    /// Transcribes a whole file, reporting the share of the audio covered
    /// (§5.7: a percentage only where it is measured). One at a time: the
    /// engine's queue calls this for one recording after another.
    static func transcribe(_ url: URL, language: Language,
                           progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        let transcriber = try await module(for: language, preset: .transcription)
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw Failure.modelMissing(language)
        }
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let segments = collect(transcriber.results) { result in
            progress(seconds > 0 ? min(1, result.range.end.seconds / seconds) : 0)
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            _ = try? await segments
            throw error
        }
        return transcript(try await segments, language: language)
    }

    static func transcript(_ segments: [Transcript.Segment], language: Language) -> Transcript {
        Transcript(engine: engineName, model: language.rawValue,
                   created_at: Date.now.formatted(.iso8601), segments: segments)
    }

    /// A transcriber for `language`, or why there is none.
    static func module(for language: Language, preset: SpeechTranscriber.Preset) async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable else { throw Failure.unavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
            throw Failure.unsupported(language)
        }
        return SpeechTranscriber(locale: locale, preset: preset)
    }

    /// Finalised results as segments; `each` sees every result.
    static func collect<Results: AsyncSequence>(_ results: Results, each: (SpeechTranscriber.Result) -> Void)
        async throws -> [Transcript.Segment] where Results.Element == SpeechTranscriber.Result {
        var segments: [Transcript.Segment] = []
        for try await result in results {
            each(result)
            if result.isFinal, let segment = segment(result) { segments.append(segment) }
        }
        return segments
    }

    static func segment(_ result: SpeechTranscriber.Result) -> Transcript.Segment? {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return Transcript.Segment(speaker: "", start_ms: ms(result.range.start), end_ms: ms(result.range.end), text: text)
    }

    static func ms(_ time: CMTime) -> Int { time.isNumeric ? Int((time.seconds * 1000).rounded()) : 0 }
}

/// Apple's speech model per language (§5.5): kept in system storage,
/// downloaded once. Its statuses are Parakeet's too.
enum SpeechModel {
    enum Status: Equatable, Sendable {
        /// No SpeechTranscriber on this device (the Simulator), or not this language.
        case unavailable
        case notDownloaded
        case downloading(Double)
        /// Parakeet's first load after its download (§5.5).
        case preparing
        case downloaded
    }

    static func status(_ language: Language) async -> Status {
        guard let module = try? await Transcriber.module(for: language, preset: .transcription) else { return .unavailable }
        switch await AssetInventory.status(forModules: [module]) {
        case .installed: return .downloaded
        case .downloading: return .downloading(0)
        case .supported: return .notDownloaded
        default: return .unavailable
        }
    }

    /// Downloads and installs it, with the request's progress twice a second.
    static func download(_ language: Language, progress: @escaping @Sendable (Double) -> Void) async throws {
        let module = try await Transcriber.module(for: language, preset: .transcription)
        try await AssetInventory.reserve(locale: module.selectedLocales.first ?? language.locale)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
        let watch = Task {
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { watch.cancel() }
        try await request.downloadAndInstall()
        transcriberLog.info("speech model \(language.rawValue, privacy: .public) installed")
    }
}

/// The live preview while recording (§5.3) and, when it covered the whole
/// take, the transcript itself (§8.2's final rule). Fed from the audio thread
/// with the file's buffers; the analyzer catches up with whatever arrived
/// before it was ready, so nothing between touch-down and its start is lost.
final class LivePreview: Sendable {
    struct Text: Equatable, Sendable {
        /// Finalised: textPrimary.
        var finalized = ""
        /// The volatile tail: textSecondary.
        var volatile = ""
    }

    /// The most buffers waiting for the analyzer: 4096-frame taps, about a
    /// minute and a half, under 3 MB. An analyzer that far behind (locked,
    /// S-4's question) is stopped rather than left to grow memory by 115 MB an
    /// hour; the file is transcribed after Stop.
    static let backlog = 1_000

    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let work: Task<[Transcript.Segment]?, Never>
    private let onFailure: @Sendable () -> Void
    /// Cancelled, or fell behind: whatever it finalised doesn't cover the take.
    private let abandoned: OSAllocatedUnfairLock<Bool>

    /// `onText` sees every change; `onFailure` when the analyzer couldn't
    /// start, stopped (`insufficientResources`, no model) or fell behind: the
    /// recording carries on and the transcript is made from the file.
    init(language: Language, onText: @escaping @Sendable (Text) -> Void, onFailure: @escaping @Sendable () -> Void) {
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(Self.backlog))
        let abandoned = OSAllocatedUnfairLock(initialState: false)
        input = continuation
        self.onFailure = onFailure
        self.abandoned = abandoned
        work = Task {
            let segments = await Self.run(stream, language: language, abandoned: abandoned, onText: onText)
            if segments == nil || abandoned.withLock({ $0 }) {
                continuation.finish()
                onFailure()
            }
            return segments
        }
    }

    /// From the audio thread. After a failure the stream is finished and drops it.
    func feed(_ buffer: AVAudioPCMBuffer) {
        if case .dropped = input.yield(AnalyzerInput(buffer: buffer)) {
            cancel()
            onFailure()
        }
    }

    /// The finalised segments, if they cover everything fed; else nil.
    func finish() async -> [Transcript.Segment]? {
        input.finish()
        let segments = await work.value
        return abandoned.withLock { $0 } ? nil : segments
    }

    func cancel() {
        abandoned.withLock { $0 = true }
        input.finish()
        work.cancel()
    }

    private static func run(_ stream: AsyncStream<AnalyzerInput>, language: Language, abandoned: OSAllocatedUnfairLock<Bool>,
                            onText: @escaping @Sendable (Text) -> Void) async -> [Transcript.Segment]? {
        do {
            let transcriber = try await Transcriber.module(for: language, preset: SpeechTranscriber.Preset(
                transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: []))
            guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
                throw Transcriber.Failure.modelMissing(language)
            }
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber],
                                                                       considering: Recorder.fileFormat)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            try await analyzer.prepareToAnalyze(in: format)
            try await analyzer.start(inputSequence: converted(stream, to: format, abandoned: abandoned))
            // Ends the results once the input has ended (Stop) and is processed.
            let finishing = Task { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            var text = Text()
            let segments = try await Transcriber.collect(transcriber.results) { result in
                let string = spaced(String(result.text.characters), after: text.finalized)
                if result.isFinal {
                    text.finalized += string
                    text.volatile = ""
                } else {
                    text.volatile = string
                }
                onText(text)
            }
            try await finishing.value
            return segments
        } catch {
            transcriberLog.info("live preview stopped: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Results usually bring their own leading space; one that doesn't would run into the last word.
    static func spaced(_ string: String, after text: String) -> String {
        guard let last = text.last, let first = string.first, !last.isWhitespace, !first.isWhitespace else { return string }
        return " " + string
    }

    /// The file's buffers in the analyzer's format, when it wants another one.
    private static func converted(_ stream: AsyncStream<AnalyzerInput>, to format: AVAudioFormat?,
                                  abandoned: OSAllocatedUnfairLock<Bool>) -> AsyncStream<AnalyzerInput> {
        guard let format, format != Recorder.fileFormat, let resampler = Resampler(from: Recorder.fileFormat, to: format) else {
            return stream
        }
        // Bounded too: an analyzer that far behind abandons the preview here.
        let (out, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(backlog))
        let pump = Pump(resampler)
        Task {
            for await input in stream {
                guard let buffer = pump.convert(input) else { continue }
                if case .dropped = continuation.yield(AnalyzerInput(buffer: buffer)) {
                    abandoned.withLock { $0 = true }
                    break
                }
            }
            continuation.finish()
        }
        return out
    }

    /// Owned by the one task that converts.
    private final class Pump: @unchecked Sendable {
        let resampler: Resampler
        init(_ resampler: Resampler) { self.resampler = resampler }
        func convert(_ input: AnalyzerInput) -> AVAudioPCMBuffer? { resampler.convert(input.buffer) }
    }
}
