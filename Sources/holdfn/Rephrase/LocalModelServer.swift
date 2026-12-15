import Foundation

/// A model server people already run on their Mac for chat apps, speaking
/// the same OpenAI-style API oMLX does: Ollama and LM Studio, each on its own
/// default port on this Mac. Loopback only and no key, so the text of a take
/// never leaves the Mac. Rephrase and Command Mode list what each serves
/// beside Apple's model and oMLX's.
enum LocalModelServer: String, CaseIterable, Identifiable, Sendable {
    case ollama
    case lmStudio = "lmstudio"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        }
    }

    /// Each app's default address. Fixed: a server on another machine is
    /// what oMLX's address is for.
    var host: URL {
        switch self {
        case .ollama: return URL(string: "http://127.0.0.1:11434")!
        case .lmStudio: return URL(string: "http://127.0.0.1:1234")!
        }
    }

    /// How a model of this server is kept in the settings file: "ollama:llama3.2".
    var prefix: String { rawValue + ":" }

    func id(for model: String) -> String { prefix + model }

    /// The server and model a stored id names, or nil. Pure.
    static func parse(_ stored: String) -> (server: LocalModelServer, model: String)? {
        for server in allCases where stored.hasPrefix(server.prefix) {
            let model = String(stored.dropFirst(server.prefix.count))
            return model.isEmpty ? nil : (server, model)
        }
        return nil
    }

    /// The chat models it serves now; empty when it is not running. From
    /// `/v1/models`, which both answer, with embedding models left out: they
    /// cannot write a reply.
    func models(session: URLSession = .noRedirects) async -> [String] {
        var request = URLRequest(url: host.appending(path: "/v1/models"))
        request.timeoutInterval = 2
        guard let (data, response) = try? await session.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return [] }
        return Self.chatModels(in: data)
    }

    /// The ids in a `/v1/models` reply, embedding models left out. Pure.
    static func chatModels(in data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let list = object["data"] as? [[String: Any]]
        else { return [] }
        return list.compactMap { $0["id"] as? String }.filter { !$0.lowercased().contains("embed") }
    }

    /// One rewrite, as oMLX does it, without a key.
    func rephrase(_ task: RewriteTask, model: String, timeout: Double, session: URLSession = .noRedirects)
        async throws -> String
    {
        try await OMLX.chat(task, model: model, host: host, key: nil, server: name, timeout: timeout, session: session)
    }
}
