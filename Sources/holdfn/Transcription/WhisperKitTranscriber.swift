import Foundation
import Synchronization
import WhisperKit

actor WhisperKitTranscriber: Transcriber {
    let modelID: String
    private let model: TranscriptionModel
    private var pipeline: WhisperKit?
    private let ready = Atomic<Bool>(false)
    /// The load in progress, shared by startup and a take that arrives
    /// meanwhile (see ParakeetTranscriber).
    private var loading: Task<Void, Error>?

    nonisolated var isReady: Bool { ready.load(ordering: .acquiring) }

    init(model: TranscriptionModel) {
        self.modelID = model.id
        self.model = model
    }

    /// Loads the model into memory; downloads first if not already on disk.
    /// Call once at startup so the first hotkey press isn't blocked on model
    /// download/load.
    func warmUp() async throws {
        if pipeline != nil { return }
        if let loading { return try await loading.value }
        let load = Task { try await self.load() }
        loading = load
        defer { loading = nil }
        try await load.value
    }

    private func load() async throws {
        guard let whisperKitID = model.whisperKitID else {
            throw TranscriberError.missingEngineID
        }
        // Still on its way out of ~/Documents: loaded once it has arrived,
        // or downloaded again if it could not move.
        await ModelMove.atLaunch.value
        FileHandle.standardError.write(Data("loading \(model.id)...\n".utf8))
        // Not whole on disk yet: the download is HoldFn's, and once it is
        // whole, Uninstall's to remove — whether or not it then loads.
        let fetches = !model.isWhole
        if fetches { try ModelSpace.checkRoom(for: model) }
        defer { if fetches, model.isWhole { DownloadedModels.add(model.id) } }
        // HoldFn's own folder, not the Hub's ~/Documents (`ModelStore`). The
        // tokenizer goes there too: WhisperKit's default for it is this.
        let config = WhisperKitConfig(
            model: whisperKitID, downloadBase: try ModelStore.prepare(), verbose: false, prewarm: true, load: true)
        pipeline = try await WhisperKit(config)
        ready.store(true, ordering: .releasing)
        FileHandle.standardError.write(Data("✓ \(model.id) ready\n".utf8))
    }

    func transcribe(_ audio: [Float]) async throws -> String {
        if pipeline == nil { try await warmUp() }
        // Only this actor ever reads or writes `pipeline`, so handing it to
        // its own async method cannot race — WhisperKit is simply not Sendable.
        guard let loaded = pipeline else { throw TranscriberError.notLoaded }
        nonisolated(unsafe) let engine = loaded

        let results = try await engine.transcribe(audioArray: audio)
        let raw = results.map(\.text).joined(separator: " ")
        return Self.sanitize(raw)
    }

    /// Strip Whisper's non-speech bracket tokens ([BLANK_AUDIO], [MUSIC],
    /// (silence), <|nospeech|>, etc.) and collapse whitespace. When the model
    /// hears silence it emits these literally; we don't want to paste them.
    static func sanitize(_ text: String) -> String {
        let patterns = [
            #"\[[^\]]*\]"#,        // [BLANK_AUDIO], [MUSIC], [Applause]
            #"\([^)]*\)"#,          // (silence), (music playing)
            #"<\|[^|]*\|>"#,        // <|nospeech|>, <|endoftext|>
            #"\*[^*]*\*"#,          // *background noise*
        ]
        var out = text
        for p in patterns {
            out = out.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        out = out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum TranscriberError: Error {
    case missingEngineID
    case notLoaded
}
