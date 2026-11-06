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
| Ocean | `#5E9BF5` | The caret, and only the caret: the bottom of its gradient on the tile, and flat on dark backgrounds |
| Ocean top | `#78ADFA` | The top of the caret's soft light |
| Ocean on light | `#3A78D6` | The caret on light backgrounds (flat mark, web, README): 4.3:1 on white. The light variant's caret runs `#4E89E2` → `#3A78D6` |
| Graphite tile | `#30333A` → `#141518` | The app icon's tile, top to bottom, as Chronato's |
| Lines | `#FFFFFF` → `#D9DCE0` | The lines on the graphite tile: white into satin silver |
| Graphite | `#1E1F22` | The flat mark on light backgrounds |
| Silver | `#C9CCD1` | The flat mark on dark backgrounds |
| Paper | `#FBFAF7` → `#E9E7E2` | The light variant's tile; its lines are graphite `#2C2F35` → `#1C1E22` |

- **The icon accent is not the app's UI accent.** The app's Studio themes keep their tokens: Ocean is `accentInk` `#1F4A80` on light and `#B5D1FF` on dark, and `accentFill` `#B5D1FF`. `#B5D1FF` is only 1.13:1 against the silver lines and melts into them, so the mark uses the deeper `#5E9BF5`, and only in the mark.
- **The family accent rule:** an accent's top stop is at least about 1.4:1 against the silver `#D9DCE0` and its bottom about 2:1, so at 16 to 32 px it parts from the lines by brightness, not only by hue. HoldFn's ocean is 1.67 → 2.04:1, Chronato's tomato 2.1 → 2.7:1. `make icon` checks it.
- **The app icon is the dark graphite tile** with the white lines and the ocean caret, in both appearances. The light variant (paper tile, graphite lines) is for print and light documents; it is not shipped as an icon.
- **Ocean is the caret only.** Never the lines, the tile, a large fill or small text.
- Gradients are a soft top light only: no bevel, no baked shadow. In the Icon Composer icon the fills are flat and the system adds glass, light and shadow.

## Usage

- **The mark alone**, or the **app icon with the wordmark**: the icon tile, then "HoldFn" in SF Pro Semibold with slight negative tracking, the tile about twice the cap height (the hub's sidebar and About pane do this). Never the bare mark directly before the word: two lines and a caret in front of a name read as a menu button.
- In a one-colour version (black, white, graphite or silver), lines and caret take the same colour (`mark.svg`, `currentColor`).
- Don't rotate, mirror, outline or stretch the mark, round the cuts or square the tails, swap the lines' lengths, move the caret off the lower line or into the gap, or add a third line.
- Leave clear space of at least a quarter of the mark's height on all sides.
- The smallest sizes are 16 px for the app icon and the dedicated 18 pt glyph in the menu bar.

## Menu-bar glyph

`BrandMark.glyphImage(_:)` in `Sources/holdfn/UI/BrandMark.swift`: an 18 pt
template image, an optical redraw rather than a scaled copy, never tinted.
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
(an M meeting an amber dot). All three share the graphite tile, the white
into satin-silver mark, one small accent under the same rule, the grammar of
round tails and straight cuts, and a template menu-bar glyph that changes by
shape and weight.

## Files

- `mark.svg`: the flat mark in one colour (`currentColor`).
- `logo.svg`: the two-colour flat mark for web pages, on its own. Lines graphite in light mode and silver in dark mode; the caret `#3A78D6` on light and `#5E9BF5` on dark.
- `HoldFn.icon`: the Icon Composer document. `icon.json` holds the graphite gradient fill and two glass layers, `Assets/lines.svg` and `Assets/caret.svg`, so the glass treats the caret as its own piece. It compiles with `actool` (absolute input path, `--app-icon HoldFn`, deployment target 26.0, the app's `LSMinimumSystemVersion`) into an `Assets.car` with the layered icon and its flattened sizes. `holdfn bundle` and `holdfn install` do this themselves when the binary was built in this checkout and Xcode's `actool` is there (`AppIcon.add`): the bundle gets `Contents/Resources/Assets.car` and `CFBundleIconName` `HoldFn`, as Chronato's `build-app.sh` does, so the released app carries it. A copy built anywhere else, or without `actool`, gets only `holdfn.icns`, which macOS 26 shows in its grey legacy tile: a debug `holdfn bundle` says so, and a release one refuses.
- `AppIcon.icns`: every macOS size, 16 px from the pixel redraw, written by `AppIcon.write`, which draws the bundle's `holdfn.icns` (`CFBundleIconFile`) too: the fallback for a bundle without `Assets.car`.
- `logo-1024.png`: the macOS icon at 1024 px, for presentations and the README.
- `AppIcon-iOS-1024.png`: the iPhone icon drawn flat, full bleed and opaque (the system rounds it). A 264 px copy is the iPhone app's `Brandmark` image (`iOS/README.md`).
- `brand-board.png`: this page's board.

`make icon` compiles `scripts/make-icon.swift` together with
`Sources/holdfn/UI/BrandMark.swift` and `AppIcon.swift` and writes all of them
except `HoldFn.icon/icon.json`, which is edited by hand or in Icon Composer. It
checks the rules first (the centring, the ink against Chronato's, the 16 px
pixel grid, the accent rule) and stops if one breaks. `make test` checks the
menu-bar glyph's (its 18 pt box and the caret's 2 pt, at 1x and 2x). The app draws its icon, the menu-bar glyph and the hub's icon
from the same file, so there is one geometry to change.
