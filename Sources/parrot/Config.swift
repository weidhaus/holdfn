import Foundation

/// Optional user config at ~/.config/parrot/config.json:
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
///       "clipboard": true,
///       "transcript_recall": true
///     }
///
/// Resolution order for every setting: command-line flag > config file >
/// built-in default. The LaunchAgent therefore carries no settings of its own —
/// change the file and restart, rather than re-running `parrot install` and
/// remembering every flag you had set.
enum Config {
    static let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/parrot/config.json")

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

    /// Write a single key, preserving everything else in the file.
    static func set(_ key: String, to value: Any) throws {
        var object = load() ?? [:]
        object[key] = value
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: path, options: .atomic)
    }

    /// Remove a key entirely, so it falls back to the built-in default.
    static func remove(_ key: String) throws {
        guard var object = load() else { return }
        object.removeValue(forKey: key)
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: path, options: .atomic)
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
