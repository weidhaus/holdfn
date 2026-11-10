import AppKit

/// HoldFn's mark, "The line continues" (Branding/brand.md): two lines of text
/// in Chronato's grammar, a round tail on the left and a straight cut on the
/// right, and the caret where the text goes on.
///
/// The one place its geometry and colours live. The app draws the icon it
/// installs (`AppIcon`), the menu-bar glyph and the window's icon from here,
/// and `make icon` compiles scripts/make-icon.swift together with this file
/// to write Branding/. So: CoreGraphics and AppKit only, no app types.
enum BrandMark {
    /// Two lines of text and a caret. Grid units, y up.
    struct Text {
        var band: CGFloat  // the lines' thickness
        var left: CGFloat  // x where both lines begin
        var upper: (y: CGFloat, cut: CGFloat)  // centre line, x of the straight cut
        var lower: (y: CGFloat, cut: CGFloat)
        var caret: CGRect  // its ends are as round as it is wide
        var round = true  // false on the 16 px pixel grid: square tails and caret

        var lines: CGPath {
            let path = CGMutablePath(), r = band / 2
            for (y, cut) in [upper, lower] {
                path.move(to: CGPoint(x: cut, y: y + r))
                if round {
                    path.addArc(center: CGPoint(x: left + r, y: y), radius: r, startAngle: .pi / 2,
                                endAngle: 3 * .pi / 2, clockwise: false)
                } else {
                    path.addLine(to: CGPoint(x: left, y: y + r))
                    path.addLine(to: CGPoint(x: left, y: y - r))
                }
                path.addLine(to: CGPoint(x: cut, y: y - r))
                path.closeSubpath()
            }
            return path
        }

        var caretPath: CGPath {
            let r = round ? caret.width / 2 : 0
            return CGPath(roundedRect: caret, cornerWidth: r, cornerHeight: r, transform: nil)
        }
    }

    /// The master on the 64-unit grid. Band 9, as Chronato's ring. The lower
    /// line is half the upper and its cut sits on the grid's centre line, and
    /// the caret 2.5 past it, so both edges of that gap land on whole pixels
    /// at 32, 64, 128 px and up.
    static let master = Text(band: 9, left: 10, upper: (42.5, 54), lower: (23.5, 32),
                             caret: CGRect(x: 34.5, y: 14.5, width: 6.5, height: 18))

    /// The 16 px icon, redrawn on that canvas's pixels (its tile runs
    /// 1.56…14.44 px) and a little larger, as Chronato's: lines 2 px, 2 apart,
    /// 10 and 5 long; the caret 1 x 4, a pixel clear of the cut and of the
    /// upper line.
    static let small = Text(band: 2, left: 3, upper: (10, 13), lower: (6, 8),
                            caret: CGRect(x: 9, y: 4, width: 1, height: 4), round: false)

    // MARK: Menu bar

    /// What the menu-bar glyph says, in the board's order; MenuBarController.refreshGlyph
    /// decides which one shows.
    enum State: CaseIterable, Sendable {
        case idle, listening, handsFree, transcribing, loading, attention

        var name: String {
            switch self {
            case .idle: return "idle"
            case .listening: return "listening"
            case .handsFree: return "hands-free"
            case .transcribing: return "transcribing"
            case .loading: return "model loading"
            case .attention: return "needs attention"
            }
        }

        /// A 7 pt SF Symbol 2 pt right of the mark (`badgeX`), as Chronato's pause badge.
        /// Attention has one too: its "!" alone changed 9 pixels of the idle
        /// glyph at 1x, and a problem that cannot be seen is not reported.
        var badge: String? {
            switch self {
            case .handsFree: return "lock.fill"
            case .loading: return "arrow.down"
            case .attention: return "exclamationmark.triangle.fill"
            default: return nil
            }
        }

        /// The badge at 1x, drawn on the pixel grid as the mark's 1 px lines
        /// are: beside them, the 7 pt symbols blurred. Rows top first, "#" a
        /// pixel, no wider than the symbols.
        var pixels: [String]? {
            switch self {
            case .handsFree:
                return [".#####.", ".#...#.", ".#...#.", "#######", "#######", "#######", "#######", "#######"]
            case .loading:
                return ["..##..", "..##..", "..##..", "..##..", "..##..", "######", ".####.", "..##.."]
            case .attention:
                return ["...#...", "..###..", "..#.#..", ".##.##.", ".#####.", "###.###", "#######"]
            default: return nil
            }
        }
    }

    /// The 18 pt glyph, before its badge: an optical redraw, not the master
    /// scaled. Thin lines and caret at rest; the caret thickens while the key
    /// is held, the lines too while the words are written. The caret always
    /// stays 2 pt under the upper line, and never stands alone. `scale` is
    /// device pixels per point: at 1x the thin lines and caret are 1 px on
    /// whole pixels, as 1.5 pt they would be a solid row and a half-grey one.
    static func glyph(_ state: State, scale: CGFloat) -> CGPath {
        let heavyCaret = CGRect(x: 11, y: 2, width: 3, height: 9)
        var text = scale < 1.5
            ? Text(band: 1, left: 2, upper: (13.5, 16), lower: (7.5, 9), caret: CGRect(x: 11, y: 4, width: 1, height: 7))
            : Text(band: 1.5, left: 2, upper: (13.75, 16), lower: (7.75, 9), caret: CGRect(x: 11, y: 4, width: 1.5, height: 7))
        switch state {
        case .idle, .loading: break
        case .listening, .handsFree: text.caret = heavyCaret
        case .transcribing:
            text = Text(band: 3, left: 1, upper: (14.5, 17), lower: (6.5, 9), caret: heavyCaret)
        case .attention:
            // A tall "!" in the caret's place. Square-ish corners: a round
            // 2 pt dot turns grey at 1x, this one stays two solid pixels.
            let bang = CGMutablePath()
            bang.addPath(CGPath(roundedRect: CGRect(x: 11, y: 3, width: 2, height: 2), cornerWidth: 0.6,
                                cornerHeight: 0.6, transform: nil))
            bang.addPath(CGPath(roundedRect: CGRect(x: 11, y: 6, width: 2, height: 5), cornerWidth: 0.6,
                                cornerHeight: 0.6, transform: nil))
            bang.addPath(text.lines)
            return bang
        }
        let path = CGMutablePath()
        path.addPath(text.lines)
        path.addPath(text.caretPath)
        return path
    }

    private static func badgeImage(_ state: State) -> NSImage? {
        state.badge.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 7, weight: .heavy))
    }

    /// Where a badge begins: 2 pt right of the mark's ink, which ends with the
    /// upper line at 16 pt (the symbol draws 1 pt inside its own box). Measured
    /// from the 18 pt box instead, it stood 5 pt off, and the warning sign
    /// read as a separate item.
    static let badgeX: CGFloat = 17

    /// Every state's image, and the status item, are this wide: twice the
    /// widest badge's reach right of the mark's centre, to a whole even
    /// width, so the 18 pt mark sits in the middle (`markX`) on whole pixels
    /// at 1x — the attention badge reaches 26 pt, the others 25. The status
    /// item is given this much room in every state (MenuBarController),
    /// because one sized to its image moved every menu-bar item to the left
    /// of HoldFn's each time a take locked or a model began loading.
    static let widestGlyph: CGFloat = {
        let reach = State.allCases.map { state in badgeImage(state).map { badgeX + $0.size.width } ?? 18 }.max() ?? 18
        return (reach - 9).rounded(.up) * 2
    }()

    /// Where the mark's 18 pt box begins in the image: in the middle, so the
    /// idle mark is centred in its item (it stood 5 pt from the left and 13
    /// from the right), and a badge hangs to its right. The mark keeps this
    /// place in every state.
    static let markX: CGFloat = (widestGlyph - 18) / 2

    /// A badge's pixels (`State.pixels`) where the symbol's ink would be.
    static func pixelBadge(_ rows: [String]) -> CGPath {
        let path = CGMutablePath(), top = ((18 + CGFloat(rows.count)) / 2).rounded(.down)
        for (row, line) in rows.enumerated() {
            for (column, pixel) in line.enumerated() where pixel == "#" {
                path.addRect(CGRect(x: badgeX + 1 + CGFloat(column), y: top - 1 - CGFloat(row), width: 1, height: 1))
            }
        }
        return path
    }

    /// The glyph as one template image, its badge included, never tinted.
    /// The handler is `@Sendable` because AppKit calls it on whatever thread
    /// draws the image; otherwise Swift 6 pins it to the main actor and traps.
    static func glyphImage(_ state: State) -> NSImage {
        // Every state as wide as the widest, the mark at `markX`: the mark
        // stays where it is as the state changes. Each sized to its own
        // badge, it jumped 6 pt as a take began or ended while a problem showed.
        let image = NSImage(size: NSSize(width: widestGlyph, height: 18), flipped: false) { @Sendable _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let scale = abs(ctx.convertToDeviceSpace(CGSize(width: 1, height: 1)).width)
            ctx.translateBy(x: markX, y: 0)
            ctx.addPath(glyph(state, scale: scale))
            let pixels = scale < 1.5 ? state.pixels : nil
            if let pixels { ctx.addPath(pixelBadge(pixels)) }
            ctx.setFillColor(.black)
            ctx.fillPath()
            if pixels == nil, let badge = badgeImage(state) {
                badge.draw(in: NSRect(origin: NSPoint(x: badgeX, y: ((18 - badge.size.height) / 2).rounded()),
                                      size: badge.size))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = state == .idle ? "HoldFn" : "HoldFn, \(state.name)"
        return image
    }

    // MARK: App icon

    /// Tile, lines and caret, each a top-to-bottom gradient: a soft top light, no bevel.
    struct Look {
        var tile: (UInt32, UInt32), lines: (UInt32, UInt32), caret: (UInt32, UInt32)
        /// The app icon: a navy tile with a soft top light, pale blue lines, the amber caret.
        static let dark = Look(tile: (0x1E2547, 0x11152A), lines: (0xDDE3FF, 0xDDE3FF), caret: (0xFFB547, 0xFFB547))
        /// For print and light documents: paper tile, graphite lines, the caret's deeper amber.
        static let light = Look(tile: (0xFBFAF7, 0xE9E7E2), lines: (0x2C2F35, 0x1C1E22), caret: (0xE08A00, 0xE08A00))
    }

    static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func fill(_ ctx: CGContext, _ path: CGPath, _ colors: (UInt32, UInt32)) {
        let box = path.boundingBoxOfPath
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [color(colors.0), color(colors.1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// Rounded rectangle with continuous corners, the app-icon shape: the
    /// well-known approximation of Apple's corner curve (as Chronato's).
    static func squircle(_ rect: CGRect, radius r: CGFloat) -> CGPath {
        let corner: [(CGFloat, CGFloat)] = [
            (1.08849323, 0), (0.86840689, 0), (0.66993427, 0.06245183), (0.63149399, 0.07491100),
            (0.37282392, 0.16905899), (0.16906013, 0.37282401), (0.07491100, 0.63149399), (0.06245183, 0.66993427),
            (0, 0.86840689), (0, 1.08849323), (0, 1.52866483),
        ]
        // Vertex, direction back along the incoming edge, direction along the outgoing edge.
        let vertices: [(CGPoint, CGVector, CGVector)] = [
            (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: -1)),
            (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0)),
            (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: 1, dy: 0)),
        ]
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + 1.52866483 * r, y: rect.maxY))
        for (v, e1, e2) in vertices {
            func p(_ ab: (CGFloat, CGFloat)) -> CGPoint {
                CGPoint(x: v.x + (ab.0 * e1.dx + ab.1 * e2.dx) * r, y: v.y + (ab.0 * e1.dy + ab.1 * e2.dy) * r)
            }
            path.addLine(to: p((1.52866483, 0)))
            path.addCurve(to: p(corner[2]), control1: p(corner[0]), control2: p(corner[1]))
            path.addLine(to: p(corner[3]))
            path.addCurve(to: p(corner[6]), control1: p(corner[4]), control2: p(corner[5]))
            path.addLine(to: p(corner[7]))
            path.addCurve(to: p(corner[10]), control1: p(corner[8]), control2: p(corner[9]))
        }
        path.closeSubpath()
        return path
    }

    /// The macOS icon in `canvas`: the Big Sur grid, an 824 squircle on the
    /// 1024 canvas, with a soft drop shadow and a hairline of light along the
    /// top edge, as the system draws glass. 16 device pixels or fewer get the
    /// pixel redraw. The icns fallback only: a bundle with Assets.car gets the
    /// system's glass, and the app's own windows use `tileImage`.
    static func drawIcon(_ ctx: CGContext, in canvas: CGRect, look: Look = .dark) {
        let k = canvas.width / 1024
        let rect = canvas.insetBy(dx: 100 * k, dy: 100 * k)
        let tile = squircle(rect, radius: rect.width * tileRadius)
        ctx.saveGState()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: color(0x000000, 0.35))
        ctx.addPath(tile)
        ctx.setFillColor(color(look.tile.1))
        ctx.fillPath()
        ctx.restoreGState()
        fill(ctx, tile, look.tile)
        // Edge light: the tile minus itself moved down 2.5 units, inside the tile.
        ctx.saveGState()
        ctx.addPath(tile)
        ctx.clip()
        let lip = CGMutablePath()
        lip.addPath(tile)
        lip.addPath(tile, transform: CGAffineTransform(translationX: 0, y: -2.5 * k))
        ctx.addPath(lip)
        ctx.setFillColor(color(0xFFFFFF, 0.16))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        let pixels = ctx.convertToDeviceSpace(canvas.size).width
        let (text, t): (Text, CGAffineTransform) = abs(pixels) <= 16.5
            ? (small, CGAffineTransform(translationX: canvas.minX, y: canvas.minY).scaledBy(x: canvas.width / 16, y: canvas.height / 16))
            : (master, CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 64, y: rect.height / 64))
        var tt = t
        fill(ctx, text.lines.copy(using: &tt)!, look.lines)
        fill(ctx, text.caretPath.copy(using: &tt)!, look.caret)
        ctx.restoreGState()
    }

    static func icon(_ pixels: Int, look: Look = .dark) -> CGImage {
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        drawIcon(ctx, in: CGRect(x: 0, y: 0, width: pixels, height: pixels), look: look)
        return ctx.makeImage()!
    }

    /// The tile alone, edge to edge, for HoldFn's own windows and menu (the
    /// sidebar, About, the welcome and the menu's header): no icon margin, and
    /// no baked shadow or edge light, which brand.md keeps to the icns fallback.
    static func tileImage(points: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: points, height: points), flipped: false) { @Sendable rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let look = Look.dark
            fill(ctx, squircle(rect, radius: rect.width * tileRadius), look.tile)
            var t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / 64, y: rect.height / 64)
            fill(ctx, master.lines.copy(using: &t)!, look.lines)
            fill(ctx, master.caretPath.copy(using: &t)!, look.caret)
            return true
        }
    }

    /// The tile's corner radius, as a share of its width.
    static let tileRadius: CGFloat = 0.225
}
