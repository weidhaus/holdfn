import AppKit
import SwiftUI

/// One page of HoldFn's window (`HubWindowController`): the sidebar picks
/// it, and it fills the rest of the window, a wide one on a MacBook. Its
/// title is drawn at its top, as System Settings and Meetfacts' library do,
/// since the window's own title bar is hidden.
struct HubView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case home = "Home"
        case dictation = "Dictation"
        case rephrase = "Rephrase & Commands"
        case tones = "Tones"
        case translate = "Translate"
        case vocabulary = "Vocabulary"
        case snippets = "Snippets"
        case model = "Model"
        case iphone = "iPhone"
        case general = "General"
        case licence = "Licence"
        case about = "About"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .home: return "house"
            case .general: return "gearshape"
            case .dictation: return "mic"
            case .rephrase: return "wand.and.stars"
            case .vocabulary: return "character.book.closed"
            case .snippets: return "text.insert"
            case .tones: return "theatermasks"
            case .translate: return "character.bubble"
            case .model: return "waveform"
            case .iphone: return "iphone"
            case .licence: return "key"
            case .about: return "info.circle"
            }
        }

        /// The sidebar's groups, in order; Home stands above them.
        enum Group: String, CaseIterable {
            case speaking = "Speaking"
            case words = "Your Words"
            case app = "HoldFn"
        }

        var group: Group? {
            switch self {
            case .home: return nil
            case .dictation, .rephrase, .tones, .translate: return .speaking
            case .vocabulary, .snippets: return .words
            case .model, .iphone, .general, .licence, .about: return .app
            }
        }

        /// One line under the page's title and on its Home tile.
        var summary: String {
            switch self {
            case .home: return "HoldFn at a glance."
            case .dictation: return "Your key, hands-free, the microphone, each take."
            case .rephrase: return "Rewrite a take, or edit selected text by voice."
            case .tones: return "How you sound in each app: casual in chat, formal in mail."
            case .translate: return "Speak one language, write in another."
            case .vocabulary: return "Names and terms HoldFn should always spell your way."
            case .snippets: return "Say a trigger phrase, get your saved text."
            case .model: return "The speech model, on this Mac or your oMLX."
            case .iphone: return "Let HoldFn on your iPhone transcribe here."
            case .general: return "Login, theme, appearance, and the settings file."
            case .licence: return "Your plan, your licence key, and what Pro adds."
            case .about: return "Version, updates, and acknowledgements."
            }
        }

        /// A whole page that Pro unlocks: a lock beside it without Pro.
        var proOnly: Bool { self == .snippets || self == .tones || self == .translate }

        /// How wide the page's column may grow. Two-column pages and Home
        /// use a wide window's width; a list or a form reads best narrower.
        var measure: CGFloat {
            switch self {
            case .home, .dictation, .general: return 1040
            default: return HubView.width
            }
        }
    }

    let pane: Pane
    /// nil when holdfn is running as a bare command rather than as the daemon.
    /// The dictation and model panes then say so instead of offering controls
    /// that would write a setting nothing is listening to.
    let menuBar: MenuBarController?
    @Bindable var navigation: HubNavigation
    /// The page's content in place of the real one, for a snapshot that must
    /// not show the person's own words.
    var page: AnyView?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.Space.xl) {
                if pane != .home { title }
                // The licence pane says it beside the licence.
                if pane != .licence { RestartForPro() }
                if let page { page } else { content }
            }
            .frame(maxWidth: pane.measure, alignment: .leading)
            .padding(.horizontal, Studio.Space.xxl)
            .padding(.top, Studio.Space.s)
            .padding(.bottom, Studio.Space.xxl)
            // The column centred in a wide window, rather than a strip down
            // its left with the rest empty.
            .frame(maxWidth: .infinity)
        }
        .scrollIndicatorsFlash(onAppear: true)
        // Made again, at the top, when an open finds what the pane reads as
        // it is made has changed (`HubNavigation.open`).
        .id(navigation.opened)
        .frame(minWidth: Self.minWidth, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
        // Meetfacts' page: the surface, with the cards raised on it.
        .background(Studio.surface)
        .tint(Studio.accentInk)
        .preferredColorScheme(navigation.appearance.colorScheme)
        .id(navigation.themeGeneration)
    }

    /// The page itself.
    @ViewBuilder
    private var content: some View {
        switch pane {
        case .home: HomePane(status: .current(menuBar: menuBar), choose: navigation.choose, learn: menuBar?.onLearn)
        case .general:
            GeneralPane(appearance: $navigation.appearance) { navigation.themeGeneration += 1 }
        case .dictation: DictationPane(menuBar: menuBar, recording: $navigation.recordingKey)
        case .rephrase: RephrasePane(menuBar: menuBar)
        case .vocabulary: VocabularyPane()
        case .snippets: SnippetsPane()
        case .tones: TonesPane()
        case .translate: TranslatePane(menuBar: menuBar)
        case .model: ModelPane(menuBar: menuBar)
        case .iphone: IPhonePane()
        case .licence: LicencePane()
        case .about: AboutPane()
        }
    }

    /// The page's name and what it is for.
    private var title: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xs) {
            Text(pane.rawValue)
                .font(.system(size: 26, weight: .bold))
                .kerning(-0.4)
                .foregroundStyle(Studio.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(pane.summary)
                .font(.system(size: 13))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The column of a one-column page, Meetfacts' Settings width and a bit.
    static let width: CGFloat = 680
    /// The narrowest the page gets as the window shrinks.
    static let minWidth: CGFloat = 560
}

/// Two columns of sections side by side in a wide window, one under the
/// other in a narrow one. Each column keeps its own order, so what belongs
/// together stays together whichever way it is laid out.
struct HubColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @State private var wide = true

    /// Two cards of at least this width, and the gap between them.
    static var twoColumns: CGFloat { 2 * 360 + Studio.Space.xl }

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .top, spacing: Studio.Space.xl) {
                    VStack(alignment: .leading, spacing: Studio.Space.xl) { leading }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: Studio.Space.xl) { trailing }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: Studio.Space.xl) {
                    leading
                    trailing
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.twoColumns } action: { wide = $0 }
    }
}

/// What the panes are made from, shared by all of them. The window keeps its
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
    /// The page open now, which the sidebar shows as selected.
    var pane: HubView.Pane = .home
    /// Pro as the panes were last built: the sidebar's locks.
    private(set) var pro = false
    /// Opens a page, as a click in the sidebar does: Home's tiles. Set by the
    /// window.
    @ObservationIgnored var choose: (HubView.Pane) -> Void = { _ in }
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
        pro = inputs.pro
        self.pane = pane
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

/// An ⓘ that shows the longer story in a popover, so a page shows only its
/// controls. Hovering shows the same text as a tooltip.
struct HubHelp: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
        }
        .buttonStyle(.borderless)
        .help(text)
        .accessibilityLabel("More information")
        .accessibilityHint(text)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 12))
                .frame(width: 300, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Studio.Space.m)
        }
    }
}

extension View {
    /// This view with an ⓘ after it that explains it.
    func hubHelp(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            self
            HubHelp(text: text)
        }
    }
}

/// A labelled block, so every pane has the same rhythm.
struct HubSection<Content: View>: View {
    let title: String
    var note: String?
    /// The longer story, behind an ⓘ by the title.
    var help: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Studio.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                if let help { HubHelp(text: help) }
            }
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
