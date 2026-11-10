import Foundation

/// One-time move of the state the rebrand renamed.
///
/// The app was called parrot until 2026-09-29. It kept settings in
/// `~/.config/parrot` and the licence, trial stamp and vocabulary in
/// `~/Library/Application Support/parrot`. HoldFn reads the new names, so
/// without this an existing install comes up with default settings, no
/// vocabulary and a trial that looks like it never started.
///
/// Moved rather than copied, and only when the new location does not exist
/// yet: that makes it a no-op from the second launch onwards, and it cannot
/// overwrite state the new name already has. The cost of the move is that a
/// pre-rebrand build left on the same Mac stops seeing its own settings —
/// accepted, because the two are the same product and only one should run.
///
/// Not migrated: the trial start date duplicated in the keychain, under
/// service `com.patronum.parrot.trial`. The file half moves with the
/// directory above, so the start date survives; the keychain half exists to
/// outlive deleting the app, and a fresh HoldFn install therefore gets a new
/// thirty days. With no licences sold yet that costs nothing.
enum Rebrand {
    static func migrateStateDirectories() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        move(
            home.appendingPathComponent(".config/parrot", isDirectory: true),
            to: home.appendingPathComponent(".config/holdfn", isDirectory: true))
        move(
            home.appendingPathComponent("Library/Application Support/parrot", isDirectory: true),
            to: home.appendingPathComponent("Library/Application Support/HoldFn", isDirectory: true))
    }

    /// HoldFn's folders were there already, so parrot's were never moved
    /// and its vocabulary was stranded: never found, never deleted. At
    /// launch (once, `Run`): the terms parrot's files have and the one in
    /// play lacks are added at its end — matched as Add Selection matches,
    /// on the term before any aliases, ignoring case — the file written
    /// whole and atomically, and logged. Parrot's files stay as they are;
    /// Uninstall offers to remove them. Returns how many were added, or nil
    /// when there is no parrot vocabulary or a file does not read.
    @discardableResult
    static func mergeVocabulary(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Int? {
        let fm = FileManager.default
        let sources = ["Library/Application Support/parrot/vocabulary.txt", ".config/parrot/vocabulary.txt"]
            .map(home.appendingPathComponent).filter { fm.fileExists(atPath: $0.path) }
        guard !sources.isEmpty else { return nil }
        let new = home.appendingPathComponent("Library/Application Support/HoldFn/vocabulary.txt")
        let legacy = home.appendingPathComponent(".config/holdfn/vocabulary.txt")
        let target = fm.fileExists(atPath: new.path) || !fm.fileExists(atPath: legacy.path) ? new : legacy
        guard var text = try? VocabularyText.read(target).text else { return nil }
        var added: [String] = []
        for source in sources {
            guard let theirs = try? VocabularyText.read(source).text else { return nil }
            let merged = union(text, theirs)
            text = merged.text
            added += merged.added
        }
        guard !added.isEmpty else { return 0 }
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: target, options: .atomic)
        } catch {
            return nil
        }
        logStamped("rebrand: \(added.count) term(s) from parrot's vocabulary added to \(target.path)")
        return added.count
    }

    /// `text` with the lines of `other` whose term it lacks after it, each
    /// term once. Pure.
    static func union(_ text: String, _ other: String) -> (text: String, added: [String]) {
        func term(_ line: Substring) -> String? {
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.hasPrefix("#") else { return nil }
            let word = entry.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let key = word.trimmingCharacters(in: .whitespaces).lowercased()
            return key.isEmpty ? nil : key
        }
        var have = Set(text.split(whereSeparator: \.isNewline).compactMap(term))
        let added = other.split(whereSeparator: \.isNewline).filter { line in
            term(line).map { have.insert($0).inserted } ?? false
        }.map { $0.trimmingCharacters(in: .whitespaces) }
        guard !added.isEmpty else { return (text, []) }
        let base = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
        return (base + added.joined(separator: "\n") + "\n", added)
    }

    /// Best-effort throughout: a failed migration must leave the app starting
    /// on defaults, not refusing to start.
    private static func move(_ old: URL, to new: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.createDirectory(
            at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.moveItem(at: old, to: new)
    }
}
