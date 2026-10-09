import SwiftUI

@main
struct HoldFnApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// UserDefaults keys of Settings (§5.5).
enum Prefs {
    static let appearance = "appearance"
    static let language = "language"
}

/// What HoldFn shows over the Library (§5.1).
enum Sheet: String, Identifiable {
    case capture, consent, settings
    var id: String { rawValue }
}

/// One NavigationStack: the Library at the root, a Recording pushed over it,
/// Capture, Record a Conversation and Settings as sheets (§5.1).
struct RootView: View {
    @AppStorage(Prefs.appearance) private var appearance = AppearanceMode.system
    @State private var sheet = Launch.sheet
    @State private var showsRecording = Launch.screen == .recording

    var body: some View {
        Group {
            if Launch.fixture == .onboarding {
                StubView(title: "Welcome")
            } else {
                NavigationStack {
                    LibraryView(sheet: $sheet)
                        .navigationDestination(isPresented: $showsRecording) { StubView(title: "Recording") }
                }
            }
        }
        // Ocean ink: links, toolbar buttons, picker values. Fills stay the system's.
        .tint(Studio.accentInk)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .capture: StubView(title: "Recording", sheet: true)
            case .consent: StubView(title: "Record a Conversation", sheet: true)
            case .settings: StubView(title: "Settings", sheet: true)
            }
        }
        .onAppear {
            appearance.apply()
            WidgetGallery.renderIfRequested()
        }
        .onChange(of: appearance) { appearance.apply() }
    }
}

/// Launch arguments for screenshots and UI work (§8.1), read by UserDefaults
/// from the argument domain, so nobody has to tap the simulator:
///
///     -HoldFnFixture <state>                    fictional data in one state of §5.3 or §5.7
///     -HoldFnScreen recording|consent|settings  opens that screen over the Library
///     -appearance light|dark|system             Settings › Appearance itself
///     -HoldFnRenderWidgets YES                  Debug: WidgetGallery's PNGs
enum Launch {
    static let fixture = UserDefaults.standard.string(forKey: "HoldFnFixture").flatMap(Fixture.init)
    static let screen = UserDefaults.standard.string(forKey: "HoldFnScreen").flatMap(Screen.init)

    enum Screen: String {
        case recording, consent, settings
    }

    /// The Capture sheet opens by itself for §5.3's states, as it would after a tap.
    static var sheet: Sheet? {
        switch screen {
        case .consent: .consent
        case .settings: .settings
        case .recording, nil: fixture?.isCapture == true ? .capture : nil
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
    case saving, waitingForModel, waitingToTranscribe, transcribing, summarising, ready, noSpeech, transcribeFailed, noAI
    case summaryFailed, recovered, recentlyDeleted
    case empty, library, onboarding

    /// The Capture sheet's states. Microphone not allowed is an alert, not a sheet.
    var isCapture: Bool {
        switch self {
        case .starting, .cantStart, .recording, .noLivePreview, .stoppedByCall, .stoppedByOtherApp, .noInput, .lowSpace,
             .spaceStop, .limit: true
        default: false
        }
    }
}
