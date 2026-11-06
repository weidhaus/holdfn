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
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/holdfn/last-transcript.txt")
    }

    /// Put the transcript on the clipboard. This is the primary recovery path:
    /// if injection lands somewhere wrong, ⌘V puts it right.
    @MainActor
    static func copyToClipboard(_ text: String) {
        _ = copy(text)
    }

    /// The same, saying whether the pasteboard took it, so "Copied" is never
    /// claimed on a failed write.
    @MainActor
    static func copy(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return write([transcriptItem(text)], to: .general)
    }

    // MARK: - The clipboard around a typed take

    /// The nspasteboard.org markers. A clipboard manager skips an entry marked
    /// transient and does not record one marked concealed. A dictation is
    /// both: it is on the clipboard only to recover from a drop, and a log of
    /// everything dictated is not something holdfn should leave in another
    /// app's history any more than in its own.
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// One pasteboard item as values, its types in the owner's order — the
    /// first is the one a reader prefers, so the order is part of the content.
    struct Entry: Equatable {
        let type: NSPasteboard.PasteboardType
        let data: Data
    }
    typealias Item = [Entry]

    /// What the clipboard should be given at one point of a take.
    enum Step: Equatable {
        case leave
        case write([Item])
    }

    static func transcriptItem(_ text: String) -> Item {
        [Entry(type: .string, data: Data(text.utf8)),
         Entry(type: transientType, data: Data()),
         Entry(type: concealedType, data: Data())]
    }

    /// Before typing: put the transcript up as the fallback, so a drop still
    /// leaves it a ⌘V away — when the clipboard preference is on, and not
    /// over something another app marked concealed or transient. That is a
    /// password manager's entry, and putting it back afterwards would bump
    /// the change count its own clear-after-90-seconds timer watches, leaving
    /// the password on the clipboard indefinitely.
    static func beforeTyping(previous: [Item], text: String, enabled: Bool) -> Step {
        let guarded = previous.contains { item in
            item.contains { $0.type == transientType || $0.type == concealedType }
        }
        return enabled && !guarded ? .write([transcriptItem(text)]) : .leave
    }

    /// After typing. Typed: hand back what the person had, every item and
    /// type — unless something else wrote to the board since, which is newer
    /// than both. Not typed: the transcript has to be on the clipboard,
    /// whatever the preference says, or it is lost.
    static func afterTyping(
        typed: Bool, previous: [Item], text: String, copied: Bool, untouched: Bool
    ) -> Step {
        if copied && untouched { return typed ? .write(previous) : .leave }
        return typed ? .leave : .write([transcriptItem(text)])
    }

    /// Every type of every item now on `board`.
    ///
    /// ponytail: reads every type eagerly, which makes an app that promised
    /// many lazy formats (Office) render them all once per take; skip the
    /// safety copy above a size if that ever shows up as a stall.
    @MainActor
    static func contents(of board: NSPasteboard) -> [Item] {
        (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { Entry(type: type, data: $0) } }
        }
    }

    @MainActor
    @discardableResult
    static func write(_ items: [Item], to board: NSPasteboard) -> Bool {
        board.clearContents()
        guard !items.isEmpty else { return true }
        return board.writeObjects(items.map { entries in
            let item = NSPasteboardItem()
            for entry in entries { item.setData(entry.data, forType: entry.type) }
            return item
        })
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

    static func clear() throws {
        let url = fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
