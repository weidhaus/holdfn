import AppKit
import SwiftUI

/// One pane of the settings window (`HubWindowController`), which puts the
/// panes in its toolbar and the pane's name in its title, as Meetfacts does.
struct HubView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case dictation = "Dictation"
        case vocabulary = "Vocabulary"
        case snippets = "Snippets"
        case tones = "Tones"
        case model = "Model"
        case licence = "Licence"
        case about = "About"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .dictation: return "mic"
            case .vocabulary: return "character.book.closed"
            case .snippets: return "text.insert"
            case .tones: return "theatermasks"
            case .model: return "waveform"
            case .licence: return "key"
            case .about: return "info.circle"
            }
        }
    }

    let pane: Pane
    /// nil when holdfn is running as a bare command rather than as the daemon.
    /// The dictation and model panes then say so instead of offering controls
    /// that would write a setting nothing is listening to.
    let menuBar: MenuBarController?
    @Bindable var navigation: HubNavigation
    /// The pane's own height, measured: the window is as tall as the pane
    /// in front (`SettingsTabs.fit`), rather than every pane being as tall
    /// as the longest one.
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.Space.xl) {
                // The licence pane says it beside the licence.
                if pane != .licence { RestartForPro() }
                switch pane {
                case .general:
                    GeneralPane(appearance: $navigation.appearance) { navigation.themeGeneration += 1 }
                case .dictation: DictationPane(menuBar: menuBar, recording: $navigation.recordingKey)
                case .vocabulary: VocabularyPane()
                case .snippets: SnippetsPane()
                case .tones: TonesPane()
                case .model: ModelPane(menuBar: menuBar)
                case .licence: LicencePane()
                case .about: AboutPane()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Studio.Space.xl)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        // A pane cut off by the screen shows its scroller as it opens, so
        // what is below the edge is seen to be there.
        .scrollIndicatorsFlash(onAppear: true)
        // Made again, at the top, when an open finds what the pane reads as
        // it is made has changed (`HubNavigation.open`).
        .id(navigation.opened)
        .frame(width: Self.width, height: Self.height(for: contentHeight, screen: navigation.screen))
        // Meetfacts' page: the surface, with the cards raised on it.
        .background(Studio.surface)
        .tint(Studio.accentInk)
        .preferredColorScheme(navigation.appearance.colorScheme)
        .id(navigation.themeGeneration)
    }

    /// Meetfacts' width, so the two settings windows are the same.
    static let width: CGFloat = 600

    /// The pane's height, up to what fits on the window's screen (`screen`,
    /// its visible height) under the title and toolbar; a taller pane
    /// scrolls. Not measured yet, 560, so the window never opens as a sliver.
    static func height(for content: CGFloat, screen: CGFloat?) -> CGFloat {
        guard content > 0 else { return 560 }
        return min(content, max(400, (screen ?? 900) - 140)).rounded(.up)
    }
}

/// What the panes are made from, shared by all six. The window keeps its
/// panes for its life, and opening it again builds them again only when what
/// they read as they are made has changed: rebuilt, every open after the
/// first cost 64 ms, most of it General's.
@MainActor
@Observable
final class HubNavigation {
    /// Bumped when an open builds the panes again (`HubView`).
    private(set) var opened = 0
    /// The Dictation pane is waiting for a key; the window closing lets it go.
    var recordingKey = false
    /// Light, dark or the system's, as General sets it. The window and every
    /// pane follow it.
    var appearance = AppearanceMode.named(Config.string("appearance"))
    /// The visible height of the screen the window is on, which caps a pane's.
    var screen: CGFloat?
    /// Bumped when the theme changes. Studio's colours are static lookups
    /// rather than observable state, so nothing else would tell SwiftUI that
    /// every accent in the window is now a different colour.
    var themeGeneration = 0
    @ObservationIgnored private var builtFrom: Inputs?
    /// What the panes are made from now; fixed in `selftest`, which must not
    /// read the keychain.
    @ObservationIgnored private let current: @MainActor () -> Inputs

    init(inputs current: @escaping @MainActor () -> Inputs = { .current() }) {
        self.current = current
    }

    /// What the panes read as they are made that can change with the window
    /// closed: the menu's switches and hand edits write the settings file,
    /// `holdfn install` the login item, a trial ends.
    /// ponytail: a list kept by hand. A pane that comes to read something
    /// else as it is made must add it here, or it reopens as it was left.
    struct Inputs: Equatable {
        var settings: Date?
        var vocabulary: Date?
        var loginItem: Bool
        var pro: Bool
        var voiceOver: Bool

        static func current() -> Inputs {
            func modified(_ url: URL) -> Date? {
                (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            }
            return Inputs(
                settings: modified(Config.path), vocabulary: modified(VocabularyCorrector.resolvedURL),
                loginItem: LoginItem.isEnabled, pro: LicenceStore.allowsPro,
                voiceOver: NSWorkspace.shared.isVoiceOverEnabled)
        }
    }

    /// `pane` opened, by a link or from the toolbar: the panes built again
    /// when what they are made from changed since the last open, as they
    /// were left otherwise. Model and Licence ask oMLX, the keychain and
    /// Polar as they are made, and are always made again. A key being
    /// recorded is let go by the Dictation pane as it is replaced
    /// (`onDisappear`), or by the window closing.
    func open(_ pane: HubView.Pane) {
        let inputs = current()
        if inputs != builtFrom || pane == .model || pane == .licence { opened += 1 }
        // Hand-edited in the file since the window last opened.
        if inputs.settings != builtFrom?.settings { appearance = AppearanceMode.named(Config.string("appearance")) }
        builtFrom = inputs
    }
}

/// The first sentence of About's privacy paragraph, kept only where it is
/// true: an oMLX server on another machine is sent the audio of every take
/// its models transcribe, and is named.
enum PrivacyLine {
    static func text(omlxHost: URL?) -> String {
        guard let host = omlxHost?.host(), !OMLX.isLoopback(host) else {
            return "Dictation and audio stay on this Mac unless you use an oMLX server on another machine."
        }
        return "Audio stays on this Mac, except with oMLX models, which send it to \(host)."
    }
}

/// An explanation of the control above it, at that control's words: under a
/// checkbox or radio button indented to its label, after a field or a button
/// flush with its edge (`indented: false`).
@ViewBuilder
func hubNote(_ text: String, indented: Bool = true) -> some View {
    Text(text)
        .font(.system(size: 12))
        .foregroundStyle(Studio.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, indented ? 20 : 0)
        .padding(.bottom, Studio.Space.xs)
}

/// A labelled block, so every pane has the same rhythm.
struct HubSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Studio.textSecondary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Studio.Space.s) {
                content
                if let note {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Studio.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioCard()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Light, dark, or whatever the system is doing. Duplicated from meetfacts for the
/// same reason Studio is.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static func named(_ raw: String?) -> AppearanceMode {
        guard let raw, let found = AppearanceMode(rawValue: raw) else { return .system }
        return found
    }
}
