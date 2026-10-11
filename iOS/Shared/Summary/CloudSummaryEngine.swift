import Foundation
import Security
import Synchronization

/// Claude or ChatGPT with the owner's own API key (D19, §8.2): the one
/// provider the owner chose and confirmed in Settings › Summaries.
enum CloudProvider: String, CaseIterable, Identifiable, Sendable {
    case anthropic, openAI

    var id: String { rawValue }
    var company: String { self == .anthropic ? "Anthropic" : "OpenAI" }
    var product: String { self == .anthropic ? "Claude" : "ChatGPT" }
    var console: String { self == .anthropic ? "console.anthropic.com" : "platform.openai.com" }
    var keyPrompt: String { self == .anthropic ? "sk-ant-…" : "sk-…" }
    /// The Keychain account of its key (§7).
    var account: String { self == .anthropic ? "anthropic" : "openai" }

    /// The picker's models, the default first; prices per million tokens in
    /// and out, from the providers' pages on 11 October 2026 (§5.5).
    var models: [CloudModel] {
        switch self {
        case .anthropic: [.init(id: "claude-opus-5-5", name: "Claude Opus 5.5", price: "$4 / $20"),
                          .init(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", price: "$2 / $10"),
                          .init(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", price: "$0.10 / $0.50")]
        case .openAI: [.init(id: "gpt-6-astra", name: "GPT-6 Astra", price: "$10 / $50"),
                       .init(id: "gpt-6.1-sol", name: "GPT-6.1 Sol", price: "$2 / $10"),
                       .init(id: "gpt-6-luna", name: "GPT-6 Luna", price: "$0.10 / $0.50")]
        }
    }

    /// "Claude Opus 5.5" for the model a reply names (a dated snapshot too), else the id.
    func displayName(_ id: String) -> String {
        models.first { id == $0.id || id.hasPrefix($0.id + "-") }?.name ?? id
    }
}

struct CloudModel: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let price: String
}

/// One request per summary, the whole transcript in it (`budget`), JSON in
/// the shape `SummaryPrompt.parse` reads. HoldFn's only `URLSession` code (§7).
/// Raw HTTP: Swift has no official Anthropic SDK.
final class CloudSummaryEngine: SummaryEngine {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    let provider: CloudProvider
    let model: CloudModel
    private let key: String
    private let transport: Transport
    private let sleep: Sleep
    /// The model the last reply named: a server-side fallback is named as the model that wrote it.
    private let answered = Mutex<String?>(nil)

    init(provider: CloudProvider, model: CloudModel, key: String, transport: @escaping Transport = CloudSummaryEngine.send,
         sleep: @escaping Sleep = { try await Task.sleep(for: .seconds($0)) }) {
        self.provider = provider
        self.model = model
        self.key = key
        self.transport = transport
        self.sleep = sleep
    }

    /// "Claude Opus 5.5 at Anthropic".
    var name: String { "\(provider.displayName(answered.withLock { $0 } ?? model.id)) at \(provider.company)" }

    /// No chunking: an 8-hour recording is about 100,000 tokens, both providers take far more.
    func budget(_ language: Language) async -> Int { 400_000 }
    /// Apple's safe count, two characters a token: only compared with `budget`.
    func tokens(_ text: String) async -> Int { text.count / 2 + 1 }

    func respond(_ prompt: String, language: Language) async throws -> String {
        let request = Self.request(provider, model: model.id, key: key, system: SummaryPrompt.instructions(language), prompt: prompt)
        var retries = 0
        while true {
            let started = Date()
            let (data, response) = try await transport(request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            summaryLog.info("\(self.provider.rawValue, privacy: .public) \(self.model.id, privacy: .public): HTTP \(status) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s, retry \(retries)")
            if status == 200 {
                let reply = try Self.reply(data, provider: provider)
                answered.withLock { $0 = reply.model }
                return reply.text
            }
            guard Self.retries(status: status, body: data, provider: provider) else {
                throw Self.failure(status: status, body: data, provider: provider, model: model)
            }
            guard retries < 2 else { throw SummaryError.provider(Self.busy(provider)) }
            try await sleep(Self.delay(retryAfter: http?.value(forHTTPHeaderField: "retry-after"), retry: retries))
            retries += 1
        }
    }

    // MARK: The pure parts, checked by the self-test

    /// Opus 5.5 and Sonnet 5.5 re-run a declined request on Anthropic's
    /// recommended model; Haiku 5.5 has no server-side fallback.
    static func fallsBack(_ model: String) -> Bool { ["claude-opus-5-5", "claude-sonnet-5-5"].contains(model) }

    static func request(_ provider: CloudProvider, model: String, key: String, system: String, prompt: String) -> URLRequest {
        var request: URLRequest
        var body: [String: Any]
        switch provider {
        case .anthropic:
            request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            // No `thinking` (Opus 5.5 always thinks adaptively), no sampling, no prefill: each a 400.
            body = ["model": model, "max_tokens": 16_000, "system": system,
                    "messages": [["role": "user", "content": prompt]],
                    "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]]]
            if fallsBack(model) {
                request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                body["fallbacks"] = "default"
            }
        case .openAI:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            // `store: false`: the API keeps responses for retrieval unless told not to.
            body = ["model": model, "store": false, "instructions": system, "input": prompt,
                    "reasoning": ["effort": "low"], "max_output_tokens": 16_000,
                    "text": ["format": ["type": "json_schema", "name": "summary", "strict": true, "schema": schema]]]
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.timeoutInterval = 600
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    /// `MeetingSummary`'s shape for both APIs' strict rules: every key
    /// required, no null (`owner` is "" when the transcript doesn't say).
    static var schema: [String: Any] {
        let strings: [String: Any] = ["type": "array", "items": ["type": "string"]]
        let item: [String: Any] = ["type": "object", "additionalProperties": false, "required": ["task", "owner"],
                                   "properties": ["task": ["type": "string"], "owner": ["type": "string"]]]
        return ["type": "object", "additionalProperties": false,
                "required": ["title", "overview", "keyPoints", "decisions", "actionItems"],
                "properties": ["title": ["type": "string"], "overview": ["type": "string"], "keyPoints": strings,
                               "decisions": strings, "actionItems": ["type": "array", "items": item]]]
    }

    struct Reply: Equatable {
        let text: String
        let model: String
    }

    /// The reply's text and the model that wrote it; a refusal or a cut-off is an error.
    static func reply(_ data: Data, provider: CloudProvider) throws -> Reply {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SummaryError.unreadable("not JSON")
        }
        let model = json["model"] as? String ?? ""
        func texts(_ blocks: [[String: Any]], type: String) -> String {
            blocks.filter { $0["type"] as? String == type }.compactMap { $0["text"] as? String }.joined()
        }
        switch provider {
        case .anthropic:
            // stop_reason first; then the text blocks only (thinking and fallback blocks are skipped).
            switch json["stop_reason"] as? String {
            case "refusal": throw SummaryError.declined(provider.product)
            case "max_tokens": throw SummaryError.cutOff
            default: return Reply(text: texts(json["content"] as? [[String: Any]] ?? [], type: "text"), model: model)
            }
        case .openAI:
            if json["status"] as? String == "incomplete" {
                let reason = (json["incomplete_details"] as? [String: Any])?["reason"] as? String
                throw reason == "content_filter" ? SummaryError.declined(provider.product) : SummaryError.cutOff
            }
            let content = (json["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "message" }
                .flatMap { $0["content"] as? [[String: Any]] ?? [] }
            if content.contains(where: { $0["type"] as? String == "refusal" }) { throw SummaryError.declined(provider.product) }
            return Reply(text: texts(content, type: "output_text"), model: model)
        }
    }

    /// Rate limits and the providers' own trouble; never a quota or spend limit (OpenAI's 429 codes).
    static func retries(status: Int, body: Data, provider: CloudProvider) -> Bool {
        guard [429, 500, 503, 529].contains(status) else { return false }
        let code = errorField("code", in: body) ?? ""
        return !(provider == .openAI && status == 429
            && (["insufficient_quota", "credit_balance_exhausted"].contains(code) || code.contains("spend")))
    }

    /// `retry-after`, at most 60 s; without it 2 s, then 8 s.
    static func delay(retryAfter: String?, retry: Int) -> TimeInterval {
        if let seconds = retryAfter.flatMap(TimeInterval.init), seconds >= 0 { return min(seconds, 60) }
        return retry == 0 ? 2 : 8
    }

    /// A status `retries` turns down, in §5.7's sentences; the provider's own
    /// message for anything else it refuses (credit, spend limit, region, size).
    static func failure(status: Int, body: Data, provider: CloudProvider, model: CloudModel) -> SummaryError {
        switch status {
        case 401: return .provider("\(provider.company) didn't accept the API key. Check it in Settings › Summaries.")
        case 404: return .provider("Your \(provider.company) account can't use \(model.name). Choose another model in Settings › Summaries.")
        default:
            let message = errorField("message", in: body) ?? "HTTP \(status)"
            return .provider("\(provider.company) said: \(message)")
        }
    }

    static func busy(_ provider: CloudProvider) -> String {
        "\(provider.company) is busy, or your key's rate limit is reached. Try again in a minute."
    }

    /// Both APIs: `{"error": {"message": …, "type": …, "code": …}}`.
    private static func errorField(_ field: String, in body: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return (json?["error"] as? [String: Any])?[field] as? String
    }

    /// An ephemeral session: no cookies, no URL cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 600
        return URLSession(configuration: configuration)
    }()

    static let send: Transport = { try await session.data(for: $0) }

    /// Offline or the connection lost: the summary waits for the network, not a failure. Not a
    /// timeout: after 600 s the provider may have answered, and sending again could cost twice.
    static func isOffline(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                .dataNotAllowed, .internationalRoamingOff, .dnsLookupFailed].contains(error.code)
    }
}

/// The API keys (§7): generic passwords, this device only, never synced,
/// readable after the first unlock (the finishing task runs while locked).
/// HoldFn Mac's oMLX key helpers, with the iPhone's service.
enum Keychain {
    static let service = "com.holdfn.HoldFn.summaries"

    static func key(_ account: String, service: String = service) -> String? {
        var query = base(account, service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Whether there is one, from its attributes: the secret isn't read.
    static func hasKey(_ account: String, service: String = service) -> Bool {
        SecItemCopyMatching(base(account, service) as CFDictionary, nil) == errSecSuccess
    }

    /// nil or empty removes it.
    static func setKey(_ value: String?, account: String, service: String = service) throws {
        SecItemDelete(base(account, service) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var item = base(account, service)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    private static func base(_ account: String, _ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }
}
