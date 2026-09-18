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
    /// A log of everything ever dictated is not something parrot should create
    /// behind your back.
    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/parrot/last-transcript.txt")
    }

    /// Put the transcript on the clipboard. This is the primary recovery path:
    /// if injection lands somewhere wrong, ⌘V puts it right.
    @MainActor
    static func copyToClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// Persist the transcript so `parrot last` can reach it from another
    /// process. Written 0600 — it is the most sensitive thing parrot handles.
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
