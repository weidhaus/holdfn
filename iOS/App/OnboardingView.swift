import AVFoundation
import SwiftUI

/// Onboarding (§5.6), until the microphone has been asked for: the mark
/// large once, then what HoldFn needs and, with the consent step on
/// (`Ask.isEnabled`), the one rule about other people.
/// The Speech step waits for S-1: it is shown only if `SpeechTranscriber`
/// turns out to need speech-recognition authorization.
struct OnboardingView: View {
    @Environment(Engine.self) private var engine
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    let done: () -> Void
    @State private var permission = AVAudioApplication.shared.recordPermission
    @AppStorage(Prefs.language) private var language = Language.preferred
    /// A download that ended without the model: most likely no connection.
    @State private var downloadEnded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: Studio.Space.m) {
                        AppIconImage(size: 88)
                        VStack(spacing: Studio.Space.xs) {
                            Text("HoldFn").font(.title2.weight(.semibold)).foregroundStyle(Studio.textPrimary)
                            Text("Speak. Continue.").foregroundStyle(Studio.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Color.clear)

                Section {
                    step("mic", "Microphone", permission == .denied ? "Not allowed" : "To record you.") { microphone }
                    step("arrow.down.circle", "Speech model", modelDetail) { model }
                    // Only with the consent step (§4).
                    if Ask.isEnabled {
                        step("person.2", "Other people", "Recording other people? Use Conversation and ask first.") { EmptyView() }
                    }
                }

                Section {
                    Button("Continue", action: done)
                        .fontWeight(.semibold)
                        .disabled(permission == .undetermined)
                } footer: {
                    Text("HoldFn downloads its speech model once. Your recordings and transcripts stay on this iPhone, unless you choose Claude or ChatGPT for summaries, and recordings are included in its backups.")
                        .foregroundStyle(Studio.textSecondary)
                }
            }
            .navigationTitle("Welcome")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: engine.parakeet) { old, new in
                if old != nil, old != .notDownloaded, new == .notDownloaded { downloadEnded = true }
            }
        }
    }

    /// Allow asks the system; once answered, the answer.
    @ViewBuilder private var microphone: some View {
        switch permission {
        case .undetermined:
            Button("Allow") {
                Task { permission = await AVAudioApplication.requestRecordPermission() ? .granted : .denied }
            }
        case .denied:
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
        default:
            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Allowed")
        }
    }

    /// Parakeet and Apple's model for the live preview's language (§5.6), with Parakeet's progress.
    @ViewBuilder private var model: some View {
        switch engine.parakeet {
        case .notDownloaded?:
            Button("Download") {
                engine.downloadParakeet()
                if engine.models[language] == .notDownloaded { engine.downloadModel(language) }
            }
        case .downloaded?: Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Downloaded")
        default: EmptyView()
        }
    }

    private var modelDetail: String {
        switch engine.parakeet {
        case .downloaded?: "Downloaded"
        case .downloading(let fraction)?: "Downloading… \(Format.percent(fraction))"
        case .preparing?: "Preparing…"
        case .notDownloaded? where downloadEnded: "Downloads by itself on Wi-Fi. You can record now."
        default: "About 500 MB, once. Then HoldFn works offline."
        }
    }

    /// A symbol, a title, a line of detail, and the step's button on the
    /// right; under the text at accessibility sizes, so no word breaks.
    private func step(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View {
        let button = action().buttonStyle(.borderless)
        return HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            Image(systemName: symbol)
                .foregroundStyle(Studio.textSecondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Studio.textPrimary)
                Text(detail).font(.subheadline).foregroundStyle(Studio.textSecondary)
                if typeSize.isAccessibilitySize { button.padding(.top, Studio.Space.xs) }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: Studio.Space.s)
                button
            }
        }
        .padding(.vertical, Studio.Space.xs)
    }
}
