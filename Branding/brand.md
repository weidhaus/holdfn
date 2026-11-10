# HoldFn brand

**Name:** HoldFn. One word, capital H and capital F: hold the Fn key. The
command and the bundle's executable stay `holdfn`, lower case, because they
are typed. Native UI labels use the system font.

![Brand board](brand-board.png)

## The mark: The line continues

Two lines of text and a caret. The lines are what you have said so far; the
**caret**, standing just past the short lower line, is where the next words
land. You hold the key, talk, and the line continues.

What makes it HoldFn's own, and not just "a text icon":

- **Chronato's grammar on straight lines.** Each line starts with a round tail and ends in a straight cut, as Chronato's arc does: where the text began, and where it stops for now.
- **The caret is the one accent.** It stands just clear of the lower line's cut, as Chronato's dot stands just clear of its arc's head, and it is the only coloured piece.
- **The upper line runs on past the caret.** The short lower line, the caret after it and the long line above read as a paragraph in progress, not as an alignment button or a list.

Construction on a 64-unit grid, y up. The master is `BrandMark.master` in
`Sources/holdfn/UI/BrandMark.swift`; the generated `mark.svg` repeats the
numbers in a comment (y down there, as SVG counts).

| Part | Value |
|---|---|
| Lines | band 9, as Chronato's ring; round tails at x 10, straight cuts |
| Upper line | x 10 to 54, centre line y 42.5 |
| Lower line | x 10 to 32, half the upper; centre line y 23.5. The centre lines are 19 apart, the gap between the lines 10 |
| Caret | 6.5 × 18 with round ends, x 34.5 to 41 (2.5 clear of the cut), y 14.5 to 32.5: centred on the lower line, 5.5 under the upper |
| The gap | the lower line's cut sits on the grid's vertical centre line and the caret starts 2.5 later, so both edges of the gap fall on whole pixels at 32, 64, 128 px and up: the cut stays open at 32 px |
| Size | the box is 44 × 32.5; ink 685 units², 16.7 % of the grid, the same as Chronato's C |
| Centre | centred in x; in y the box sits 1.25 under the grid's centre. The long upper line carries the weight, so the bounding-box centre would look high |

At 16 px `holdfn.icns` (and `AppIcon.icns`) carries an optical redraw
(`BrandMark.small`) on that canvas's pixels, a little larger, as Chronato's:
lines 2 px, 2 apart, 10 and 5 px long; the caret 1 × 4 px, a pixel clear of
the cut and of the upper line. The tails are square there; at 16 px a round
tail is only a grey corner. The redraw is the fallback only: a bundle with
`Assets.car` gets the system's rendering of the Icon Composer layers at every
size, 16 px included (an `.icon` document cannot carry per-size art), where
the gap before the caret closes, and macOS 26 redraws an icns-only bundle in
its grey legacy tile. The redraw shows as drawn only before macOS 26, in a
bundle without `Assets.car`.

## Colours

| Name | Hex | Use |
|---|---|---|
| Amber | `#FFB547` | The caret, and only the caret: flat on the tile and on dark backgrounds |
| Amber on light | `#E08A00` | The caret on light backgrounds (flat mark, web, README) and the light variant's caret. Decorative: 2.7:1 on white |
| Navy tile | `#1E2547` → `#11152A` | The app icon's tile, top to bottom: a soft top light |
| Lines | `#DDE3FF` | The lines on the tile, flat, and the one-colour mark on dark backgrounds |
| Ink | `#0D1020` | The flat mark on light backgrounds |
| Paper | `#FBFAF7` → `#E9E7E2` | The light variant's tile; its lines are graphite `#2C2F35` → `#1C1E22` |

- **Blue leads in the app, amber is the caret** (palette C, the owner's choice of 7 November 2026; Meetfacts shares the two hues and leads with amber). Studio's Ocean theme is `accentInk` `#2F5BFF` on light and `#8EAAFF` on dark, and `accentFill` `#8EAAFF`: the tint, buttons, switches, selection, the Pro marks and the recording overlay's waveform. Blue is never in the mark.
- **The caret parts from the lines by hue.** Amber on pale blue is 1.38:1 by brightness, under the 1.4 → 2:1 the graphite family asked of its accents; the hues carry it. `make icon` prints the ratio and checks that the icon's caret and lines are the palette's.
- **The app icon is the navy tile** with the pale blue lines and the amber caret, in both appearances. The light variant (paper tile, graphite lines, the deeper amber caret) is for print and light documents; it is not shipped as an icon.
- **Amber is the caret only.** Never the lines, the tile, a large fill or small text.
- The tile's soft top light is the only gradient: no bevel, no baked shadow, and the lines and caret are flat. In the Icon Composer icon the fills are flat and the system adds glass, light and shadow.
- **The one exception is the icns fallback.** `BrandMark.drawIcon`, which draws `holdfn.icns` and `AppIcon.icns` for a bundle without `Assets.car`, keeps a soft drop shadow and a hairline of edge light, as icons before macOS 26 drew them. HoldFn's own windows and menu never show that icon: they draw the tile alone, edge to edge, with neither (`BrandMark.tileImage`), and in dark mode a 0.5 pt `lineSubtle` hairline around it, since the navy on the dark surface is 1.07:1.

## Usage

- **The mark alone**, or the **app icon with the wordmark**: the icon tile, then "HoldFn" in SF Pro Semibold with slight negative tracking, the tile about twice the cap height (Settings › About does this, as Meetfacts' does). Never the bare mark directly before the word: two lines and a caret in front of a name read as a menu button.
- In a one-colour version (black, white, ink or pale blue), lines and caret take the same colour (`mark.svg`, `currentColor`).
- Don't rotate, mirror, outline or stretch the mark, round the cuts or square the tails, swap the lines' lengths, move the caret off the lower line or into the gap, or add a third line.
- Leave clear space of at least a quarter of the mark's height on all sides.
- The smallest sizes are 16 px for the app icon and the dedicated 18 pt glyph in the menu bar.

## Menu-bar glyph

`BrandMark.glyphImage(_:)` in `Sources/holdfn/UI/BrandMark.swift`: an 18 pt
template image, an optical redraw rather than a scaled copy, never tinted.
Every state's image is as wide as the status item, 34 pt, with the mark's
18 pt box in its middle (`markX`), so the idle mark is centred and stays put
as a badge comes and goes on its right. At 1x the badges are drawn on the
pixel grid (`State.pixels`), as the mark's lines are; at 2x they are the
symbols named below.
States differ by shape and weight, so each reads at a glance without colour,
at 1x and 2x. The thin lines and caret are 1.5 pt at 2x and 1 px at 1x, so
their straight edges sit on whole pixels at both; the caret always stays 2 pt
under the upper line: it never touches it and never stands alone.

| State | Glyph |
|---|---|
| Idle | Two thin lines (band 1.5, at 1x 1): the upper x 2 to 16, the lower x 2 to 9; a thin caret 1.5 × 7 (at 1x 1 × 7) at x 11. Text at rest |
| Listening (the key held) | The thin lines and a heavy caret, 3 × 9 |
| Hands-free (the take locked open) | Listening, and a 7 pt `lock.fill` badge 2 pt to its right |
| Transcribing | Heavy lines (band 3, the upper x 1 to 17) and the heavy caret: the words are being written |
| Model loading | Idle, and a 7 pt `arrow.down` badge 2 pt to its right (also the first run's download) |
| Needs attention | The thin lines and a tall "!" in the caret's place, and a 7 pt `exclamationmark.triangle.fill` badge 2 pt to its right: a permission is missing, and the menu says which. The "!" alone changed 9 pixels of the idle glyph at 1x |

`MenuBarController.refreshGlyph()` picks one: a take (transcribing, then
listening or hands-free) outranks a problem, and a problem outranks a model
that is still loading. The menu's state line puts the problem first; the
glyph answers the key instead, because only a missing microphone can coincide
with a take (without Input Monitoring or Accessibility none starts), and that
one can be stale until the menu opens. The latch has no start or stop edge of its own, so
`HotkeyMonitor.onLock` tells the menu bar when a take locks open. The badges
follow Chronato's paused badge: an SF Symbol in the same template image.

## The family

HoldFn sits beside **Chronato** (Progress C, tomato dot) and **Meetfacts**
(an M meeting an amber dot). Meetfacts shares HoldFn's blue and amber and
leads with the amber. All three share the grammar of round tails and straight
cuts, one small accent in the mark, and a template menu-bar glyph that changes
by shape and weight.

## Files

- `mark.svg`: the flat mark in one colour (`currentColor`).
- `logo.svg`: the two-colour flat mark for web pages, on its own. Lines ink `#0D1020` in light mode and pale blue `#DDE3FF` in dark mode; the caret `#E08A00` on light and `#FFB547` on dark.
- `Accent.xcassets`: the app's accent colour, Ocean's ink (`#2F5BFF`, `#8EAAFF` in dark mode). `AppIcon.add` compiles it with `HoldFn.icon` into the same `Assets.car` and names it in `NSAccentColorName`, so focus rings and selections that the theme's tint does not reach take the blue rather than the system's.
- `HoldFn.icon`: the Icon Composer document. `icon.json` holds the navy gradient fill and two glass layers, `Assets/lines.svg` and `Assets/caret.svg`, so the glass treats the caret as its own piece. It compiles with `actool` (absolute input path, `--app-icon HoldFn`, deployment target 26.0, the app's `LSMinimumSystemVersion`) into an `Assets.car` with the layered icon and its flattened sizes. `holdfn bundle` and `holdfn install` do this themselves when the binary was built in this checkout and Xcode's `actool` is there (`AppIcon.add`): the bundle gets `Contents/Resources/Assets.car` and `CFBundleIconName` `HoldFn`, as Chronato's `build-app.sh` does, so the released app carries it. A copy built anywhere else, or without `actool`, gets only `holdfn.icns`, which macOS 26 shows in its grey legacy tile: a debug `holdfn bundle` says so, and a release one refuses.
- `AppIcon.icns`: every macOS size, 16 px from the pixel redraw, written by `AppIcon.write`, which draws the bundle's `holdfn.icns` (`CFBundleIconFile`) too: the fallback for a bundle without `Assets.car`.
- `logo-1024.png`: the macOS icon at 1024 px, for presentations and the README.
- `AppIcon-iOS-1024.png`: the iPhone icon drawn flat, full bleed and opaque (the system rounds it). A 264 px copy is the iPhone app's `Brandmark` image (`iOS/README.md`).
- `brand-board.png`: this page's board.

`make icon` compiles `scripts/make-icon.swift` together with
`Sources/holdfn/UI/BrandMark.swift` and `AppIcon.swift` and writes all of them
except `HoldFn.icon/icon.json`, which is edited by hand or in Icon Composer. It
checks the rules first (the centring, the ink against Chronato's, the 16 px
pixel grid, the palette's caret and lines) and stops if one breaks. `make test` checks the
menu-bar glyph's (its 18 pt box and the caret's 2 pt, at 1x and 2x). The app draws its icon, the menu-bar glyph and the tile in its windows
from the same file, so there is one geometry to change.
