import Foundation

/// An oMLX server, as a source of speech-to-text models.
///
/// oMLX is an Apache-2.0 inference server built on Apple's MLX. HoldFn's own
/// two engines are the default and stay that way — Parakeet and Whisper
/// download from inside the app and need nothing installed. oMLX is here for
/// the model somebody else chose: a Whisper build tuned for their language, a
/// model holdfn has never heard of, or a Mac Studio under the desk doing the
/// work for a laptop.
///
/// Duplicated from Meetfacts rather than shared through a package, which is the
/// standing rule for these two: identical names and values, documented, and
/// shared code only once a maintenance problem actually appears.
enum OMLX {
    static let defaultHost = URL(string: "http://127.0.0.1:8000")!

    static var host: URL { Config.omlxHost() ?? defaultHost }

    /// What someone typed, as a URL, or nil if it cannot be one.
    ///
    /// The scheme is optional because nobody types one for a machine on their
    /// own network: `mac-studio.local:8000` and `192.168.1.5:8000` are what
    /// people actually write down.
    ///
    /// The scheme we supply is `https`, except for loopback. This request body
    /// is the recording — the one thing holdfn otherwise never puts on a wire —
    /// so the address somebody types without thinking about it must not be the
    /// cleartext one. Plain HTTP is still reachable by typing it, which is the
    /// point: it becomes a choice rather than the default. Loopback keeps
    /// `http` because the traffic never leaves the machine and oMLX serves
    /// plain HTTP there, so `https` would only break the common case without
    /// protecting anything.
    static func address(_ typed: String) -> URL? {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var text = trimmed
        if !trimmed.contains("://") {
            // Resolve the host first, so we know whether to supply http or https.
            guard let bare = URL(string: "http://\(trimmed)"), let host = bare.host(), !host.isEmpty
            else { return nil }
            text = "\(isLoopback(host) ? "http" : "https")://\(trimmed)"
        }
        guard let parts = URLComponents(string: text) else { return nil }
        return server(parts)
    }

    /// The part of a typed address that is allowed to become a request.
    ///
    /// Everything refused here is something Foundation would accept and then
    /// use to send the recording somewhere other than where the text reads:
    ///
    /// - A scheme this client does not speak. `URLSession` will take
    ///   `ftp://` or `file://` and neither carries a multipart POST to an
    ///   oMLX server; the typed text would look like a server anyway.
    /// - Userinfo. In `https://box.example@elsewhere.test:8000` the recording
    ///   goes to `elsewhere.test` — what precedes the `@` is a credential,
    ///   and it is exactly where the eye looks for the host.
    /// - A query or a fragment. This URL is the base that `/v1/...` is
    ///   appended to, so neither reaches the request it appears to configure.
    /// - A port outside the legal range, which cannot be the server.
    ///
    /// A trailing slash is trimmed rather than refused: it is a typo with one
    /// obvious meaning, and `appending(path:)` would otherwise double it. So
    /// is a trailing `/v1`, which most apps want in the address and every
    /// request here adds itself.
    private static func server(_ typed: URLComponents) -> URL? {
        var parts = typed
        guard let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        guard let host = parts.host, !host.isEmpty else { return nil }
        guard parts.user == nil, parts.password == nil else { return nil }
        guard parts.query == nil, parts.fragment == nil else { return nil }
        guard parts.port.map({ $0 > 0 && $0 <= 65535 }) ?? true else { return nil }
        // One spelling from here on, because `HTTPS://` is a legal way to type
        // it and `insecureWarning` compares against the lowercase one. The
        // host is left exactly as it arrived: reassigning it loses the
        // brackets around an IPv6 literal.
        parts.scheme = scheme
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        if parts.path == "/v1" { parts.path = "" }
        return parts.url
    }

    /// A host whose traffic cannot leave this Mac.
    static func isLoopback(_ host: String) -> Bool {
        let name = host.lowercased()
        return name == "127.0.0.1" || name == "localhost" || name == "::1" || name == "[::1]"
    }

    /// Why this address puts the recording on the wire in the clear, or nil if
    /// it does not. `HubPanes` shows this under the server field; nothing
    /// blocks the address, because the user is the controller for this transfer
    /// and may well have a reason. They should not be able to miss it, though.
    static func insecureWarning(for url: URL) -> String? {
        guard url.scheme?.lowercased() == "http", let host = url.host(), !isLoopback(host)
        else { return nil }
        return "\(host) is plain HTTP, so your recordings travel to it unencrypted "
            + "and anything on the path can read them. Use an https:// address if that server has one."
    }

    /// Stored model ids carry this prefix, so the registry can tell one of
    /// oMLX's names from one of holdfn's own without asking the server —
    /// which matters at startup, before anything is known to be reachable.
    static let prefix = "omlx:"

    static func name(in id: String) -> String? {
        guard id.hasPrefix(prefix) else { return nil }
        let name = String(id.dropFirst(prefix.count))
        return name.isEmpty ? nil : name
    }

    static func id(for name: String) -> String { prefix + name }

    /// Why oMLX cannot answer. Separated because the remedies have nothing in
    /// common: start a server, paste a key, add a model, update oMLX.
    enum Trouble: Error, Equatable {
        case unreachable
        case untrusted
        /// Nothing came back within the request's timeout: a server there
        /// and slow, or a connection that never opened. Which, URLSession
        /// does not say.
        case timedOut
        case needsKey
        case noStatus
        case missing(String)
        case badReply(String)
    }

    /// The speech-to-text models oMLX is serving, by the name its API answers
    /// to.
    ///
    /// Read from `/v1/models/status`, which is the only endpoint that reports
    /// what kind of model each one is. `/v1/models` lists language models in
    /// the same breath, and sending a take to one of those is a failure with
    /// a confusing message attached — so an oMLX too old to have the status
    /// endpoint reports nothing rather than everything.
    static func speechModels() async throws -> [String] {
        guard let status = try await get("/v1/models/status"),
            let models = status["models"] as? [[String: Any]]
        else { throw Trouble.noStatus }
        return models.compactMap {
            ($0["model_type"] as? String) == "audio_stt" ? $0["id"] as? String : nil
        }
    }

    /// Ask oMLX to load a model now. Best-effort: transcription loads it
    /// anyway, this only moves the wait off the first dictation.
    static func load(_ model: String) async {
        var request = URLRequest(url: host.appending(path: "/v1/models/\(model)/load"))
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        authorize(&request)
        _ = try? await URLSession.noRedirects.data(for: request)
    }

    /// Send one take and get the words back.
    static func transcribe(_ wav: Data, model: String) async throws -> String {
        let boundary = "holdfn-\(UUID().uuidString)"
        var request = URLRequest(url: host.appending(path: "/v1/audio/transcriptions"))
        request.httpMethod = "POST"
        request.setValue(
            "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Dictation is seconds of audio, but a cold model on a busy server is
        // not seconds — and a timeout here throws away a take that cannot be
        // said again.
        request.timeoutInterval = 300
        authorize(&request)
        request.httpBody = body(wav: wav, model: model, boundary: boundary)

        let (data, response) = try await send(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw Trouble.needsKey }
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard code == 200 else {
            // oMLX answers with an OpenAI-shaped error; its message is the
            // useful half and is worth showing instead of a status code.
            let detail = (object?["error"] as? [String: Any])?["message"] as? String
            throw Trouble.badReply(detail ?? "oMLX returned \(code)")
        }
        guard let text = object?["text"] as? String else {
            throw Trouble.badReply("oMLX's reply had no text")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - HTTP

    private static func body(wav: Data, model: String, boundary: String) -> Data {
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"model\"\r\n\r\n".utf8))
        body.append(Data("\(model)\r\n".utf8))
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data(
            "Content-Disposition: form-data; name=\"file\"; filename=\"take.wav\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    /// GET a JSON endpoint. nil means the server answered something other
    /// than 200 — a path it does not have, typically — which is a different
    /// thing from the server not being there.
    static func get(_ path: String) async throws -> [String: Any]? {
        var request = URLRequest(url: host.appending(path: path))
        request.timeoutInterval = 5
        authorize(&request)
        let (data, response) = try await send(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw Trouble.needsKey }
        guard code == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Every transport failure is the same thing to a user — nothing is
    /// listening there — so they all arrive as one case rather than as
    /// whatever URLSession happened to call it. With two exceptions. A TLS
    /// failure is a server that *is* there, and "no oMLX server at ..."
    /// sends somebody looking for the wrong problem. That one is what makes
    /// the https default survivable: the commonest way to meet it is a server
    /// on the LAN that only speaks cleartext, and the message has to say so
    /// rather than claim nothing is listening. And a timeout, which may be
    /// either: a cold model loading, or a connect that never completed.
    ///
    /// A redirect is not followed (`URLSession.noRedirects`): it would send
    /// the take and the key on to a host nobody typed.
    static func send(_ request: URLRequest, session: URLSession = .noRedirects) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where isTLSFailure(error.code) {
            throw Trouble.untrusted
        } catch let error as URLError where error.code == .timedOut {
            // A cold model loading, a long rewrite, or a host that never
            // took the connection: said as neither.
            throw Trouble.timedOut
        } catch {
            throw Trouble.unreachable
        }
    }

    /// The URLSession codes that mean the port answered and the connection
    /// still could not be secured — a certificate this Mac will not accept,
    /// or no TLS on the other end at all, which is what `secureConnectionFailed`
    /// usually is on a LAN. Nothing here is recoverable by trusting it anyway
    /// — the recording is the request body, so an unidentified server is not a
    /// server we send it to.
    private static func isTLSFailure(_ code: URLError.Code) -> Bool {
        switch code {
        case .secureConnectionFailed, .serverCertificateUntrusted,
            .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
            .serverCertificateNotYetValid, .clientCertificateRejected,
            .clientCertificateRequired:
            return true
        default:
            return false
        }
    }

    /// Bearer, which is what an OpenAI-compatible server expects. Omitted
    /// entirely when there is no key, because oMLX can be told not to want one.
    private static func authorize(_ request: inout URLRequest) {
        guard let key = OMLXKey.current else { return }
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
}

extension OMLX.Trouble: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unreachable:
            return "no oMLX server at \(OMLX.host.absoluteString)"
        case .timedOut:
            return "no answer in time from oMLX at \(OMLX.host.absoluteString)"
        case .untrusted:
            return "\(OMLX.host.host() ?? OMLX.host.absoluteString) answered, but HoldFn could not open a verified HTTPS connection to it. Either that server does not speak HTTPS, or its certificate could not be verified. HoldFn does not send a recording to a server it cannot identify. Give that server a certificate this Mac trusts, or type the address with an explicit http:// to send the recording in the clear on purpose."
        case .needsKey:
            return "oMLX needs an API key — add it in HoldFn's Model settings under Custom models, or switch off the key check in the oMLX dashboard"
        case .noStatus:
            return "this oMLX is too old to say which of its models transcribe speech — update it"
        case .missing(let model):
            return "oMLX is not serving \(model) any more"
        case .badReply(let detail):
            return detail
        }
    }
}

/// The API key oMLX wants, if it wants one.
///
/// oMLX generates a key on first run and checks it even on loopback unless
/// that check is switched off in its dashboard. Asking every user to copy a
/// secret between two apps on the same Mac would be friction for nothing, so
/// the key is read from oMLX's own settings file when it is there.
///
/// A key typed into holdfn still wins: someone running oMLX on another
/// machine, or with a key that is not in that file, needs a way to say so.
/// That one goes in the keychain rather than the config file — config.json is
/// plain text people paste into support mails.
///
/// The settings-file key is this Mac's own oMLX server's secret, so it is only
/// offered to a loopback host. A server on another machine gets a typed key or
/// none: its operator has no business holding the key to this one.
enum OMLXKey {
    enum Source: Equatable {
        case typed
        case omlxSettings
        case none
    }

    static var service: String {
        ProcessInfo.processInfo.environment["HOLDFN_OMLX_SERVICE"] ?? "com.holdfn.HoldFn.omlx"
    }

    /// oMLX's settings file. Read-only, and never written to — it is another
    /// application's, and holdfn has no business editing it.
    static var settingsURL: URL {
        if let override = ProcessInfo.processInfo.environment["HOLDFN_OMLX_SETTINGS"],
            !override.isEmpty
        {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".omlx/settings.json")
    }

    static var current: String? { typed() ?? localSettings() }

    static var source: Source {
        if typed() != nil { return .typed }
        return localSettings() != nil ? .omlxSettings : .none
    }

    /// The settings-file key, but only while holdfn is talking to this Mac.
    static func localSettings() -> String? {
        guard let host = OMLX.host.host(), OMLX.isLoopback(host) else { return nil }
        return fromSettings()
    }

    /// The key as oMLX has it, or nil when there is no file, no key in it, or
    /// the file is not the shape this expects. Every one of those is a reason
    /// to fall back quietly rather than to fail: the server may not want a key
    /// at all.
    static func fromSettings() -> String? {
        guard let data = try? Data(contentsOf: settingsURL),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let auth = object["auth"] as? [String: Any],
            let key = auth["api_key"] as? String,
            !key.isEmpty
        else { return nil }
        return key
    }

    // MARK: - Keychain

    private static func query() -> [String: Any] { Keychain.scoped(item()) }

    private static func item() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "api-key",
        ]
    }

    static func typed() -> String? {
        var lookup = query()
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data, let text = String(data: data, encoding: .utf8),
            !text.isEmpty
        else { return nil }
        return text
    }

    /// Store a key, or clear it by passing nil or an empty string. A new key
    /// replaces the old one in place, and is added only where there was
    /// none: deleting first lost the working key whenever the add failed.
    /// Throws what the keychain refused (locked, a prompt declined), so the
    /// pane says so rather than seem to have saved it; none there to clear
    /// is no error.
    static func store(_ key: String?) throws {
        guard let key, !key.isEmpty else {
            let status = Keychain.delete(item())
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Refused(status: status) }
            return
        }
        let value: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = SecItemUpdate(query() as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query().merging(value) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Refused(status: status) }
    }

    struct Refused: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "The keychain refused the oMLX key: " + ((SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)")
        }
    }
}

/// Dictation through a model oMLX is serving.
actor OMLXTranscriber: Transcriber {
    let modelID: String
    /// The name oMLX answers to, without holdfn's prefix.
    private let served: String

    init(model: TranscriptionModel) {
        modelID = model.id
        served = OMLX.name(in: model.id) ?? model.id
    }

    /// Nothing is downloaded here — the weights are the server's. What this
    /// checks is that the model is still being served, because the answer
    /// belongs at the moment someone switches to it and not in the middle of
    /// their first sentence.
    func warmUp() async throws {
        let models = try await OMLX.speechModels()
        guard models.contains(served) else { throw OMLX.Trouble.missing(served) }
        FileHandle.standardError.write(Data("loading \(modelID)...\n".utf8))
        await OMLX.load(served)
        FileHandle.standardError.write(Data("✓ \(modelID) ready\n".utf8))
    }

    func transcribe(_ audio: [Float]) async throws -> String {
        let wav = WAVWriter.data(
            samples: audio, sampleRate: Int(AudioCapture.targetSampleRate))
        return try await OMLX.transcribe(wav, model: served)
    }
}
