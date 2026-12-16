import SwiftUI

/// The Studio tokens on iOS: the same names and values as the Mac's
/// Sources/holdfn/UI/Studio.swift (which needs AppKit), with Ocean as the one
/// accent: the iPhone has no theme picker. Change both together. Where each
/// token may be used is in design/holdfn-ios-spec.md §2.
///
/// The app draws on the system's grouped backgrounds, bars and materials;
/// these tokens are inks and lines on top of them. The Live Activity and the
/// control are re-rendered by the system, so they use the system's
/// hierarchical styles for text (§6.1).
enum Studio {
    // MARK: Surfaces

    static let canvas = dynamic(light: 0xF3F5F5, dark: 0x101315)
    /// The Mac's 1.2.36 light tones (holdfn#111), shared with Meetfacts:
    /// the page is `surface`, cards are `raised` with a `lineSubtle` edge in
    /// light, where the two tones alone were 1.06:1.
    static let sidebar = dynamic(light: 0xE6EAEC, dark: 0x151A1D)
    static let surface = dynamic(light: 0xF1F3F4, dark: 0x1D2326)
    static let raised = dynamic(light: 0xFBFCFC, dark: 0x293237)

    // MARK: Text

    static let textPrimary = dynamic(light: 0x1C2427, dark: 0xF4F6F5)
    /// 5.6:1 or more on every grouped background; the system's secondary label is 3.3:1 in light.
    static let textSecondary = dynamic(light: 0x53636B, dark: 0xB5BEC2)

    // MARK: Lines

    /// Decorative. Does not need to outline every block.
    static let lineSubtle = dynamic(light: 0xCFD7DA, dark: 0x3C484E)
    /// Essential boundaries and focus indicators, which need real contrast.
    static let controlBorder = dynamic(light: 0x687A84, dark: 0x80929B)

    // MARK: Accent: Ocean

    /// Ocean as text and tint: the root `.tint` and the AccentColor asset.
    /// HoldFn's blue (Branding/brand.md): 4.6:1 or more on the light grouped
    /// backgrounds, 6.2:1 or more on the dark ones. Never a fill under white
    /// text (2.3:1 in dark), so no prominent buttons.
    static let accentInk = dynamic(light: 0x2F5BFF, dark: 0x8EAAFF)
    /// One value in both appearances, always under dark ink. Never anywhere
    /// light: 2.0:1 on the light grouped background.
    static let accentFill = Color(hex: 0x8EAAFF)
    static let onAccentFill = Color(hex: 0x171A1B)

    /// Recording and errors share one colour, as on the Mac, so neither is
    /// told by colour alone: the dot, the word and the time; the symbol and words.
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

    /// The Mac's corners, a step rounder for a finger-sized screen.
    enum Radius {
        static let control: CGFloat = 8
        static let card: CGFloat = 14
    }

    /// The transcript is a reading surface, so its measure is capped.
    static let readingMeasure: CGFloat = 680

    // MARK: -

    /// One colour that resolves per appearance, so a view never has to ask
    /// which mode it is in.
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

#if !WIDGET_EXTENSION
/// Settings › Appearance (§5.5), Chronato's: the Mac's words and symbols,
/// stored under `appearance`. Applies to the app's windows, sheets and alerts
/// included; the Live Activity and the control follow the system.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    /// `.unspecified` follows the system.
    private var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// Sets every window of the app, like the Mac's `NSApp.appearance`.
    /// (`preferredColorScheme(nil)` does not reliably go back to the system's.)
    @MainActor func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
}
#endif

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

extension UIColor {
    /// 0xRRGGBB in sRGB, so a token renders as the value written in the spec.
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
