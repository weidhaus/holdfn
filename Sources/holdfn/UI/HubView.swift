import AppKit
import SwiftUI

/// The window's contents: a source list and a pane, the same shape meetfacts uses.
///
/// A segmented strip across the top is the other native answer, and it is the
/// one that makes a window look like a system dialog that wandered in. The two
/// apps are siblings and should be recognisable as such.
struct HubView: View {
    /// nil when holdfn is running as a bare command rather than as the daemon.
    /// The dictation and model panes then say so instead of offering controls
    /// that would write a setting nothing is listening to.
    let menuBar: MenuBarController?

    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case dictation = "Dictation"
        case vocabulary = "Vocabulary"
        case model = "Model"
        case licence = "Licence"
        case about = "About"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .dictation: return "mic"
            case .vocabulary: return "character.book.closed"
            case .model: return "waveform"
            case .licence: return "key"
            case .about: return "info.circle"
            }
        }
    }

    /// The pane shown, set by the window as well as the sidebar.
    @Bindable var navigation: HubNavigation
    @State private var appearance = AppearanceMode.named(Config.string("appearance"))
    /// Bumped when the theme changes. Studio's colours are static lookups
    /// rather than observable state, so nothing else would tell SwiftUI that
    /// every accent in the window is now a different colour.
    @State private var themeGeneration = 0

    private var pane: Pane { navigation.pane }

    init(menuBar: MenuBarController?, navigation: HubNavigation) {
        self.menuBar = menuBar
        self.navigation = navigation
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider().overlay(Studio.lineSubtle)
                content
            }
            Divider().overlay(Studio.lineSubtle)
            footer
        }
        .background(Studio.surface)
        .tint(Studio.accentInk)
        .preferredColorScheme(appearance.colorScheme)
        .id(themeGeneration)
        // Hand-edited in the file since the window last opened.
        .onChange(of: navigation.opened) { appearance = AppearanceMode.named(Config.string("appearance")) }
    }

    /// A real list, so the arrow keys move through it and VoiceOver hears
    /// which row is selected — the column of plain buttons it replaced had
    /// neither.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Studio.Space.s) {
                // The lockup: the icon tile, then the name (Branding/brand.md).
                Image(nsImage: BrandMark.iconImage(points: 32))
                    .accessibilityHidden(true)
                Text("HoldFn")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Studio.textPrimary)
            }
            .padding(.horizontal, Studio.Space.l)
            .padding(.top, Studio.Space.l)
            .padding(.bottom, Studio.Space.s)

            List(selection: selection) {
                ForEach(Pane.allCases) { item in
                    SidebarRow(item: item, selected: pane == item).tag(item)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .accessibilityLabel("Settings")
        }
        .frame(width: 184)
        .frame(maxHeight: .infinity)
        .background(Studio.sidebar)
    }

    /// The list's optional selection, onto a pane that always has one.
    private var selection: Binding<Pane?> {
        Binding(get: { pane }, set: { if let chosen = $0 { navigation.pane = chosen } })
    }

    @ViewBuilder
    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.Space.xl) {
                if pane != .about {
                    Text(pane.rawValue)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Studio.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
                // The licence pane says it beside the licence.
                if pane != .licence { RestartForPro() }
                switch pane {
                case .general:
                    GeneralPane(appearance: $appearance) { themeGeneration += 1 }
                case .dictation: DictationPane(menuBar: menuBar, recording: $navigation.recordingKey)
                case .vocabulary: VocabularyPane()
                case .model: ModelPane(menuBar: menuBar)
                case .licence: LicencePane()
                case .about: AboutPane()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Studio.Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The page a step down from the cards, so a card is a surface rather
        // than a hairline.
        .background(Studio.canvas)
        // Made again, at the top, when an open finds what the pane reads as
        // it is made has changed (`HubNavigation.open`).
        .id(navigation.opened)
    }

    private var footer: some View {
        HStack {
            // Not "nothing leaves this Mac": licences, updates and model
            // downloads use the network, and About says exactly when.
            Text(PrivacyLine.text(omlxHost: Config.omlxHost()))
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
            Spacer()
            Button("Done") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut(navigation.recordingKey ? nil : .cancelAction)
        }
        .padding(Studio.Space.l)
    }
}

/// Which pane the window shows. The window keeps one hosting view for its
/// life, and opening it again sets this rather than building a new one:
/// rebuilt, every open after the first cost 64 ms, most of it General's.
@MainActor
@Observable
final class HubNavigation {
    var pane: HubView.Pane = .general
    /// Bumped when an open builds the pane again (`HubView.content`).
    private(set) var opened = 0
    /// The Dictation pane is waiting for a key: Esc is its Cancel, not Done.
    var recordingKey = false
    @ObservationIgnored private var builtFrom: Inputs?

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

    /// Open on `pane`, or on the first one: built again when what it is
    /// made from changed since the last open, as it was left otherwise.
    /// Model and Licence ask oMLX, the keychain and Polar as they are made,
    /// and are always made again. A key being recorded is let go by the
    /// Dictation pane as it is replaced (`onDisappear`), or by the window
    /// closing.
    func open(_ pane: HubView.Pane?, inputs: Inputs = .current()) {
        let pane = pane ?? .general
        if inputs != builtFrom || pane == .model || pane == .licence { opened += 1 }
        builtFrom = inputs
        self.pane = pane
    }
}

/// The footer's promise, kept only where it is true: an oMLX server on
/// another machine is sent the audio of every take its models transcribe.
enum PrivacyLine {
    static func text(omlxHost: URL?) -> String {
        guard let host = omlxHost?.host(), !OMLX.isLoopback(host) else {
            return "Dictation and audio stay on this Mac"
        }
        return "Audio stays on this Mac, except with oMLX models, which send it to \(host)"
    }
}

/// One row of the sidebar. Selection is a quiet accent tint, a 3 pt bar at
/// the leading edge and a heavier label (the art direction's selected row), so
/// it does not depend on the tint alone.
private struct SidebarRow: View {
    let item: HubView.Pane
    let selected: Bool

    var body: some View {
        HStack(spacing: Studio.Space.s) {
            Capsule()
                .fill(selected ? Studio.accentInk : .clear)
                .frame(width: 3, height: 16)
            // The name beside it says it: VoiceOver read "gearshape".
            Image(systemName: item.symbol)
                .frame(width: 18)
                .foregroundStyle(selected ? Studio.accentInk : Studio.textSecondary)
                .accessibilityHidden(true)
            Text(item.rawValue)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(Studio.textPrimary)
        }
        .padding(.vertical, 2)
    }
}

/// An explanation of the control above it, indented to sit under its label.
@ViewBuilder
func hubNote(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 12))
        .foregroundStyle(Studio.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 20)
        .padding(.bottom, Studio.Space.xs)
}

/// A labelled block, so every pane has the same rhythm.
struct HubSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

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
            .background(Studio.raised, in: RoundedRectangle(cornerRadius: 10))
            // One quiet shadow, in light only: white on near-white is 1.06:1,
            // and a soft lift reads as a surface where a hairline reads as a
            // form. On graphite the raised tone already separates it.
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.07), radius: 6, y: 1)
            // Increase Contrast: a card is an outline, not a tone step.
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: 10).stroke(Studio.controlBorder, lineWidth: 1)
                }
            }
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
