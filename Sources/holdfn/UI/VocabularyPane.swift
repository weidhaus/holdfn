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
        VocabularyCorrector(url: url)?.count ?? 0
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
    }

    private var editor: some View {
        HubSection(
            title: "Terms",
            note: "One per line. \"Canton\" fixes canton and Kanton. \"Canton: cantone, kantons\" adds spellings the model reaches for instead. Lines starting with # are notes to yourself."
        ) {
            TextEditor(text: $text)
                .font(.system(size: 12).monospaced())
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
            savedText = text
            failure = nil
        } catch {
            failure = "\(error.localizedDescription)"
        }
    }
}
