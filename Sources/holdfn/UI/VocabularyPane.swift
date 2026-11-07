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
    @State private var text = ""
    @State private var loaded = false
    /// The file as last read or written. Unsaved is a difference from it, not
    /// an edit event — `onChange` fired for the load itself.
    @State private var savedText = ""
    @State private var failure: String?

    private var saved: Bool { text == savedText }

    private var url: URL { VocabularyCorrector.resolvedURL }

    /// What the corrector would actually load, which is not the same as the
    /// number of lines: comments and blanks do not count, and a term with
    /// aliases is still one term.
    private var termCount: Int {
        VocabularyCache.modified(url).flatMap { VocabularyCache.corrector(url, modified: $0) }?.count ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if LicenceStore.allowsPro {
                editor
            } else {
                HubSection(title: "Vocabulary") {
                    ProLocked(
                        feature: .vocabulary,
                        note: "Takes are still transcribed and still typed — names and jargon just come out as the model heard them.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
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
                .background(Studio.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Studio.controlBorder, lineWidth: 1))

            HStack(spacing: Studio.Space.s) {
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(saved)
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
                    Text(saved ? status : "Unsaved")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                }
            }
            // The next take, not this one: the corrector is built when a take
            // starts, so saying "applies immediately" would be a small lie.
            hubNote("Takes started after saving use the new list.")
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

    private func load() {
        guard !loaded else { return }
        text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        savedText = text
        loaded = true
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
            // Parsed now, so the next take's key-down finds it parsed.
            VocabularyCache.prepare(url)
            savedText = text
            failure = nil
        } catch {
            failure = "\(error.localizedDescription)"
        }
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

    @MainActor
    private static func add(_ selection: String) -> String {
        let url = VocabularyCorrector.resolvedURL
        let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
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
