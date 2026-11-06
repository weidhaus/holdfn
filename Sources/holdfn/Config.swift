import Foundation

/// Optional user config at ~/.config/holdfn/config.json:
///
///     {
///       "hotkey": "right-option",
///       "model": "parakeet-tdt-0.6b",
///       "input_device": "BuiltInMicrophoneDevice",
///       "mic_idle": 30,
///       "mic_always_on": false,
///       "overlay": true,
///       "preview": true,
///       "stop_phrase": "over and out",
///       "keep_fillers": false,
///       "log_transcripts": false,
///       "clipboard": false,
///       "transcript_recall": true,
///       "omlx_host": "http://127.0.0.1:8000"
///     }
///
/// Resolution order for every setting: command-line flag > config file >
/// built-in default. The LaunchAgent therefore carries no settings of its own —
/// change the file and restart, rather than re-running `holdfn install` and
/// remembering every flag you had set.
enum Config {
    /// Where the settings live.
    ///
    /// Overridable through HOLDFN_CONFIG so a test can point somewhere disposable.
    /// Without it `selftest` deleted and rewrote the real file — it restored a
    /// copy afterwards, but a crash in between would not have, and it printed
    /// "is not valid JSON" against the user's own path while doing it. A check
    /// that edits live settings to prove a parser works is a bad trade.
    static var path: URL {
        if let override = ProcessInfo.processInfo.environment["HOLDFN_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/holdfn/config.json")
    }

    static func string(_ key: String) -> String? {
        guard let v = load()?[key] as? String, !v.isEmpty else { return nil }
        return v
    }

    static func double(_ key: String) -> Double? {
        guard let v = load()?[key] else { return nil }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return nil
    }

    static func bool(_ key: String) -> Bool? { load()?[key] as? Bool }

    /// The push-to-talk key.
    ///
    /// Stored as a recorded keycode and flag rather than a name, because the
    /// point of recording is that the key may not have one — but a bare name
    /// is still read, so a settings file written by an older holdfn keeps
    /// working untouched.
    static func hotkey() -> Hotkey? { Hotkey.fromStored(load()?["hotkey"]) }

    /// Sticky hold: the latch key, and whether it is on at all.
    ///
    /// Resolved together because a latch the current hotkey shares a flag with
    /// would lock the instant the take began — `LatchKey.resolve` refuses
    /// those, and nil here means the state machine can never reach `.locked`.
    static func latch(for hotkey: Hotkey) -> LatchKey? {
        guard bool("sticky_hold") ?? true else { return nil }
        return LatchKey.resolve(string("latch_key"), for: hotkey)
    }

    /// Where oMLX is listening, when it is not on this Mac's default port.
    ///
    /// A whole address rather than a port, because the useful case is not a
    /// moved port — it is a Mac Studio under the desk doing the work for a
    /// laptop. Worth saying out loud: pointing this somewhere else sends the
    /// recording to that machine. Whether it stays off the internet is the
    /// user's own network's business, not something holdfn can promise — "on
    /// this Mac" becomes "on that one", and `OMLX.address` supplies https for
    /// anything that is not loopback because of it.
    static func omlxHost() -> URL? {
        guard let typed = string("omlx_host") else { return nil }
        return OMLX.address(typed)
    }

    /// The spoken phrase that finishes a hands-free take, or nil when it is
    /// switched off. Off is stored as an empty string, which `string` cannot
    /// tell from absent: absent means the default phrase.
    static func stopPhrase() -> String? {
        guard let stored = load()?["stop_phrase"] as? String else { return "over and out" }
        let phrase = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return phrase.isEmpty ? nil : phrase
    }

    /// What ⌘Q does while the hub window is open.
    ///
    /// Defaults to closing the window, because holdfn is a push-to-talk key:
    /// the reflex that closes a document should not also take the hotkey down
    /// with it.
    static func commandQQuits() -> Bool { bool("cmd_q_quits") ?? false }

    /// An ntfy topic URL (https://host/topic) that every alert is also pushed
    /// to, for the phone; nil keeps alerts on the Mac.
    static func alertsNtfyURL() -> URL? {
        string("alerts_ntfy_url").flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }

    /// ntfy access token for that topic, sent as a bearer token.
    static func alertsNtfyToken() -> String? { string("alerts_ntfy_token") }

    /// Write a single key, preserving everything else in the file.
    static func set(_ key: String, to value: Any) throws {
        var object = load() ?? [:]
        object[key] = value
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: path, options: .atomic)
        try ownerOnly()
    }

    /// Remove a key entirely, so it falls back to the built-in default.
    static func remove(_ key: String) throws {
        guard var object = load() else { return }
        object.removeValue(forKey: key)
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: path, options: .atomic)
        try ownerOnly()
    }

    /// The file can hold an ntfy token, and an atomic write lands with the
    /// default umask — readable by every account on the Mac.
    private static func ownerOnly() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }

    /// Re-read per lookup. Settings are resolved once at startup, so caching
    /// this would buy nothing and cost a lock under strict concurrency.
    static func load() -> [String: Any]? {
        guard let data = try? Data(contentsOf: path) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            FileHandle.standardError.write(Data(
                "warning: \(path.path) is not valid JSON — ignoring it\n".utf8))
            return nil
        }
        return object
    }
}
