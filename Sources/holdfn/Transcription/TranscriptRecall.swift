import AppKit
import Foundation

/// Keeps the most recent transcript recoverable.
///
/// `TextInjector` is fire-and-forget: it posts key events and returns, with no
/// way to know a text field received them. Electron apps drop characters,
/// secure fields swallow them, and a hands-free take types wherever the cursor
/// happens to be when it ends. When that goes wrong the transcript is gone —
/// spoken, transcribed correctly, and lost. This is the copy that survives.
enum TranscriptRecall {
    /// Single file, overwritten each time — the last transcript, not a history.
    /// A log of everything ever dictated is not something holdfn should create
    /// behind your back.
    static var fileURL: URL {
        // The selftest points this at a scratch file (`SelfTest.run`): its
        // recall and take checks overwrote, then cleared, the person's own.
        if let override = ProcessInfo.processInfo.environment["HOLDFN_LAST_TRANSCRIPT"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/holdfn/last-transcript.txt")
    }

    /// Put the transcript on the clipboard as an ordinary copy: Copy Last
    /// Transcript, `holdfn last --copy`, and the clipboard preference. Each
    /// is the person asking for it, so a clipboard manager may keep it.
    @MainActor
    static func copyToClipboard(_ text: String) {
        _ = copy(text, recovery: false)
    }

    /// The nspasteboard.org markers. A clipboard manager skips an entry marked
    /// transient and does not record one marked concealed.
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// Put it on the clipboard, saying whether the pasteboard took it, so
    /// "Copied" is never claimed on a failed write. A `recovery` copy — the
    /// one a take makes because it could not type — carries both markers: it
    /// is there to be pasted once, not to join a clipboard history nobody
    /// asked for.
    @MainActor
    static func copy(_ text: String, recovery: Bool) -> Bool {
        guard !text.isEmpty else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        guard board.writeObjects([item(text, recovery: recovery)]) else { return false }
        ledger.wrote(board.changeCount)
        return true
    }

    /// HoldFn's own writes to the clipboard, and the restore a paste owes.
    @MainActor static var ledger = Ledger()

    /// Kept apart from the pasteboard so `selftest` can drive it. An item
    /// cannot say who wrote it, but the change count HoldFn last wrote at
    /// can: a recovery copy is concealed-marked, and must not be taken for
    /// a password and left unrestored.
    struct Ledger {
        /// What a paste covered, to be put back after it.
        struct Restore {
            var saved: [NSPasteboardItem]
            /// HoldFn's own, or not concealed. A password a manager put
            /// there is left for the manager to clear.
            var restorable: Bool
            /// HoldFn's own: a recovery copy not yet pasted.
            var ours: Bool
            /// The change count the paste's transcript went on at.
            var written = 0
        }

        private(set) var ownWrite: Int?
        private(set) var pending: Restore?

        /// Whether HoldFn wrote what the clipboard holds now.
        func isOwn(_ now: Int) -> Bool { ownWrite == now }

        /// HoldFn's own item goes back even though it is concealed-marked;
        /// anyone else's concealed item is a password, and stays gone.
        static func restorable(ours: Bool, concealed: Bool) -> Bool { ours || !concealed }

        /// The restore still owed by a paste the clipboard holds now: a
        /// second paste within the wait covers the same original, not the
        /// first paste's transcript.
        func owed(now: Int) -> Restore? { pending?.written == now ? pending : nil }

        mutating func wrote(_ count: Int) { ownWrite = count }

        mutating func pasted(_ restore: Restore) {
            pending = restore
            ownWrite = restore.written
        }

        /// When the wait is over: what to put back, if anything. Only the
        /// latest paste restores, only if nothing has written since — a copy
        /// made meanwhile is the person's — and only what may be restored.
        mutating func due(written: Int, now: Int) -> Restore? {
            guard let owed = pending, owed.written == written else { return nil }
            pending = nil
            return now == written && owed.restorable ? owed : nil
        }

        mutating func restored(_ count: Int, ours: Bool) { ownWrite = ours ? count : nil }
    }

    static func item(_ text: String, recovery: Bool) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if recovery {
            item.setData(Data(), forType: transientType)
            item.setData(Data(), forType: concealedType)
        }
        return item
    }

    /// What a take does with the clipboard once it has typed, or failed to.
    enum ClipboardUse: Equatable {
        /// Typed, and the preference is off: the clipboard is not touched.
        case none
        /// Typed, and the preference asks for a copy of each transcript.
        case keep
        /// Not typed: the copy is the only way the text survives, so it is
        /// made whatever the preference says.
        case recover
    }

    static func clipboardUse(typed: Bool, keepCopy: Bool) -> ClipboardUse {
        guard typed else { return .recover }
        return keepCopy ? .keep : .none
    }

    /// Persist the transcript so `holdfn last` can reach it from another
    /// process. Written 0600 — it is the most sensitive thing holdfn handles.
    /// Empty text is ignored: a silent take must not erase the last real one.
    static func save(_ text: String) {
        guard !text.isEmpty else { return }
        let url = fileURL
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: [.atomic])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            FileHandle.standardError.write(Data("  could not save transcript: \(error)\n".utf8))
        }
    }

    static func load() -> String? {
        guard let data = try? Data(contentsOf: fileURL),
            let text = String(data: data, encoding: .utf8),
            !text.isEmpty
        else { return nil }
        return text
    }

    /// Whether Copy Last Transcript has anything to copy, for the menu to
    /// enable it by.
    static var hasStored: Bool { load() != nil }

    static func clear() throws {
        let url = fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
