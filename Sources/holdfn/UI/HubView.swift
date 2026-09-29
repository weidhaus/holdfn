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

    @State private var pane: Pane = .general
    @State private var appearance = AppearanceMode.named(Config.string("appearance"))
    /// Bumped when the theme changes. Studio's colours are static lookups
    /// rather than observable state, so nothing else would tell SwiftUI that
    /// every accent in the window is now a different colour.
    @State private var themeGeneration = 0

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

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Studio.Space.s) {
                if let bird = MenuBarController.holdfnImage() {
                    Image(nsImage: bird)
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: 22, height: 22)
                        .foregroundStyle(Studio.accentInk)
                }
                Text("HoldFn")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Studio.textPrimary)
            }
            .padding(.horizontal, Studio.Space.s)
            .padding(.bottom, Studio.Space.m)

            ForEach(Pane.allCases) { item in
                Button {
                    pane = item
                } label: {
                    HStack(spacing: Studio.Space.s) {
                        Image(systemName: item.symbol)
                            .frame(width: 18)
                            .foregroundStyle(
                                pane == item ? Studio.accentInk : Studio.textSecondary)
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: pane == item ? .semibold : .regular))
                            .foregroundStyle(Studio.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Studio.Space.s)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(pane == item ? Studio.accentInk.opacity(0.12) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(Studio.Space.s)
        .frame(width: 176)
        .frame(maxHeight: .infinity)
        .background(Studio.sidebar)
    }

    @ViewBuilder
    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.Space.xl) {
                if pane != .about {
                    Text(pane.rawValue)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Studio.textPrimary)
                }
                switch pane {
                case .general:
                    GeneralPane(appearance: $appearance) { themeGeneration += 1 }
                case .dictation: DictationPane(menuBar: menuBar)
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
    }

    private var footer: some View {
        HStack {
            Text("Nothing leaves this Mac")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
            Spacer()
            Button("Done") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut(.cancelAction)
        }
        .padding(Studio.Space.l)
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

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Studio.textSecondary)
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
            .background(Studio.raised, in: RoundedRectangle(cornerRadius: 8))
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
