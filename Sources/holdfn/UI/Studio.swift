import AppKit
import SwiftUI

/// The shared material language: graphite, satin silver, and a small amount of
/// colour.
///
/// Duplicated verbatim from meetfacts rather than shared through a package. Two
/// small applications passing a handful of colours between them do not justify
/// a dependency; the art direction says to document identical names and values
/// first and share code only if a maintenance problem actually appears.
///
/// Every value here matches meetfacts's except the accents. The two are siblings,
/// not the same product: meetfacts writes, so it is warm; holdfn listens, so it is
/// cool. The names are identical on purpose, so a view can be moved between
/// the two without touching a colour.
enum Studio {
    // MARK: Surfaces

    // Light: a soft grey page with off-white cards and a hairline edge.
    // Meetfacts' F7F8F7 page under FFFFFF cards was 1.06:1, so the cards
    // vanished and the whole window read as glaring white.
    static let surface = dynamic(light: 0xF1F3F4, dark: 0x1D2326)
    static let raised = dynamic(light: 0xFBFCFC, dark: 0x293237)
    /// The window's sidebar, Meetfacts' library sidebar: a step darker than
    /// the page in both appearances.
    static let sidebar = dynamic(light: 0xE6EAEC, dark: 0x151A1D)

    // MARK: Text

    static let textPrimary = dynamic(light: 0x1C2427, dark: 0xF4F6F5)
    static let textSecondary = dynamic(light: 0x53636B, dark: 0xB5BEC2)

    // MARK: Lines

    /// Decorative. Does not need to outline every block.
    static let lineSubtle = dynamic(light: 0xCFD7DA, dark: 0x3C484E)
    /// Essential boundaries and focus indicators, which need real contrast.
    static let controlBorder = dynamic(light: 0x687A84, dark: 0x80929B)

    // MARK: Accents

    /// The accent, from whichever theme is current.
    ///
    /// Only the accent changes between themes. The surfaces above are the
    /// material language — graphite and satin silver — and swapping those
    /// would make five different apps rather than one app in five moods.
    static var accentInk: Color { dynamic(light: current.inkLight, dark: current.inkDark) }
    /// The fill is one colour in both appearances, so text over it is always
    /// the same dark ink.
    static var accentFill: Color { Color(hex: current.fill) }
    static let onAccentFill = Color(hex: 0x171A1B)
    /// Text on a prominent button, which macOS fills with the ink: white on
    /// the light-mode ink, dark on the dark-mode one. The system's white on a
    /// pale dark-mode ink was 2.3:1 under Ocean.
    static let onAccentInk = dynamic(light: 0xFFFFFF, dark: 0x0D1020)

    /// Read at every colour lookup rather than captured once, so changing it
    /// in Settings repaints without relaunching.
    nonisolated(unsafe) static var current: Theme = Theme.named(Config.string("theme"))

    /// Recording and errors stay independent of the brand accent: a state that
    /// changes colour with a preference is not a state.
    static let recordingInk = dynamic(light: 0x9A2D25, dark: 0xFFB3AA)
    static let errorInk = dynamic(light: 0x9A2D25, dark: 0xFFB3AA)

    // MARK: Spacing

    /// 4-point base. Native control metrics win where the platform defines
    /// them; these are for the space between things.
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// Two radii: a control (a field, the key cap, a text editor) and a card.
    enum Radius {
        static let control: CGFloat = 6
        static let card: CGFloat = 10
    }

    /// The transcript is a reading surface, so its measure is capped rather
    /// than filling whatever width the window happens to have.
    static let readingMeasure: CGFloat = 680

    // MARK: -

    /// A named accent.
    ///
    /// Three values, not a colour picker. A picker produces a window nobody
    /// else can read a screenshot of, and it was removed from here once
    /// already for that reason — the light value has to stay dark enough to
    /// read as text on paper, and the dark value light enough on graphite,
    /// which is a constraint a colour wheel does not know about.
    struct Theme: Equatable, Identifiable, Sendable {
        let id: String
        let label: String
        /// Ink on a light background — dark enough to read as body text.
        let inkLight: UInt32
        /// Ink on a dark background — light enough to read on graphite.
        let inkDark: UInt32
        /// A fill, one value in both appearances, always under dark ink.
        let fill: UInt32

        static let amber = Theme(
            id: "amber", label: "Amber", inkLight: 0x805019, inkDark: 0xE6BA85, fill: 0xE6BA85)
        static let graphite = Theme(
            id: "graphite", label: "Graphite", inkLight: 0x3A464C, inkDark: 0xC3CED3,
            fill: 0xC3CED3)
        /// HoldFn's blue (Branding/brand.md): 5.2:1 under white text and 4.9:1
        /// on the surface in light mode; 8.4:1 under dark text in dark mode.
        static let ocean = Theme(
            id: "ocean", label: "Ocean", inkLight: 0x2F5BFF, inkDark: 0x8EAAFF, fill: 0x8EAAFF)
        static let moss = Theme(
            id: "moss", label: "Moss", inkLight: 0x2F5A3F, inkDark: 0xAFD6BC, fill: 0xAFD6BC)
        static let plum = Theme(
            id: "plum", label: "Plum", inkLight: 0x5E3A66, inkDark: 0xD9BCE0, fill: 0xD9BCE0)

        /// Ocean first, because it is holdfn's own — the blue the recording
        /// overlay has always used. Same five as Meetfacts, in the order that
        /// puts each app's own colour at the top.
        static let all = [ocean, graphite, amber, moss, plum]

        static func named(_ id: String?) -> Theme {
            guard let id, let found = all.first(where: { $0.id == id }) else { return ocean }
            return found
        }
    }

    /// One colour that resolves per appearance, so a view never has to ask
    /// which mode it is in.
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(hex: dark) : NSColor(hex: light)
            })
    }
}

extension View {
    /// The label of a `.borderedProminent` button: `Studio.onAccentInk` while
    /// it is enabled in an active window, the system's own otherwise. An
    /// inactive window fills the button grey, and the forced white on it was
    /// 1.26:1: onboarding's Continue vanished while System Settings was in front.
    func onAccentLabel() -> some View { modifier(OnAccentLabel()) }

    /// The one card: the raised tone, and a quiet shadow in light mode only,
    /// since white on near-white is 1.06:1 and a hairline reads as a form. On
    /// graphite the tone step separates it. Increase Contrast: an outline.
    func studioCard() -> some View { modifier(StudioCard()) }
}

/// A Settings card: the raised fill on the page, no shadow, a hairline edge
/// in light (where fill and page are close), and the control ink round its
/// edge with Increase Contrast.
private struct StudioCard: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Studio.Radius.card, style: .continuous)
        content
            .background(Studio.raised, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Studio.controlBorder, lineWidth: 1)
                } else if scheme == .light {
                    shape.strokeBorder(Studio.lineSubtle, lineWidth: 1)
                }
            }
    }
}

private struct OnAccentLabel: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.appearsActive) private var active

    func body(content: Content) -> some View {
        if enabled && active { content.foregroundStyle(Studio.onAccentInk) } else { content }
    }
}

/// HoldFn's tile in a window or the menu, `BrandMark.tileImage`. In dark mode
/// a hairline: the navy on the dark surface was 1.07:1.
struct BrandTile: View {
    let points: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: BrandMark.tileImage(points: points))
            .overlay {
                if colorScheme == .dark {
                    RoundedRectangle(cornerRadius: points * BrandMark.tileRadius, style: .continuous)
                        .strokeBorder(Studio.lineSubtle, lineWidth: 0.5)
                }
            }
            .accessibilityHidden(true)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(hex: hex))
    }
}

extension NSColor {
    /// 0xRRGGBB. sRGB rather than the generic calibrated space, so a token
    /// renders as the value written in the art direction.
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
    }
}
