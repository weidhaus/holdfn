// Draws HoldFn's brand files with CoreGraphics, from the mark's one geometry.
//
//   make icon
//
// which compiles this file together with Sources/holdfn/UI/BrandMark.swift,
// the file the app draws its icon and menu-bar glyph from, and AppIcon.swift,
// which writes the same icns the app installs, and runs it (see the Makefile).
//
// Writes into <dir>:
//   AppIcon.icns          every macOS iconset size (AppIcon.write); 16 px is the pixel redraw (BrandMark.small)
//   logo-1024.png         that macOS icon at 1024 px, for presentations and the README
//   AppIcon-iOS-1024.png  the iPhone icon drawn flat: full bleed, no alpha. A 264 px copy is
//                         iOS/App/Assets.xcassets/Brandmark.imageset/Brandmark.png
//   mark.svg, logo.svg    the flat mark: one colour (currentColor), and in two colours for web pages
//   HoldFn.icon/Assets/   lines.svg and caret.svg, the Icon Composer layers (icon.json is edited by
//                         hand or in Icon Composer; this script never touches it)
//   brand-board.png       every size, the menu-bar glyph in every state, the lockup and the colours
//
// It first checks the geometry (below) and stops if a rule is broken. The
// menu-bar glyph's rules are checked by `make test` (SelfTest.brand).

import AppKit
import UniformTypeIdentifiers

typealias Mark = BrandMark
let rgb = BrandMark.color

enum Palette {
    static let amber: UInt32 = 0xFFB547         // the caret on the tile and on dark backgrounds
    static let amberOnLight: UInt32 = 0xE08A00  // the caret on light backgrounds (decorative)
    static let blue: UInt32 = 0x2F5BFF          // Studio's Ocean ink in light mode: the app's UI, never the mark
    static let blueDark: UInt32 = 0x8EAAFF      // Studio's Ocean ink and fill in dark mode
    static let ink: UInt32 = 0x0D1020           // one-colour mark on light
    static let bars: UInt32 = 0xDDE3FF          // the lines on the tile, and the one-colour mark on dark
}

// MARK: - Checks

/// WCAG contrast ratio, for the accent rule.
func contrast(_ a: UInt32, _ b: UInt32) -> CGFloat {
    func lum(_ h: UInt32) -> CGFloat {
        let c = [16, 8, 0].map { s -> CGFloat in
            let v = CGFloat((h >> UInt32(s)) & 0xFF) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    }
    let (x, y) = (lum(a), lum(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

/// Area of the master in grid units², worked out from its numbers.
func inkArea(_ t: Mark.Text) -> CGFloat {
    let cap = CGFloat.pi * t.band * t.band / 8
    let lines = [t.upper.cut, t.lower.cut].map { ($0 - t.left - t.band / 2) * t.band + cap }.reduce(0, +)
    let w = t.caret.width
    return lines + w * (t.caret.height - w) + .pi * w * w / 4
}

/// Chronato's Progress C, from its brand.md: arc band 9 on radius 14 from the cut at 71.38°
/// round to the tail's cap at −23.77°, plus the cap and the dot (d 9.4). 683.6 units², 16.7 % of 64².
let chronatoInk = 9 * 14 * (360 - 71.38 - 23.77) * CGFloat.pi / 180 + .pi * 4.5 * 4.5 / 2 + .pi * 4.7 * 4.7

let box = Mark.master.lines.boundingBoxOfPath.union(Mark.master.caretPath.boundingBoxOfPath)
/// The optical centre: the long upper line carries the weight, so the box sits 1.25 below the grid's centre.
let opticalY: CGFloat = 30.75
let smallBox = Mark.small.lines.boundingBoxOfPath.union(Mark.small.caretPath.boundingBoxOfPath)
/// The caret against the lines. Palette C (2026-11-07) parts them by hue, amber on pale blue; by
/// brightness they are close, so this is printed rather than enforced (Branding/brand.md, Colours).
let caretOnBars = contrast(Palette.amber, Palette.bars)

/// The rules, so a change that breaks one stops here instead of shipping.
func check() {
    precondition(abs(box.midX - 32) < 0.01 && abs(box.midY - opticalY) < 0.01, "master off its centre: \(box)")
    precondition(abs(inkArea(Mark.master) / chronatoInk - 1) < 0.01, "ink \(inkArea(Mark.master)) is not Chronato's \(chronatoInk)")
    precondition(smallBox.minX >= 2.5625 && smallBox.maxX <= 13.4375 && smallBox.minY >= 2.5625 && smallBox.maxY <= 13.4375,
                 "16 px redraw closer than 1 px to the tile edge: \(smallBox)")
    for value in [Mark.small.band, Mark.small.left, Mark.small.upper.y - 1, Mark.small.upper.cut, Mark.small.lower.y - 1,
                  Mark.small.lower.cut, Mark.small.caret.minX, Mark.small.caret.minY, Mark.small.caret.width, Mark.small.caret.height] {
        precondition(value == value.rounded(), "16 px redraw off the pixel grid: \(value)")
    }
    precondition(Mark.Look.dark.caret == (Palette.amber, Palette.amber) && Mark.Look.dark.lines == (Palette.bars, Palette.bars),
                 "the icon's caret and lines are not the palette's")
    print(String(format: "master %.1f x %.2f at (%.2f, %.2f) · ink %.1f u² = %.2f %% (Chronato %.1f) · caret %.2f : 1 on the lines",
                 box.width, box.height, box.midX, box.midY, inkArea(Mark.master), inkArea(Mark.master) / 40.96, chronatoInk,
                 caretOnBars))
}

// MARK: - Drawing

func context(_ width: Int, _ height: Int, opaque: Bool = false) -> CGContext {
    let info = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)!
    ctx.interpolationQuality = .high
    return ctx
}

func transformed(_ path: CGPath, _ t: CGAffineTransform) -> CGPath {
    var t = t
    return path.copy(using: &t)!
}

/// The 64-unit grid mapped onto `rect`.
func grid(_ rect: CGRect) -> CGAffineTransform {
    CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 64, y: rect.height / 64)
}

func fillFlat(_ ctx: CGContext, _ path: CGPath, _ color: UInt32) {
    ctx.addPath(path)
    ctx.setFillColor(rgb(color, 1))
    ctx.fillPath()
}

/// The iPhone icon: the tile fills the square and the system rounds it, so no
/// shadow and no edge light; opaque, as App Store Connect wants (as Chronato's).
func iOSIcon(_ pixels: Int) -> CGImage {
    let ctx = context(pixels, pixels, opaque: true)
    let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels), look = Mark.Look.dark
    Mark.fill(ctx, CGPath(rect: rect, transform: nil), look.tile)
    Mark.fill(ctx, transformed(m.lines, grid(rect)), look.lines)
    Mark.fill(ctx, transformed(m.caretPath, grid(rect)), look.caret)
    return ctx.makeImage()!
}

// MARK: - SVG

/// SVG path data of a grid path: y flipped, `scale` units per grid unit.
func svgPath(_ path: CGPath, scale: CGFloat = 1) -> String {
    var d: [String] = []
    func p(_ q: CGPoint) -> String { String(format: "%.2f %.2f", q.x * scale, (64 - q.y) * scale) }
    path.applyWithBlock { element in
        let e = element.pointee, pts = e.points
        switch e.type {
        case .moveToPoint: d.append("M" + p(pts[0]))
        case .addLineToPoint: d.append("L" + p(pts[0]))
        case .addQuadCurveToPoint: d.append("Q" + p(pts[0]) + " " + p(pts[1]))
        case .addCurveToPoint: d.append("C" + p(pts[0]) + " " + p(pts[1]) + " " + p(pts[2]))
        case .closeSubpath: d.append("Z")
        @unknown default: break
        }
    }
    return d.joined()
}

let m = Mark.master
let geometryNote = String(format: """
    The line continues, 64-unit grid, y down. Two lines, band %.0f: the upper from x %.0f to %.0f on y %.1f,
           the lower from x %.0f to %.0f on y %.1f; each a round tail on the left and a straight cut on the right.
           The caret (%g x %g, round ends) stands %g clear of the lower line's cut, centred on that line.
           Generated by scripts/make-icon.swift from Sources/holdfn/UI/BrandMark.swift.
    """, m.band, m.left, m.upper.cut, 64 - m.upper.y, m.left, m.lower.cut, 64 - m.lower.y,
    m.caret.width, m.caret.height, m.caret.minX - m.lower.cut)

let markSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="256" height="256" role="img" aria-label="HoldFn">
      <!-- \(geometryNote)
           One colour: currentColor. -->
      <path d="\(svgPath(m.lines))" fill="currentColor"/>
      <path d="\(svgPath(m.caretPath))" fill="currentColor"/>
    </svg>

    """

let logoSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="256" height="256" role="img" aria-label="HoldFn">
      <!-- \(geometryNote)
           The lines are ink on light backgrounds and pale blue on dark; the caret is amber, deeper on light. -->
      <style>
        .lines { fill: #0D1020 }
        .caret { fill: #E08A00 }
        @media (prefers-color-scheme: dark) { .lines { fill: #DDE3FF } .caret { fill: #FFB547 } }
      </style>
      <path class="lines" d="\(svgPath(m.lines))"/>
      <path class="caret" d="\(svgPath(m.caretPath))"/>
    </svg>

    """

/// Icon Composer layers: the 1024-point canvas, flat colour. The system adds
/// the glass, the light and the shadow.
func layerSVG(_ path: CGPath, fill: String) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
      <path d="\(svgPath(path, scale: 16))" fill="\(fill)"/>
    </svg>

    """
}

// MARK: - Board

@discardableResult
func text(_ ctx: CGContext, _ s: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular,
          color: UInt32 = 0x6B6E73, mono: Bool = false, kern: CGFloat = 0) -> CGFloat {
    let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: rgb(color, 1))!, .kern: kern]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    ctx.textPosition = p
    CTLineDraw(line, ctx)
    return CTLineGetTypographicBounds(line, nil, nil, nil)
}

/// A template image as the menu bar draws it: its shape in `color`.
func drawTemplate(_ ctx: CGContext, _ image: NSImage, at p: CGPoint, scale s: CGFloat, color: CGColor) {
    let r = CGRect(x: p.x, y: p.y, width: image.size.width * s, height: image.size.height * s)
    ctx.saveGState()
    ctx.beginTransparencyLayer(in: r, auxiliaryInfo: nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    image.draw(in: r)
    NSGraphicsContext.restoreGraphicsState()
    ctx.setBlendMode(.sourceIn)
    ctx.setFillColor(color)
    ctx.fill(r)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

/// Chronato's idle glyph, the neighbour in the strip, from its brand.md: ring (9, 9),
/// radius 5.5, band 1.5, dot 3.4 at 42°, hairline gaps of 0.4.
let chronatoGlyph: CGPath = {
    let r: CGFloat = 5.5, w: CGFloat = 1.5, dot: CGFloat = 3.4, a: CGFloat = 42 * .pi / 180
    func angle(_ chord: CGFloat) -> CGFloat { 2 * asin(chord / (2 * r)) }
    func point(_ t: CGFloat) -> CGPoint { CGPoint(x: 9 + r * cos(t), y: 9 + r * sin(t)) }
    let head = a + angle(dot / 2 + 0.4), tail = a - angle(dot / 2 + 0.4 + w / 2)
    let p = CGMutablePath()
    p.addArc(center: CGPoint(x: 9, y: 9), radius: r + w / 2, startAngle: head, endAngle: tail + 2 * .pi, clockwise: false)
    p.addArc(center: point(tail), radius: w / 2, startAngle: tail, endAngle: tail + .pi, clockwise: false)
    p.addArc(center: CGPoint(x: 9, y: 9), radius: r - w / 2, startAngle: tail + 2 * .pi, endAngle: head, clockwise: true)
    p.closeSubpath()
    p.addEllipse(in: CGRect(x: point(a).x - dot / 2, y: point(a).y - dot / 2, width: dot, height: dot))
    return p
}()

/// x (pt) of each state's glyph in the strip, and where the next item starts.
func stripLayout() -> (xs: [CGFloat], end: CGFloat) {
    var x: CGFloat = 14, xs: [CGFloat] = []
    for state in Mark.State.allCases {
        xs.append(x)
        x += Mark.glyphImage(state).size.width.rounded(.up) + 18
    }
    return (xs, x + 12)
}

/// A menu-bar strip `width` pt wide at `origin` (px), `s` px per pt: every state of
/// HoldFn's glyph, then Chronato's and (optionally) the clock.
func menuBar(_ ctx: CGContext, at origin: CGPoint, width: CGFloat, s: CGFloat, dark: Bool, clock: Bool = true) {
    ctx.setFillColor(rgb(dark ? 0x232427 : 0xEDEDEF, 1))
    ctx.fill(CGRect(x: origin.x, y: origin.y, width: width * s, height: 24 * s))
    let ink: UInt32 = dark ? 0xFFFFFF : 0x000000, color = rgb(ink, dark ? 1 : 0.85)
    let layout = stripLayout()
    for (state, x) in zip(Mark.State.allCases, layout.xs) {
        drawTemplate(ctx, Mark.glyphImage(state), at: CGPoint(x: origin.x + x * s, y: origin.y + 3 * s), scale: s, color: color)
    }
    ctx.addPath(transformed(chronatoGlyph, CGAffineTransform(translationX: origin.x + layout.end * s, y: origin.y + 3 * s).scaledBy(x: s, y: s)))
    ctx.setFillColor(color)
    ctx.fillPath()
    guard clock else { return }
    let time = "Thu 9 Oct  14:05"
    let w = NSAttributedString(string: time, attributes: [.font: NSFont.systemFont(ofSize: 13 * s)]).size().width
    text(ctx, time, at: CGPoint(x: origin.x + width * s - 14 * s - w, y: origin.y + 7.5 * s), size: 13 * s, color: ink)
}

func drawBoard() -> CGImage {
    let W = 1600, H = 1200
    let ctx = context(W, H, opaque: true)
    ctx.setFillColor(rgb(0xE4E3DF, 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let ink: UInt32 = 0x1E1F22
    let tw = text(ctx, "HOLDFN", at: CGPoint(x: 60, y: 1148), size: 15, weight: .semibold, color: ink, kern: 1.5)
    text(ctx, "The line continues · two lines of text, and the amber caret where the words go on",
         at: CGPoint(x: 60 + tw + 14, y: 1148), size: 15, weight: .medium)

    // Hero: the default icon as the system masks it.
    Mark.drawIcon(ctx, in: CGRect(x: 60, y: 610, width: 480, height: 480))
    text(ctx, "App icon · default: dark navy tile", at: CGPoint(x: 100, y: 610), size: 14, weight: .medium)

    // Sizes, real pixels; 16 is the pixel redraw.
    var x: CGFloat = 620
    for px in [256, 128, 64, 32, 16] {
        ctx.draw(Mark.icon(px), in: CGRect(x: x, y: 840, width: CGFloat(px), height: CGFloat(px)))
        text(ctx, "\(px)", at: CGPoint(x: x + CGFloat(px) / 2 - 8, y: 816), size: 12)
        x += CGFloat(px) + 20
    }
    // A bundle with Assets.car gets the system's rendering of the layers at 16 px too.
    text(ctx, "icns fallback", at: CGPoint(x: x - 36, y: 800), size: 11)
    ctx.draw(Mark.icon(128, look: .light), in: CGRect(x: x + 20, y: 840, width: 128, height: 128))
    text(ctx, "Light variant", at: CGPoint(x: x + 44, y: 816), size: 12)

    // Lockup: the icon tile beside the wordmark, never the bare mark (it would read as a menu button).
    for (i, dark) in [false, true].enumerated() {
        let r = CGRect(x: 620 + CGFloat(i) * 470, y: 650, width: 450, height: 120)
        ctx.setFillColor(rgb(dark ? 0x1C1D20 : 0xFFFFFF, 1))
        ctx.fill(r)
        ctx.draw(Mark.icon(160), in: CGRect(x: r.minX + 22, y: r.minY + 20, width: 80, height: 80))
        text(ctx, "HoldFn", at: CGPoint(x: r.minX + 112, y: r.minY + 44), size: 46, weight: .semibold,
             color: dark ? 0xF4F6F5 : ink, kern: -0.8)
    }
    text(ctx, "Lockup: the icon tile, then the wordmark in the system font. The bare mark stands alone.",
         at: CGPoint(x: 620, y: 626), size: 12)

    // Menu bar: Retina, then non-Retina with every pixel doubled; each state named above it.
    let layout = stripLayout()
    for (state, sx) in zip(Mark.State.allCases, layout.xs) {
        text(ctx, state.name, at: CGPoint(x: 620 + sx * 2, y: 586), size: 11)
    }
    text(ctx, "Chronato", at: CGPoint(x: 620 + layout.end * 2, y: 586), size: 11)
    menuBar(ctx, at: CGPoint(x: 620, y: 530), width: 460, s: 2, dark: false)
    menuBar(ctx, at: CGPoint(x: 620, y: 474), width: 460, s: 2, dark: true)
    for (i, dark) in [false, true].enumerated() {
        let c = context(460, 24)
        menuBar(c, at: .zero, width: 460, s: 1, dark: dark)
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.draw(c.makeImage()!, in: CGRect(x: 620, y: 418 - CGFloat(i) * 56, width: 920, height: 48))
        ctx.restoreGState()
    }
    text(ctx, "Menu bar, 18 pt template, never tinted · beside Chronato and the clock · top @2x, bottom @1x (pixels doubled)",
         at: CGPoint(x: 620, y: 338), size: 12)

    // The flat mark: two colours, then one colour, on light and on dark.
    let marks: [(UInt32, UInt32, UInt32)] = [(0xFFFFFF, Palette.ink, Palette.amberOnLight), (0xFFFFFF, Palette.ink, Palette.ink),
                                             (0x0D1020, Palette.bars, Palette.amber), (0x0D1020, Palette.bars, Palette.bars)]
    for (i, (bg, lines, caret)) in marks.enumerated() {
        let r = CGRect(x: 60 + CGFloat(i) * 122, y: 380, width: 110, height: 110)
        ctx.setFillColor(rgb(bg, 1))
        ctx.fill(r)
        let t = grid(r.insetBy(dx: 10, dy: 10))
        fillFlat(ctx, transformed(m.lines, t), lines)
        fillFlat(ctx, transformed(m.caretPath, t), caret)
    }
    text(ctx, "Flat mark: ink or pale blue, the caret amber (deeper on light) or the same one colour", at: CGPoint(x: 60, y: 356), size: 12)

    // Construction: the master on its grid.
    let cbox = CGRect(x: 60, y: 60, width: 200, height: 200)
    ctx.setFillColor(rgb(0xFFFFFF, 1))
    ctx.fill(cbox)
    let ct = grid(cbox)
    ctx.setStrokeColor(rgb(0x000000, 0.08))
    ctx.setLineWidth(1)
    for i in stride(from: 0, through: 64, by: 8) {
        let v = CGFloat(i) * cbox.width / 64
        ctx.move(to: CGPoint(x: cbox.minX + v, y: cbox.minY)); ctx.addLine(to: CGPoint(x: cbox.minX + v, y: cbox.maxY))
        ctx.move(to: CGPoint(x: cbox.minX, y: cbox.minY + v)); ctx.addLine(to: CGPoint(x: cbox.maxX, y: cbox.minY + v))
    }
    ctx.strokePath()
    ctx.addPath(transformed(m.lines, ct)); ctx.setFillColor(rgb(Palette.ink, 0.85)); ctx.fillPath()
    ctx.addPath(transformed(m.caretPath, ct)); ctx.setFillColor(rgb(Palette.amberOnLight, 1)); ctx.fillPath()
    let guides = CGMutablePath()
    for y in [m.upper.y, m.lower.y] { guides.move(to: CGPoint(x: 4, y: y)); guides.addLine(to: CGPoint(x: 60, y: y)) }
    guides.move(to: CGPoint(x: m.lower.cut, y: 6)); guides.addLine(to: CGPoint(x: m.lower.cut, y: 36))
    ctx.addPath(transformed(guides, ct)); ctx.setStrokeColor(rgb(0x2F7DF6, 0.9)); ctx.setLineWidth(1.2); ctx.strokePath()
    let tick = CGMutablePath()
    tick.move(to: CGPoint(x: 0, y: opticalY)); tick.addLine(to: CGPoint(x: 3, y: opticalY))
    tick.move(to: CGPoint(x: 61, y: opticalY)); tick.addLine(to: CGPoint(x: 64, y: opticalY))
    ctx.addPath(transformed(tick, ct)); ctx.setStrokeColor(rgb(0xE0457B, 1)); ctx.setLineWidth(2); ctx.strokePath()
    text(ctx, "Construction", at: CGPoint(x: 280, y: 244), size: 13, weight: .semibold, color: ink)
    let notes = [
        String(format: "Lines: band %.0f, as Chronato's ring; centre lines %.0f apart", m.band, m.upper.y - m.lower.y),
        String(format: "Round tails at x %.0f, straight cuts at %.0f and %.0f (half)", m.left, m.upper.cut, m.lower.cut),
        String(format: "Caret %g x %g, round ends, %g clear of the cut,", m.caret.width, m.caret.height, m.caret.minX - m.lower.cut),
        String(format: "centred on the lower line, %.1f under the upper", m.upper.y - m.band / 2 - m.caret.maxY),
        String(format: "Box %.0f x %.1f: centred in x, %.2f low in y (pink),", box.width, box.height, 32 - box.midY),
        "the optical centre: the long line carries the weight",
        String(format: "Ink %.0f units², %.1f %% of the grid, as Chronato's C", inkArea(m), inkArea(m) / 40.96),
        "Blue: the centre lines and the cut",
    ]
    for (i, n) in notes.enumerated() { text(ctx, n, at: CGPoint(x: 280, y: 220 - CGFloat(i) * 20), size: 12) }

    // Colours, and the accent rule in numbers.
    let swatches: [(String, UInt32, String)] = [
        ("Amber caret", Palette.amber, String(format: "%.2f : 1 on the lines", caretOnBars)),
        ("Amber on light", Palette.amberOnLight, String(format: "decorative · %.1f : 1 on white", contrast(Palette.amberOnLight, 0xFFFFFF))),
        ("Blue", Palette.blue, String(format: "UI, light · %.1f : 1 under white", contrast(Palette.blue, 0xFFFFFF))),
        ("Blue on dark", Palette.blueDark, String(format: "UI, dark · %.1f : 1 under ink", contrast(Palette.blueDark, Palette.ink))),
        ("Lines", Palette.bars, "pale blue, flat"),
        ("Tile top", Mark.Look.dark.tile.0, ""), ("Tile bottom", Mark.Look.dark.tile.1, ""),
        ("Ink", Palette.ink, "flat, on light"), ("Pale blue", Palette.bars, "flat, on dark"),
        ("Paper", Mark.Look.light.tile.0, "light variant"),
    ]
    for (i, (name, hex, note)) in swatches.enumerated() {
        let r = CGRect(x: 620 + CGFloat(i % 5) * 184, y: i < 5 ? 150 : 60, width: 176, height: 80)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.setFillColor(rgb(hex, 1)); ctx.fillPath()
        let c: UInt32 = contrast(hex, 0xFFFFFF) > 3 ? 0xFFFFFF : ink
        text(ctx, name, at: CGPoint(x: r.minX + 12, y: r.minY + 50), size: 14, weight: .medium, color: c)
        text(ctx, String(format: "#%06X", hex), at: CGPoint(x: r.minX + 12, y: r.minY + 30), size: 12, color: c, mono: true)
        text(ctx, note, at: CGPoint(x: r.minX + 12, y: r.minY + 12), size: 11, color: c)
    }
    text(ctx, "Blue leads in the app: buttons, switches, selection and the overlay. Amber is the caret, where the words land,",
         at: CGPoint(x: 620, y: 290), size: 12)
    text(ctx, "and only the caret: it parts from the pale blue lines by hue. The blue is the app's UI colour, never the mark.",
         at: CGPoint(x: 620, y: 272), size: 12)
    return ctx.makeImage()!
}

// MARK: - Files

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
}

@main
enum MakeIcon {
    static func main() throws {
        check()
        let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Branding", isDirectory: true)
        let fm = FileManager.default
        let layers = out.appendingPathComponent("HoldFn.icon/Assets", isDirectory: true)
        try fm.createDirectory(at: layers, withIntermediateDirectories: true)

        let icns = out.appendingPathComponent("AppIcon.icns")
        guard let name = AppIcon.write(into: out) else {
            FileHandle.standardError.write(Data("iconutil failed\n".utf8))
            exit(1)
        }
        try? fm.removeItem(at: icns)
        try fm.moveItem(at: out.appendingPathComponent(name), to: icns)

        try writePNG(Mark.icon(1024), to: out.appendingPathComponent("logo-1024.png"))
        try writePNG(iOSIcon(1024), to: out.appendingPathComponent("AppIcon-iOS-1024.png"))
        try writePNG(drawBoard(), to: out.appendingPathComponent("brand-board.png"))
        try markSVG.write(to: out.appendingPathComponent("mark.svg"), atomically: true, encoding: .utf8)
        try logoSVG.write(to: out.appendingPathComponent("logo.svg"), atomically: true, encoding: .utf8)
        try layerSVG(m.lines, fill: "#DDE3FF").write(to: layers.appendingPathComponent("lines.svg"), atomically: true, encoding: .utf8)
        try layerSVG(m.caretPath, fill: "#FFB547").write(to: layers.appendingPathComponent("caret.svg"), atomically: true, encoding: .utf8)
        print("✓ \(out.path): AppIcon.icns, logo-1024.png, AppIcon-iOS-1024.png, brand-board.png, mark.svg, logo.svg, HoldFn.icon/Assets")
    }
}
