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
    @State private var pairing = false

    var body: some View {
        NavigationStack {
            StudioScroll {
                VStack(spacing: Studio.Space.m) {
                    AppIconImage(size: 88)
                    VStack(spacing: Studio.Space.xs) {
                        Text("HoldFn").font(.title.weight(.bold)).foregroundStyle(Studio.textPrimary)
                        Text("Speak. Continue.").foregroundStyle(Studio.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Studio.Space.l)
                .accessibilityElement(children: .combine)

                StudioSection {
                    step("mic", "Microphone", permission == .denied ? "Not allowed" : "To record you.") { microphone }
                    step("arrow.down.circle", "Speech model", modelDetail) { model }
                    // Optional (HoldFn Link): the Mac can transcribe instead, and the download can wait.
                    step("laptopcomputer", "Your Mac", MacLinkStore.shared.pairings.first.map { "Paired with \($0.name)." }
                         ?? "Optional. It can transcribe for you.") { mac }
                    // Only with the consent step (§4).
                    if Ask.isEnabled {
                        step("person.2", "Other people", "Recording other people? Use Conversation and ask first.") { EmptyView() }
                    }
                }

                Button(action: done) {
                    Text("Continue").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(permission == .undetermined)
                .info("Your recordings and transcripts stay on this iPhone, unless you pair your Mac or choose Claude or ChatGPT for summaries. Recordings are included in its backups.")
            }
            .sheet(isPresented: $pairing) { PairSheet() }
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

    @ViewBuilder private var mac: some View {
        if MacLinkStore.shared.pairings.isEmpty {
            Button("Pair") { pairing = true }
        } else {
            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Paired")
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
                .foregroundStyle(Studio.accentInk)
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
