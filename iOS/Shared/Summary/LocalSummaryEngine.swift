import Foundation

/// The summary model (D18): Qwen3 4B Instruct 2507, 4-bit MLX, Apache 2.0.
/// Downloaded only when Settings' Download is tapped, into swift-huggingface's
/// cache layout in `Application Support/SummaryModel/`, one copy, not in
/// backups (§7); offline afterwards.
enum SummaryModel {
    static let repo = "mlx-community/Qwen3-4B-Instruct-2507-4bit"
    static let revision = "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b"
    /// `model.safetensors` at that revision, from Hugging Face's file listing.
    static let weightsBytes = 2_263_022_417
    /// Weights, tokenizer and configuration, for Settings before the tap.
    static let size = "2.3 GB"
    static let name = "Qwen3 4B"

    static var folder: URL { .applicationSupportDirectory.appending(path: "SummaryModel", directoryHint: .isDirectory) }
    static var snapshot: URL {
        folder.appending(path: "models--\(repo.replacingOccurrences(of: "/", with: "--"))/snapshots/\(revision)",
                         directoryHint: .isDirectory)
    }

    /// Checked without a request: the configuration, the tokenizer and the whole weights file.
    static var isDownloaded: Bool {
        func file(_ name: String) -> URL { snapshot.appending(path: name).resolvingSymlinksInPath() }
        let weights = (try? file("model.safetensors").resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return weights == weightsBytes && ["config.json", "tokenizer.json"].allSatisfy {
            FileManager.default.fileExists(atPath: file($0).path)
        }
    }
}

// Only with mlx-swift-lm, swift-transformers and swift-huggingface linked
// (they need Xcode's Metal Toolchain to build), and never in the widget
// extension (§8.1): otherwise the stub below, and no On-device Model choice.
#if !WIDGET_EXTENSION && canImport(MLXLLM)
import HuggingFace
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
import os

extension SummaryModel {
    static let isSupported = true

    /// Settings' Download, on any network (D18). A failure or a cancellation
    /// keeps the files already finished; swift-huggingface 0.11.0 doesn't resume
    /// an interrupted file, so the next Download starts the weights again.
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        summaryLog.info("summary model download started")
        var store = folder
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? store.setResourceValues(values)
        // No token, nothing about the owner: the public files of one revision.
        let hub = HubClient(host: HubClient.defaultHost, bearerToken: nil, cache: HubCache(cacheDirectory: folder))
        _ = try await hub.downloadSnapshot(of: Repo.ID(stringLiteral: repo), revision: revision) { progress($0.fractionCompleted) }
        summaryLog.info("summary model downloaded: \(isDownloaded ? "complete" : "incomplete", privacy: .public)")
    }
}

/// Qwen3 4B through mlx-swift-lm, from its folder: no network. One fresh
/// session per request, a 4,096-token context like Apple's model, so the
/// Summarizer's recipe is unchanged. GPU: foreground only (§8.2).
struct LocalSummaryEngine: SummaryEngine {
    let container: ModelContainer

    static let context = 4_096
    static let replyTokens = 1_000
    /// Weights and a full context, with room (§8.2).
    static let neededMemory = 3_500_000_000

    var name: String { "\(SummaryModel.name) on this iPhone" }

    /// After Parakeet is released: refuses rather than risk a jetsam kill.
    static func load() async throws -> LocalSummaryEngine {
        guard os_proc_available_memory() >= neededMemory else { throw SummaryError.memory }
        Memory.cacheLimit = 20 * 1024 * 1024
        let started = Date()
        do {
            let container = try await LLMModelFactory.shared.loadContainer(from: SummaryModel.snapshot, using: TokenizerLoaderBridge())
            summaryLog.info("summary model loaded in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
            return LocalSummaryEngine(container: container)
        } catch {
            // Kept: `isDownloaded` checked the weights' exact size, and a load can fail for
            // memory or Metal; deleting would cost the 2.3 GB again. The summary says why, with Try Again.
            summaryLog.error("summary model didn't load: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    /// MLX's buffers go with the last reference to the container.
    static func released() { Memory.clearCache() }

    func budget(_ language: Language) async -> Int {
        let fixed = await tokens(SummaryPrompt.instructions(language) + SummaryPrompt.build(transcript: ""))
        return max(500, Self.context - fixed - Self.replyTokens)
    }

    func tokens(_ text: String) async -> Int {
        await container.perform { context in context.tokenizer.encode(text: text).count }
    }

    /// Qwen's recommended sampling for the instruct model (its card).
    func respond(_ prompt: String, language: Language) async throws -> String {
        let session = ChatSession(container, instructions: SummaryPrompt.instructions(language),
                                  generateParameters: GenerateParameters(maxTokens: Self.replyTokens, temperature: 0.7, topP: 0.8, topK: 20))
        let reply = try await session.respond(to: prompt)
        try Task.checkCancellation()
        return reply
    }
}

/// swift-transformers' tokenizer behind mlx-swift-lm's protocols: what its
/// `#huggingFaceTokenizerLoader` macro generates, without the macro package.
private struct TokenizerLoaderBridge: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
#else
/// The widget extension compiles Shared/ but never runs the engine, and must
/// not carry MLX (§8.1); nor does a build without the MLX packages.
extension SummaryModel {
    static let isSupported = false
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {}
}

struct LocalSummaryEngine: SummaryEngine {
    var name: String { "" }
    static func load() async throws -> LocalSummaryEngine { throw SummaryError.memory }
    static func released() {}
    func budget(_ language: Language) async -> Int { 0 }
    func tokens(_ text: String) async -> Int { 0 }
    func respond(_ prompt: String, language: Language) async throws -> String { "" }
}
#endif
