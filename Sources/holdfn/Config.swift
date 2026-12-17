import Foundation
import Synchronization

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
    ///
    /// With no `omlx_host` of its own, HoldFn follows the address Meetfacts
    /// is set to (`siblingHost()`), but only a loopback one: a port moved on
    /// this Mac is the friction worth saving. A server on another machine is
    /// where recordings would go, and that is HoldFn's own setting to make —
    /// never something an update or the other app's file decides for it.
    static func omlxHost() -> URL? {
        if let typed = string("omlx_host") { return OMLX.address(typed) }
        if let typed = siblingHost() { return OMLX.address(typed) }
        return nil
    }

    /// Meetfacts' `omlx_host`, when it has one and it is on this Mac.
    ///
    /// Loopback only. Following a remote one would send dictation to another
    /// machine with nobody asking HoldFn, and would leave "Use This Mac" —
    /// which clears HoldFn's own address — snapping back to it.
    ///
    /// Read-only: Meetfacts' file is another application's, and HoldFn has no
    /// business editing it — the same rule `OMLXKey` applies to oMLX's own
    /// settings. A file that is not there, or does not parse, answers nil and
    /// HoldFn runs on its own config or the default port.
    ///
    /// Overridable through HOLDFN_SIBLING_CONFIG so a check can point it at
    /// a fixture, as `path` is by HOLDFN_CONFIG.
    static func siblingHost() -> String? {
        let url: URL
        if let override = ProcessInfo.processInfo.environment["HOLDFN_SIBLING_CONFIG"],
            !override.isEmpty
        {
            url = URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        } else {
            url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/meetfacts/config.json")
        }
        guard let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let host = object["omlx_host"] as? String, !host.isEmpty,
            let name = OMLX.address(host)?.host(), OMLX.isLoopback(name)
        else { return nil }
        return host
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

    /// Type British spellings (`BritishSpelling`). Free.
    static func britishSpelling() -> Bool { bool("british_spelling") ?? BritishSpelling.defaultOn }

    /// Write a single key, preserving everything else in the file. Throws,
    /// writing nothing, when the file is there and does not read
    /// (`Unreadable`): written back, it would be this one key and nothing
    /// of the hotkey or the host somebody set by hand.
    static func set(_ key: String, to value: Any) throws {
        var object = try current()
        object[key] = value
        try write(object)
    }

    /// Remove keys entirely, so they fall back to the built-in defaults, in
    /// one write, and none when none was there. Throws, as `set` does, when
    /// the file does not read.
    static func remove(_ keys: String...) throws {
        var object = try current()
        let before = object.count
        for key in keys { object.removeValue(forKey: key) }
        guard object.count < before else { return }
        try write(object)
    }

    /// The settings back into the file, owner-only from its first byte
    /// (`PrivateFile`): an atomic write lands with the umask, readable by
    /// every account on the Mac until a chmod. Into the file a linked
    /// config.json points to, so the link stays one.
    private static func write(_ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try PrivateFile.write(data, to: path.resolvingSymlinksInPath())
    }

    /// At launch: take out the keys an older HoldFn wrote and nothing reads
    /// any more — its ntfy alerts, whose token sat in the file in plain
    /// text. Once: after that there are none, and nothing is written. A
    /// file that does not read is set aside and left as it is (`remove`),
    /// and launch goes on.
    static func dropRetired() {
        try? remove("alerts_ntfy_url", "alerts_ntfy_token")
    }

    /// The file is there and is not settings HoldFn can read: a stray
    /// smart quote, a missing comma.
    struct Unreadable: LocalizedError {
        var errorDescription: String? {
            "HoldFn can't read its settings file, so it didn't change it. Fix the mistake in \(Config.path.path), or delete the file to start again."
        }
    }

    /// The settings to write back with one key changed: none when there is
    /// no file yet. A file that is there and does not read throws, and a
    /// copy of it is kept beside it (`setAside`).
    private static func current() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: path.path) else { return [:] }
        guard let object = load() else {
            setAside()
            throw Unreadable()
        }
        return object
    }

    /// The file is there and does not read, so HoldFn runs on its defaults
    /// and changes nothing in it. Checked every minute for the menu, which
    /// says so; a copy is kept aside the first time.
    static var isUnreadable: Bool {
        guard FileManager.default.fileExists(atPath: path.path), load() == nil else { return false }
        setAside()
        return true
    }

    /// The menu's problem row while `isUnreadable`.
    static let unreadableTitle = "HoldFn can't read its settings file"
    static var unreadableDetail: String {
        "Something in \(path.path) isn't right, so HoldFn is using its built-in settings and won't change the file. A copy is kept beside it. Fix the mistake, or delete the file to start again."
    }

    /// A copy of the unreadable file beside it, `config.json.bad-<date>`,
    /// unless one already holds these very bytes: whatever happens to the
    /// file next, what somebody typed into it is kept.
    private static func setAside() {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: path) else { return }
        let folder = path.deletingLastPathComponent()
        let prefix = path.lastPathComponent + ".bad-"
        let kept = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(prefix) }
        guard !kept.contains(where: { (try? Data(contentsOf: folder.appendingPathComponent($0))) == data }) else { return }
        let copy = badCopy(of: path)
        // 0600 from its first byte, as `Config` writes settings.
        guard !fm.fileExists(atPath: copy.path), (try? PrivateFile.write(data, to: copy)) != nil else { return }
        FileHandle.standardError.write(Data("warning: kept a copy of the unreadable settings at \(copy.path)\n".utf8))
        pruneBadCopies(of: path)
    }

    /// Set-aside copies kept beside a file (`badCopy`): the newest.
    static let badCopiesKept = 3

    /// All but the newest `badCopiesKept` of `url`'s set-aside copies go:
    /// ten broken edits left ten. Their names sort by their date.
    static func pruneBadCopies(of url: URL) {
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent + ".bad-"
        let copies = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(prefix) }.sorted()
        for old in copies.dropLast(badCopiesKept) { try? fm.removeItem(at: folder.appendingPathComponent(old)) }
    }

    /// Where a file HoldFn could not read is kept rather than written over:
    /// its name, then ".bad-" and the date and time.
    static func badCopy(of url: URL, at date: Date = Date()) -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        return url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".bad-" + format.string(from: date))
    }

    /// Re-read per lookup. Settings are resolved once at startup, so caching
    /// this would buy nothing and cost a lock under strict concurrency.
    static func load() -> [String: Any]? {
        guard let data = try? Data(contentsOf: path) else { return nil }
        // Emptied, it holds no settings, rather than broken ones.
        if data.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Once per edit: it is read once a minute and at every key-down.
            let modified = (try? FileManager.default.attributesOfItem(atPath: path.path))?[.modificationDate] as? Date
            let edit = "\(path.path) \(modified?.timeIntervalSince1970 ?? 0)"
            if warned.withLock({ last in defer { last = edit }; return last != edit }) {
                FileHandle.standardError.write(Data("warning: \(path.path) is not valid JSON — ignoring it\n".utf8))
            }
            return nil
        }
        return object
    }

    /// The broken file, and its modification date, last warned about.
    private static let warned = Mutex<String?>(nil)
}
