import CryptoKit
import Foundation
import Observation
import Synchronization
import llama

/// HoldFn's own translation model: TranslateGemma 4B, quantised to 4 bits,
/// downloaded from Hugging Face when Download is pressed and run on this
/// Mac with llama.cpp. Pinned to one revision, its size and hash checked.
enum TranslateGemma {
    static let id = "translategemma-4b-it"
    static let displayName = "TranslateGemma 4B"
    static let repo = "mradermacher/translategemma-4b-it-GGUF"
    static let revision = "d37868f759d2f817a43d28dd80cf9f982ffa62fd"
    static let file = "translategemma-4b-it.Q4_K_M.gguf"
    /// As Hugging Face's API gave it for `revision`.
    static let bytes: Int64 = 2_489_909_760
    static let sha256 = "81200d03e843d2ec1ece6eeafe7d13cb6e5211e1fcd336ade55790b683a08330"
    static let sizeLabel = "2.5 GB"

    static var url: URL {
        URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(file)")!
    }

    /// Beside the Whisper models, in the folder Uninstall removes whole.
    static func path(home: URL = ModelStore.home) -> URL {
        ModelStore.whisperBase(home: home).appendingPathComponent(file)
    }

    /// There, and all of it.
    static var isDownloaded: Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: path().path))?[.size] as? NSNumber
        return size?.int64Value == bytes
    }
}

/// The download, as the Translate page shows it. One for the app, so the
/// page can be closed and opened again mid-download.
@MainActor
@Observable
final class TranslateModelDownload: NSObject {
    static let shared = TranslateModelDownload()

    enum State: Equatable {
        case absent
        /// 0…1.
        case downloading(Double)
        case checking
        case ready
        case failed(String)
    }

    private(set) var state: State = TranslateGemma.isDownloaded ? .ready : .absent
    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var session: URLSession?

    /// For a snapshot: the state without a download behind it.
    func show(_ state: State) { self.state = state }

    func refresh() {
        guard task == nil, state != .checking else { return }
        state = TranslateGemma.isDownloaded ? .ready : .absent
    }

    func start() {
        guard task == nil else { return }
        state = .downloading(0)
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        let task = session.downloadTask(with: TranslateGemma.url)
        self.session = session
        self.task = task
        task.resume()
    }

    func cancel() {
        task?.cancel()
        finish(.absent)
    }

    func delete() {
        LocalTranslator.shared.unload()
        try? FileManager.default.removeItem(at: TranslateGemma.path())
        DownloadedModels.remove(TranslateGemma.id)
        state = .absent
    }

    private func finish(_ state: State) {
        task = nil
        session?.finishTasksAndInvalidate()
        session = nil
        self.state = state
    }

    /// The file arrived: checked off the main thread, then moved in place.
    private func arrived(at temporary: URL) {
        state = .checking
        Task.detached(priority: .utility) {
            let problem = Self.check(temporary)
            await MainActor.run {
                if let problem {
                    try? FileManager.default.removeItem(at: temporary)
                    self.finish(.failed(problem))
                    return
                }
                do {
                    try ModelStore.prepare()
                    let destination = TranslateGemma.path()
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.moveItem(at: temporary, to: destination)
                    DownloadedModels.add(TranslateGemma.id)
                    self.finish(.ready)
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    self.finish(.failed(ModelFailure.text(error)))
                }
            }
        }
    }

    /// Why the file is not the one pinned; nil when it is.
    nonisolated static func check(_ url: URL) -> String? {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        guard size?.int64Value == TranslateGemma.bytes else { return "the download was incomplete. Try again." }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "the download couldn't be read. Try again." }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 8 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        let hex = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return hex == TranslateGemma.sha256 ? nil : "the download didn't match the model it should be. Try again."
    }
}

extension TranslateModelDownload: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten written: Int64,
        totalBytesExpectedToWrite _: Int64
    ) {
        MainActor.assumeIsolated {
            guard downloadTask == task else { return }
            state = .downloading(min(Double(written) / Double(TranslateGemma.bytes), 1))
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file at `location` is gone once this returns: kept first.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-\(UUID().uuidString).gguf")
        let moved = (try? FileManager.default.moveItem(at: location, to: kept)) != nil
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        MainActor.assumeIsolated {
            guard downloadTask == task else { return }
            guard moved, code == 200 else {
                try? FileManager.default.removeItem(at: kept)
                finish(.failed(code == 200 ? "the download couldn't be saved. Try again." : "Hugging Face answered \(code). Try again later."))
                return
            }
            arrived(at: kept)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated {
            guard task == self.task else { return }
            if (error as? URLError)?.code == .cancelled { return }
            finish(.failed(ModelFailure.text(error)))
        }
    }
}

/// TranslateGemma, run with llama.cpp on one serial queue: loaded on first
/// use or as a take that will be translated begins, kept for ten minutes
/// after the last, then freed.
final class LocalTranslator: @unchecked Sendable {
    static let shared = LocalTranslator()

    /// How long the model stays loaded after its last use.
    static let keepLoaded: TimeInterval = 600
    /// The context: a long take and its translation.
    static let contextTokens: UInt32 = 4_096

    private let queue = DispatchQueue(label: "com.holdfn.translate", qos: .userInitiated)
    // Touched on `queue` only.
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var unloadWork: DispatchWorkItem?
    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    enum Failure: Error, LocalizedError {
        case notDownloaded, loadFailed, tooLong, failed

        var errorDescription: String? {
            switch self {
            case .notDownloaded: return "HoldFn’s translation model isn’t downloaded"
            case .loadFailed: return "the translation model couldn’t load"
            case .tooLong: return "too long for the translation model"
            case .failed: return "the translation model stopped"
            }
        }
    }

    /// Start loading now, so the take does not wait for it.
    func prewarm() {
        queue.async { [self] in
            try? loadIfNeeded()
            scheduleUnload()
        }
    }

    /// Free the model now, once a running translation is done: before its
    /// file is deleted, and before the process exits — ggml's Metal backend
    /// aborts in exit() with a model still loaded.
    func unload() {
        queue.sync { free() }
    }

    /// The model's continuation of `prompt`, greedy, until it ends its turn
    /// or writes `maxTokens`. Cancelling the task stops it at the next token.
    func complete(_ prompt: String, maxTokens: Int) async throws -> String {
        let stop = StopFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    defer { scheduleUnload() }
                    continuation.resume(with: Result { try generate(prompt, maxTokens: maxTokens, stop: stop) })
                }
            }
        } onCancel: {
            stop.value.store(true, ordering: .relaxed)
        }
    }

    /// Set when the take stops waiting: the loop ends at the next token.
    private final class StopFlag: Sendable {
        let value = Atomic<Bool>(false)
    }

    // MARK: - On the queue

    private func loadIfNeeded() throws {
        guard context == nil else { return }
        _ = Self.backend
        let path = TranslateGemma.path().path
        guard TranslateGemma.isDownloaded else { throw Failure.notDownloaded }
        var params = llama_model_default_params()
        params.n_gpu_layers = 999
        guard let loaded = llama_model_load_from_file(path, params) else { throw Failure.loadFailed }
        var settings = llama_context_default_params()
        settings.n_ctx = Self.contextTokens
        settings.n_batch = Self.contextTokens
        let threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
        settings.n_threads = threads
        settings.n_threads_batch = threads
        guard let made = llama_init_from_model(loaded, settings) else {
            llama_model_free(loaded)
            throw Failure.loadFailed
        }
        model = loaded
        context = made
    }

    private func free() {
        unloadWork?.cancel()
        unloadWork = nil
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil
        model = nil
    }

    private func scheduleUnload() {
        unloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.free() }
        unloadWork = work
        queue.asyncAfter(deadline: .now() + Self.keepLoaded, execute: work)
    }

    private func generate(_ prompt: String, maxTokens: Int, stop: StopFlag) throws -> String {
        try loadIfNeeded()
        guard let model, let context else { throw Failure.loadFailed }
        let vocab = llama_model_get_vocab(model)
        llama_memory_clear(llama_get_memory(context), true)

        var tokens = tokenize(prompt, vocab: vocab)
        guard !tokens.isEmpty else { throw Failure.failed }
        guard tokens.count + maxTokens <= Int(Self.contextTokens) else { throw Failure.tooLong }

        let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())

        let decoded = tokens.withUnsafeMutableBufferPointer { buffer in
            llama_decode(context, llama_batch_get_one(buffer.baseAddress, Int32(buffer.count)))
        }
        guard decoded == 0 else { throw Failure.failed }

        var bytes: [CChar] = []
        let endOfTurn = tokenize("<end_of_turn>", vocab: vocab)
        for _ in 0..<maxTokens {
            if stop.value.load(ordering: .relaxed) { throw CancellationError() }
            var next = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, next) || endOfTurn == [next] { break }
            bytes += piece(next, vocab: vocab)
            let step = withUnsafeMutablePointer(to: &next) { llama_decode(context, llama_batch_get_one($0, 1)) }
            guard step == 0 else { throw Failure.failed }
        }
        return String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private func tokenize(_ text: String, vocab: OpaquePointer?) -> [llama_token] {
        let utf8 = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(utf8) + 8)
        let count = llama_tokenize(vocab, text, utf8, &tokens, Int32(tokens.count), false, true)
        return count < 0 ? [] : Array(tokens.prefix(Int(count)))
    }

    private func piece(_ token: llama_token, vocab: OpaquePointer?) -> [CChar] {
        var buffer = [CChar](repeating: 0, count: 64)
        var written = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        if written < 0 {
            buffer = [CChar](repeating: 0, count: Int(-written))
            written = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        }
        return written > 0 ? Array(buffer.prefix(Int(written))) : []
    }
}
