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

    @State private var pane: Pane
    @State private var appearance = AppearanceMode.named(Config.string("appearance"))
    /// Bumped when the theme changes. Studio's colours are static lookups
    /// rather than observable state, so nothing else would tell SwiftUI that
    /// every accent in the window is now a different colour.
    @State private var themeGeneration = 0
    /// The Dictation pane is waiting for a key: Esc is its Cancel, not Done.
    @State private var recordingKey = false

    init(menuBar: MenuBarController?, initialPane: Pane = .general) {
        self.menuBar = menuBar
        _pane = State(initialValue: initialPane)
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
        Binding(get: { pane }, set: { if let chosen = $0 { pane = chosen } })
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
                case .dictation: DictationPane(menuBar: menuBar, recording: $recordingKey)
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
                .keyboardShortcut(recordingKey ? nil : .cancelAction)
        }
        .padding(Studio.Space.l)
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
