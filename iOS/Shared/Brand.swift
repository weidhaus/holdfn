import SwiftUI

/// HoldFn's mark, "The line continues" (Branding/brand.md): two lines of text,
/// a round tail on the left and a straight cut on the right, and the caret
/// where the text goes on. The numbers are copied from the Mac's
/// Sources/holdfn/UI/BrandMark.swift (which imports AppKit): the master on its
/// 64-unit grid and the menu-bar glyph's states on 18. Change both together.
///
/// The app icon (`Brandmark`, `Branding/HoldFn.icon`) is the large mark, once
/// in onboarding and once in About; everywhere else this flat mark (§2).
enum BrandMark {
    /// The caret is amber (Branding/brand.md, palette C): on dark
    /// backgrounds and in the Dynamic Island, which is always black; 7.9:1 or
    /// more on the dark system backgrounds (§2).
    static let amber = Color(hex: 0xFFB547)
    /// The caret on light backgrounds, the deeper amber. Decorative, 2.4:1 on
    /// the light grouped background: the mark's state is in its weight (§2).
    static let amberOnLight = Color(hex: 0xE08A00)

    /// Two lines of text and a caret, on a square grid, y up.
    struct Text {
        var band: CGFloat  // the lines' thickness
        var left: CGFloat  // x where both lines begin
        var upper: (y: CGFloat, cut: CGFloat)  // centre line, x of the straight cut
        var lower: (y: CGFloat, cut: CGFloat)
        var caret: CGRect  // its ends are as round as it is wide
        var grid: CGFloat  // the canvas the numbers are on
        var bang = false  // "Needs attention": a "!" in the caret's place

        var lines: CGPath {
            let path = CGMutablePath(), r = band / 2
            for (y, cut) in [upper, lower] {
                path.move(to: CGPoint(x: cut, y: y + r))
                path.addArc(center: CGPoint(x: left + r, y: y), radius: r, startAngle: .pi / 2,
                            endAngle: 3 * .pi / 2, clockwise: false)
                path.addLine(to: CGPoint(x: cut, y: y - r))
                path.closeSubpath()
            }
            return path
        }

        var caretPath: CGPath {
            guard bang else {
                return CGPath(roundedRect: caret, cornerWidth: caret.width / 2, cornerHeight: caret.width / 2, transform: nil)
            }
            let path = CGMutablePath()
            for rect in [CGRect(x: 11, y: 3, width: 2, height: 2), CGRect(x: 11, y: 6, width: 2, height: 5)] {
                path.addRoundedRect(in: rect, cornerWidth: 0.6, cornerHeight: 0.6)
            }
            return path
        }
    }

    /// The master on the 64-unit grid.
    static let master = Text(band: 9, left: 10, upper: (42.5, 54), lower: (23.5, 32),
                             caret: CGRect(x: 34.5, y: 14.5, width: 6.5, height: 18), grid: 64)

    /// The menu-bar glyph's states (brand.md), by shape and weight, so each
    /// reads without colour.
    enum State: Sendable {
        case idle, listening, transcribing, attention
    }

    /// The 18-unit glyph at 2x and up (an iPhone is 3x): thin lines and caret
    /// at rest; the caret thickens while listening, the lines too while the
    /// words are written.
    static func glyph(_ state: State) -> Text {
        let heavyCaret = CGRect(x: 11, y: 2, width: 3, height: 9)
        var text = Text(band: 1.5, left: 2, upper: (13.75, 16), lower: (7.75, 9),
                        caret: CGRect(x: 11, y: 4, width: 1.5, height: 7), grid: 18)
        switch state {
        case .idle: break
        case .listening: text.caret = heavyCaret
        case .transcribing:
            text = Text(band: 3, left: 1, upper: (14.5, 17), lower: (6.5, 9), caret: heavyCaret, grid: 18)
        case .attention: text.bang = true
        }
        return text
    }
}

/// The flat mark, fitted to its frame with the grid's clear space: the lines
/// in the foreground style, the caret in `caret`, the only coloured piece
/// (nil: amber, the deeper one on light). `state` nil is the master;
/// otherwise the glyph in that state.
struct Mark: View {
    var state: BrandMark.State?
    var caret: Color?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let text = state.map(BrandMark.glyph) ?? BrandMark.master
        ZStack {
            GridShape(path: Path(text.lines), grid: text.grid)
            GridShape(path: Path(text.caretPath), grid: text.grid)
                .fill(caret ?? (scheme == .dark ? BrandMark.amber : BrandMark.amberOnLight))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A path on a square grid, y up, fitted into the view (whose y points down).
private struct GridShape: Shape {
    let path: Path
    let grid: CGFloat

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / grid
        return path.applying(CGAffineTransform(translationX: rect.midX - grid * scale / 2, y: rect.midY + grid * scale / 2)
            .scaledBy(x: scale, y: -scale))
    }
}
