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
