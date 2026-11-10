import AppKit
import SwiftUI

/// The dictionary of names, jargon and spellings HoldFn corrects to.
///
/// A text editor rather than a table of rows, because the file is a text file
/// and someone who already keeps one by hand should recognise what they are
/// looking at. The format is two lines of explanation; a form would be more
/// clicks to express the same thing and would fight anyone editing the file
/// in their own editor.
struct VocabularyPane: View {
    /// The file and Pro as HoldFn has them; a scratch file in `selftest`.
    let url: URL
    let pro: Bool

    init(url: URL = VocabularyCorrector.resolvedURL, pro: Bool = LicenceStore.allowsPro) {
        self.url = url
        self.pro = pro
    }

    @State private var text = ""
    @State private var loaded = false
    /// The file as last read or written. Unsaved is a difference from it, not
    /// an edit event — `onChange` fired for the load itself.
    @State private var savedText = ""
    /// The file as read, to tell an edit made elsewhere since (`VocabularyText.save`).
    @State private var read: VocabularyText.Read?
    @State private var failure: String?
    /// The last Save took in changes made to the file elsewhere.
    @State private var merged = false

    private var saved: Bool { text == savedText }

    /// What the corrector would actually load, which is not the same as the
    /// number of lines: comments and blanks do not count, and a term with
    /// aliases is still one term.
    private var termCount: Int {
        VocabularyCache.modified(url).flatMap { VocabularyCache.corrector(url, modified: $0) }?.count ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if pro {
                editor
            } else {
                // Named as the Pro pane's section is: the pane's title says Vocabulary.
                HubSection(title: "Terms") {
                    ProLocked(
                        feature: .vocabulary,
                        note: "Takes are still transcribed and still typed — names and jargon just come out as the model heard them.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
        // Another pane, the panes made again, or the window closing: an edit
        // not saved yet is saved, as Rephrase's words are.
        .onDisappear(perform: keep)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { closing in
            if (closing.object as? NSWindow)?.contentViewController is SettingsTabs { keep() }
        }
        // Added from the menu while the pane is open: shown, unless there
        // are edits here the reload would throw away.
        .onReceive(NotificationCenter.default.publisher(for: .vocabularyFileChanged)) { _ in
            if saved { loaded = false; load() }
        }
    }

    private var editor: some View {
        HubSection(
            title: "Terms",
            note: "One per line, a word or a few. \"Weidhaus\" fixes weidhaus and Weithaus. \"Weidhaus: Wide House, Vidhaus\" adds spellings the model reaches for instead. Lines starting with # are notes to yourself."
        ) {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { starter }
            TextEditor(text: $text)
                .font(.system(size: 12).monospaced())
                .accessibilityLabel("Terms")
                .frame(minHeight: 220)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Studio.surface, in: RoundedRectangle(cornerRadius: Studio.Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Studio.Radius.control).stroke(Studio.controlBorder, lineWidth: 1))

            HStack(spacing: Studio.Space.s) {
                Button { save() } label: { Text("Save").onAccentLabel() }
                    .buttonStyle(.borderedProminent)
                    .disabled(saved || read == nil)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .disabled(!FileManager.default.fileExists(atPath: url.path))
                Spacer(minLength: 0)
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.errorInk)
                } else {
                    Text(saved ? (merged ? "Saved, with the changes made elsewhere" : status) : "Unsaved")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                }
            }
            // The next take, not this one: the corrector is built when a take
            // starts, so saying "applies immediately" would be a small lie.
            hubNote("Takes started after saving use the new list.", indented: false)
        }
    }

    /// An empty list says where to begin, rather than being a blank box.
    private var starter: some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Image(systemName: "lightbulb")
                .foregroundStyle(Studio.accentInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Start with the words HoldFn gets wrong")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text("Your own name and the names of people you write to, products and places, the jargon of your work. One per line, like this:")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Weidhaus\nMeetfacts: meet facts, meat facts")
                    .font(.system(size: 12).monospaced())
                    .foregroundStyle(Studio.textPrimary)
                    .padding(.vertical, 2)
                Text("Or select a word in any app and choose Add Selection to Vocabulary from the HoldFn menu.")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, Studio.Space.xs)
    }

    private var status: String {
        let count = termCount
        return count == 1 ? "1 term" : "\(count) terms"
    }

    /// A file that does not read is not shown as empty: saving that would
    /// write every term in it away. Save stays off until it reads.
    private func load() {
        guard !loaded else { return }
        loaded = true
        merged = false
        do {
            let file = try VocabularyText.read(url)
            read = file
            text = file.text
            savedText = file.text
            failure = nil
        } catch {
            read = nil
            failure = VocabularyText.unreadable
        }
    }

    private func keep() {
        if !saved, read != nil { save() }
    }

    private func save() {
        guard let read else { return }
        do {
            let written = try VocabularyText.save(text, editedFrom: read, to: url)
            // Parsed now, so the next take's key-down finds it parsed.
            VocabularyCache.prepare(url)
            merged = written.text != text
            text = written.text
            savedText = written.text
            self.read = written
            failure = nil
        } catch {
            failure = "\(error.localizedDescription)"
        }
    }
}

/// The vocabulary file, read whatever it was saved as and written back as
/// UTF-8, without losing what was written to it from elsewhere.
enum VocabularyText {
    struct Read: Equatable {
        let text: String
        /// nil when there is no file yet.
        let modified: Date?
    }

    static let unreadable = "HoldFn can't read vocabulary.txt, so it changes nothing in it. Open it in TextEdit and save it as plain text (UTF-8)."

    struct Unreadable: LocalizedError {
        var errorDescription: String? { VocabularyText.unreadable }
    }

    /// The text and its modification date; empty when there is no file.
    /// Throws when it is there and does not read.
    static func read(_ url: URL) throws -> Read {
        let modified = VocabularyCache.modified(url)
        guard FileManager.default.fileExists(atPath: url.path) else { return Read(text: "", modified: nil) }
        guard let text = decode(try Data(contentsOf: url)) else { throw Unreadable() }
        return Read(text: text, modified: modified)
    }

    /// UTF-8; then UTF-16 by its byte-order mark; then Windows Latin 1,
    /// which reads Latin-1 as well. Nothing else is guessed: macOS's guess
    /// read Mac Roman as Chinese, and that was written back as UTF-8. Nor
    /// is Windows Latin 1 taken where Mac Roman is likelier: its letters
    /// at 0x80–0x9F (Š š Ž ž Œ œ Ÿ ƒ) are where Mac Roman keeps ä ö ü é
    /// å, and "Müller" read "MŸller". A control character is no text.
    /// Pure.
    ///
    /// ponytail: Mac Roman whose only accents land on Windows Latin 1's
    /// punctuation (í ñ ó read as ’ – —) still reads; ask which it is if
    /// that is ever seen.
    static func decode(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        let macRomanLetters: Set<UInt8> = [0x83, 0x8A, 0x8C, 0x8E, 0x9A, 0x9C, 0x9E, 0x9F]
        guard !data.contains(where: { macRomanLetters.contains($0) || ($0 < 0x20 && ![0x09, 0x0A, 0x0D].contains($0)) })
        else { return nil }
        return String(data: data, encoding: .windowsCP1252)
    }

    /// Write `text`, edited from `base`. When the file changed since `base`
    /// was read — Add Selection, or another editor — what is there now is
    /// kept, with this edit's lines added and removed (`merge`). Throws,
    /// writing nothing, when what is there does not read. Returns what was
    /// written.
    ///
    /// ponytail: a change landing between the read here and the write is
    /// lost; a lock across processes if that is ever seen.
    static func save(_ text: String, editedFrom base: Read, to url: URL) throws -> Read {
        let now = try read(url)
        let out = now.modified == base.modified ? text : merge(base: base.text, mine: text, theirs: now.text)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(out.utf8).write(to: url, options: .atomic)
        return Read(text: out, modified: VocabularyCache.modified(url))
    }

    /// `theirs`, without the lines `mine` removed from `base` and with the
    /// lines it added, after them. Line by line, as the file is read. Pure.
    static func merge(base: String, mine: String, theirs: String) -> String {
        func lines(_ text: String) -> [String] {
            var all = text.components(separatedBy: "\n")
            if all.last == "" { all.removeLast() }
            return all
        }
        let (was, now, there) = (lines(base), lines(mine), lines(theirs))
        let removed = Set(was).subtracting(now)
        let added = now.filter { !was.contains($0) && !there.contains($0) }
        let kept = there.filter { !removed.contains($0) } + added
        return kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
    }
}

extension Notification.Name {
    /// The vocabulary file was written from outside the pane: the menu's
    /// Add Selection to Vocabulary.
    static let vocabularyFileChanged = Notification.Name("holdfn.vocabularyFileChanged")
}

/// Add Selection to Vocabulary: one term from what is selected in the app in
/// front, appended to the file the pane edits.
enum VocabularyAddition: Equatable {
    case added(String, text: String)
    case alreadyThere(String)
    case notATerm

    /// A term is a name or a few words, not a passage. Counted as the
    /// corrector reads them, which matches a term of this many words.
    static let maxWords = 4
    static let maxLength = 48

    /// What adding `selection` to the file's `text` comes to. Pure.
    static func adding(_ selection: String, to text: String) -> VocabularyAddition {
        let term = selection.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !term.isEmpty, !term.contains(where: \.isNewline), !term.contains(":"),
            term.count <= maxLength, VocabularyCorrector.wordCount(term) <= maxWords
        else { return .notATerm }
        // A line's term is what comes before its aliases; matching ignores case,
        // as the corrector does.
        let present = text.split(whereSeparator: \.isNewline).contains { line in
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.hasPrefix("#") else { return false }
            let word = entry.split(separator: ":", maxSplits: 1).first.map(String.init) ?? entry
            return word.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(term) == .orderedSame
        }
        if present { return .alreadyThere(term) }
        let base = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
        return .added(term, text: base + term + "\n")
    }

    /// Read the selection, add it, and say what happened, for the pill.
    /// `say` runs once, now or a moment later (see below).
    @MainActor
    static func addSelection(_ say: @escaping @MainActor (String) -> Void) {
        guard AXIsProcessTrusted() else { return say("HoldFn needs Accessibility to read the selection") }
        guard let app = NSWorkspace.shared.frontmostApplication else { return say("Select a word in any app first") }
        let first = SelectedText.read(from: app)
        guard first == .unavailable else { return say(outcome(first, app: app)) }
        // A Chromium or Electron app asked for its tree just now builds it in
        // a moment: look once more then, without holding the main thread.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            say(outcome(SelectedText.read(from: app), app: app))
        }
    }

    /// What to say when a reading holds no term, by the app's name. Pure.
    static func noSelection(_ reading: SelectedText.Reading, app: String) -> String? {
        switch reading {
        case .text: return nil
        case .nothingSelected: return "Select a word in \(app) first"
        case .unavailable:
            return "\(app) doesn’t share its selection with HoldFn. Copy the word and add it in Settings › Vocabulary."
        }
    }

    @MainActor
    private static func outcome(_ reading: SelectedText.Reading, app: NSRunningApplication) -> String {
        guard case .text(let selection) = reading else {
            return noSelection(reading, app: app.localizedName ?? "This app") ?? ""
        }
        return add(selection)
    }

    /// Appended to the file as it is now, written whole and atomically.
    /// A file that does not read is left alone: as empty, the write would
    /// have been this one term.
    @MainActor
    static func add(_ selection: String, to url: URL = VocabularyCorrector.resolvedURL) -> String {
        guard let current = try? VocabularyText.read(url).text else {
            return "Could not add it: HoldFn can't read vocabulary.txt"
        }
        switch adding(selection, to: current) {
        case .notATerm:
            return "Select a name or a few words, not a passage"
        case .alreadyThere(let term):
            return "“\(term)” is already in Vocabulary"
        case .added(let term, let text):
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                return "Could not add it: \(error.localizedDescription)"
            }
            VocabularyCache.prepare(url)
            NotificationCenter.default.post(name: .vocabularyFileChanged, object: nil)
            return "Added “\(term)” to Vocabulary"
        }
    }
}
