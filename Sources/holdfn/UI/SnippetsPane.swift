import SwiftUI

/// Phrases you say and the text HoldFn types for them. A row each, saved as
/// you type: a snippet is two short fields, and a text file would make an
/// address with a colon in it (a URL) one more rule to learn.
struct SnippetsPane: View {
    /// The file and Pro as HoldFn has them; a scratch file in `selftest`.
    let url: URL
    let pro: Bool

    init(url: URL = Snippets.defaultURL, pro: Bool = LicenceStore.allowsPro) {
        self.url = url
        self.pro = pro
    }

    @State private var snippets: [Snippet] = []
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if pro {
                editor
            } else {
                HubSection(title: "Snippets") {
                    ProLocked(feature: .snippets)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
    }

    private var editor: some View {
        HubSection(
            title: "Snippets",
            help: "Say the phrase anywhere in a take and HoldFn types the text instead. Pick a phrase you wouldn’t say for anything else. Case and punctuation don’t matter. Snippets stay on this Mac."
        ) {
            ForEach($snippets) { $snippet in
                HStack(spacing: Studio.Space.s) {
                    TextField("When I say", text: $snippet.trigger, prompt: Text("my email"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .accessibilityLabel("When I say")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11))
                        .foregroundStyle(Studio.textSecondary)
                        .accessibilityHidden(true)
                    TextField("Type", text: $snippet.text, prompt: Text("you@example.com"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Type")
                    Button {
                        snippets.removeAll { $0.id == snippet.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this snippet")
                    .accessibilityLabel("Remove “\(snippet.trigger)”")
                }
            }
            HStack(spacing: Studio.Space.s) {
                Button {
                    snippets.append(Snippet(trigger: "", text: ""))
                } label: {
                    Label("Add Snippet", systemImage: "plus")
                }
                Spacer(minLength: 0)
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.errorInk)
                }
            }
        }
        .onChange(of: snippets) { _, now in save(now) }
    }

    private func load() {
        guard !loaded else { return }
        snippets = Snippets.read(url)
        loaded = true
    }

    private func save(_ now: [Snippet]) {
        guard loaded else { return }
        do {
            try Snippets.write(now, to: url)
            failure = nil
        } catch {
            failure = "Could not save: \(error.localizedDescription)"
        }
    }
}
