import SwiftUI

/// Placeholder for a screen a later stage builds (onboarding, Capture,
/// Record a Conversation, Recording, Settings): its title and the fixture it
/// was launched with, so the launch arguments can be checked end to end.
/// Delete it once every screen exists.
struct StubView: View {
    let title: String
    var sheet = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let content = ContentUnavailableView(title, systemImage: "hammer",
                                             description: Text("Not built yet · fixture \(Launch.fixture?.rawValue ?? "none")"))
        if sheet {
            NavigationStack {
                content
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        } else {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
    }
}
