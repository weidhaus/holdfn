import SwiftUI

/// Recordings, the root (§5.2). Empty until the store lands: it shows the
/// system's empty state, the search and the capture bar.
struct LibraryView: View {
    @Binding var sheet: Sheet?
    @State private var search = ""

    var body: some View {
        List {}
            .overlay {
                ContentUnavailableView("No Recordings", systemImage: "mic",
                                       description: Text("Tap the record button, or touch and hold it to record while you hold."))
            }
            .navigationTitle("Recordings")
            .searchable(text: $search, placement: .navigationBarDrawer, prompt: "Search recordings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { sheet = .settings }
                }
            }
            .safeAreaInset(edge: .bottom) { CaptureBar(sheet: $sheet) }
    }
}

/// The language menu, the record button and Conversation, over the list, all
/// glass, never glass-prominent (§5.1, §5.3). The thumb doesn't move: Stop
/// takes the record button's place.
struct CaptureBar: View {
    @Binding var sheet: Sheet?
    @AppStorage(Prefs.language) private var language = Language.preferred

    var body: some View {
        HStack {
            Menu {
                Picker("Language", selection: $language) {
                    ForEach(Language.allCases) { Text($0.name).tag($0) }
                }
            } label: {
                Label(language.name, systemImage: "chevron.up.chevron.down").labelStyle(TrailingIcon())
            }
            .buttonStyle(.glass)
            .frame(maxWidth: .infinity, alignment: .leading)

            RecordButton { sheet = .capture }

            Button { sheet = .consent } label: {
                // A 402 pt iPhone leaves each side about 140 pt beside the centred
                // button: without room, the symbol drops first, then the word.
                ViewThatFits(in: .horizontal) {
                    Label("Conversation", systemImage: "person.2")
                    Text("Conversation")
                    Image(systemName: "person.2")
                }
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Conversation")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, Studio.Space.l)
        .padding(.bottom, Studio.Space.s)
    }
}

/// HoldFn's key, on glass: a 72 pt circle, a 26 pt `recordingInk` dot at rest.
/// Stub: a tap opens the Capture sheet; touch and hold comes with the recorder.
struct RecordButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Studio.recordingInk)
                .frame(width: 26, height: 26)
                .frame(width: 56, height: 56)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Record")
    }
}

/// The title, then the symbol: "Deutsch ⌃⌄", as a menu's value reads.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Studio.Space.xs) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
