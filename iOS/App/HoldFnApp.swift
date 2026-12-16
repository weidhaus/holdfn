import AVFoundation
import SwiftUI

@main
struct HoldFnApp: App {
    @State private var engine = Self.makeEngine()

    var body: some Scene {
        WindowGroup {
            RootView().environment(engine)
        }
    }

    /// `-HoldFnFixture <state>`: fictional recordings in their own folder, no
    /// recording and no work (§8.1). `-HoldFnSelfTest YES` (Debug): the
    /// engine's logic checks, printed, then the app exits.
    private static func makeEngine() -> Engine {
        #if DEBUG
        // A fixture engine meanwhile: the real one would start on what waits, the download too.
        if UserDefaults.standard.bool(forKey: "HoldFnSelfTest") {
            SelfTest.runAndExit()
            return .fixture(.empty)
        }
        #endif
        if let fixture = Launch.fixture { return .fixture(fixture) }
        // The one intents act on: an intent may have made it before the app's first scene.
        return .shared
    }
}

/// What HoldFn shows over the Library (§5.1). Capture follows the engine:
/// it is up whenever there is a take to show, except while the record button
/// is held, and for Microphone not allowed, which is an alert.
enum Sheet: String, Identifiable {
    case capture, consent, settings
    var id: String { rawValue }
}

/// One NavigationStack: the Library at the root, a Recording pushed over it,
/// Capture, Record a Conversation and Settings as sheets (§5.1). Onboarding
/// until the microphone has been asked for (§5.6).
struct RootView: View {
    @Environment(Engine.self) private var engine
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Prefs.appearance) private var appearance = AppearanceMode.system
    @AppStorage(Prefs.language) private var language = Language.preferred
    @State private var sheet = Launch.sheet
    @State private var path: [Recording.ID] = []
    @State private var holding = Launch.screen == .hold
    /// A pairing code just opened HoldFn.
    @State private var paired: MacLink.Pairing?
    @State private var onboarding = Launch.fixture == .onboarding
        || (Launch.fixture == nil && AVAudioApplication.shared.recordPermission == .undetermined)

    var body: some View {
        Group {
            if onboarding {
                OnboardingView { onboarding = false }
            } else {
                NavigationStack(path: $path) {
                    LibraryView(sheet: $sheet, holding: $holding, open: open)
                        .navigationDestination(for: Recording.ID.self) { RecordingView(id: $0) }
                }
            }
        }
        // Ocean ink: links, toolbar buttons, picker values. Fills stay the system's.
        .tint(Studio.accentInk)
        .sheet(item: presented) { sheet in
            Group {
                switch sheet {
                case .capture:
                    CaptureView(close: close) { self.sheet = .consent }
                        .presentationDetents([.large])
                        // No swipe-down while recording: Stop is the way out.
                        .interactiveDismissDisabled(engine.capture?.isLive == true)
                case .consent: ConsentSheet(language: language, close: close)
                case .settings: SettingsView()
                }
            }
            .tint(Studio.accentInk)
        }
        .modifier(MicrophoneAlert(enabled: sheet != .consent))
        // §5.9: .start with the first buffer, not at the tap; .stop once the file is
        // closed; .error for Can't start, an interruption, the low-space stop, no microphone.
        .sensoryFeedback(trigger: engine.capture?.phase) { old, new in
            switch (old, new) {
            case (.starting?, .recording?): .start
            case (.starting?, nil), (.recording?, nil), (_, .stopped(.limit, _)?): .stop
            case (_, .stopped?), (_, .cantStart?), (_, .micDenied?): .error
            default: nil
            }
        }
        .onAppear {
            appearance.apply()
            WidgetGallery.renderIfRequested()
        }
        // -HoldFnScreen recording: the newest recording, in its fixture's state; real
        // recordings arrive with the first refresh.
        .onChange(of: engine.recordings.first?.id, initial: true) {
            if Launch.screen == .recording, path.isEmpty, let newest = engine.recordings.first,
               engine.status(of: newest) != .recording {
                path = [newest.id]
            }
        }
        .onChange(of: appearance) { appearance.apply() }
        // Recover, import, rebuild from the folders, finish what is left (§7):
        // at launch, then at every return to the foreground.
        .task { await engine.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await engine.refresh() } }
        }
        // Open in HoldFn (§6.5), also the URL a cold launch brings; a Mac's
        // pairing code scanned with the Camera app (HoldFn Link).
        .onOpenURL { url in
            let all = MacLink.Pairing.all(text: url.absoluteString)
            if let first = all.first {
                all.forEach { MacLinkStore.shared.pair($0) }
                paired = all.first { $0.app == .meetfacts } ?? first
            } else {
                Task { await engine.open(url) }
            }
        }
        .alert("Paired with \(paired?.name ?? "your Mac")", isPresented: Binding { paired != nil } set: { if !$0 { paired = nil } }) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(paired?.app == .meetfacts ? "Meetfacts on it transcribes and summarises for this iPhone whenever it can be reached."
                                           : "HoldFn on it transcribes for this iPhone whenever it can be reached.")
        }
        .alert("HoldFn couldn't open \(engine.couldNotOpen.map { "“\($0.name)”" }.formatted())",
               isPresented: Binding { !engine.couldNotOpen.isEmpty } set: { if !$0 { engine.dismissCouldNotOpen() } }) {
            Button("OK", role: .cancel) {}
        } message: {
            // Why, not only that: a share that fails on a device is reported
            // from the device, and Settings keeps the same line (WEI-378).
            Text((Set(engine.couldNotOpen.map(\.reason)).sorted()
                    + [engine.couldNotOpen.count == 1 ? "It's still where it was." : "They're still where they were."])
                 .joined(separator: "\n"))
        }
    }

    /// The sheet that is up: the consent sheet hosts its own capture, so the
    /// conversation never changes sheets between Everyone Agreed and Stop.
    private var presented: Binding<Sheet?> {
        Binding {
            if sheet == .consent { return .consent }
            if let capture = engine.capture, capture.phase != .micDenied, !holding { return .capture }
            return sheet
        } set: { new in
            if new == nil, engine.capture?.isLive == false { engine.dismissCapture() }
            sheet = new
        }
    }

    /// Stop and Done open the recording (§5.3); Close and Cancel open nothing.
    private func close(_ id: Recording.ID?) {
        sheet = nil
        if let id { open(id) }
    }

    private func open(_ id: Recording.ID) {
        path = [id]
    }
}

/// Launch arguments for screenshots and UI work (§8.1), read by UserDefaults
/// from the argument domain, so nobody has to tap the simulator:
///
///     -HoldFnFixture <state>                    fictional data in one state of §5.3 or §5.7
///     -HoldFnScreen recording|consent|settings  opens that screen over the Library
///     -HoldFnScreen hold                        the record button held (with a §5.3 fixture)
///     -HoldFnScreen lab                         Settings › Call Lab (lab builds only)
///     -HoldFnScreen acknowledgements            Settings › About › Acknowledgements
///     -HoldFnScreen mac|pair                    Settings › Your Mac, its pairing sheet
///     -HoldFnTab summary|transcript             the Recording screen's tab
///     -HoldFnSearch <terms>                     the Library searching
///     -appearance light|dark|system             Settings › Appearance itself
///     -HoldFnRenderWidgets YES                  Debug: WidgetGallery's PNGs
enum Launch {
    static let fixture = UserDefaults.standard.string(forKey: "HoldFnFixture").flatMap(Fixture.init)
    static let screen = UserDefaults.standard.string(forKey: "HoldFnScreen").flatMap(Screen.init)

    enum Screen: String {
        /// `hold`: the record button held, its panel over the Library (with a §5.3 fixture).
        case recording, consent, settings, hold
        /// Settings › Call Lab, in builds with CALL_LAB.
        case lab
        /// Settings › About › Acknowledgements.
        case acknowledgements
        /// Settings › Your Mac; `pair`: its pairing sheet over it.
        case mac, pair
        /// Settings › Summaries; Settings › Storage.
        case summaries, storage
    }

    /// §5.3's states open the Capture sheet by themselves, from the engine's capture.
    static var sheet: Sheet? {
        switch screen {
        // With the consent step off (`Ask.isEnabled`), the conversation fixture
        // shows the Capture sheet, as the Conversation button does.
        case .consent: (Ask.isEnabled || fixture != .recording) ? .consent : nil
        case .settings, .lab, .acknowledgements, .mac, .pair, .summaries, .storage: .settings
        case .recording, .hold, nil: nil
        }
    }
}

/// One argument per row of §5.3's and §5.7's state tables, named after the
/// row, plus the Library empty and full and onboarding (§8.1).
enum Fixture: String, CaseIterable {
    // §5.3 Capture
    case starting, cantStart, recording, noLivePreview, stoppedByCall, stoppedByOtherApp, noInput, lowSpace, spaceStop, limit
    case micDenied
    // §5.7 States: the Library row's state line; with `-HoldFnScreen recording`, the Recording screen
    case saving, waitingForModel, waitingForWiFi, waitingToTranscribe, transcribing, separatingSpeakers, summarising, ready, noSpeech
    case transcribeFailed, noAI
    case summaryFailed, recovered, recentlyDeleted
    /// A conversation whose speakers were skipped (D15), with Separate Speakers.
    case speakersSkipped
    /// Summary engines (D18, D19): no key for Claude; the summary model downloading (`-HoldFnScreen settings`
    /// for its row); Claude offline; Couldn't summarise by Claude; the one-time alert (`-HoldFnScreen settings`).
    case noKey, summaryModelDownloading, waitingToSummarise, keyRejected, cloudRateLimited, cloudDeclined, cloudConfirm
    case empty, library, onboarding
    /// Your Mac (HoldFn Link): a paired Meetfacts; a recording it is transcribing;
    /// a meeting synced from it (text only, the audio stays on the Mac).
    case macPaired, macTranscribing, macSynced
}
