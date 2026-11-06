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
        return board.writeObjects([item(text, recovery: recovery)])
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
