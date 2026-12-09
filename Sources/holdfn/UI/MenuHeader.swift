import AppKit
import Observation
import SwiftUI

/// The top of the menu, in the concept's popover style: the icon tile, what
/// HoldFn is doing, then the key, the microphone and the model. Everything
/// under it stays a native menu (art direction §7) — this is presentation
/// over state the menu already has, set by `MenuBarController`.
@MainActor
@Observable
final class MenuHeaderModel {
    var state = ""
    /// The state is something wrong rather than something happening.
    var attention = false
    var key = ""
    var microphone = ""
    /// "Not connected", beside the chosen microphone's name while it is so.
    var microphoneNote: String?
    var model = ""
    /// "Loading…", "42%", "Did not load": beside the model's name, while it is so.
    var modelNote: String?
    /// A row was clicked: the menu opens the place that changes it.
    @ObservationIgnored var onRow: ((MenuHeaderRow) -> Void)?
}

/// The header's rows, each a way to the place that changes it.
enum MenuHeaderRow {
    /// Settings › Dictation, where the key is recorded.
    case key
    /// Mic Check, with the microphones beside it.
    case microphone
    /// Settings › Model.
    case model
}

struct MenuHeaderView: View {
    let header: MenuHeaderModel

    nonisolated static let width: CGFloat = 344
    nonisolated static let inset: CGFloat = 14
    nonisolated static let icon: CGFloat = 32
    nonisolated static let gap: CGFloat = 12
    /// What the state line has to fit in, in up to `stateLines` lines: its
    /// second half is the fix, and a cut one lost it.
    nonisolated static let stateWidth = width - 2 * inset - icon - gap
    nonisolated static let stateLines = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Self.gap) {
                // Edge to edge, so it starts where the rows' words do.
                BrandTile(points: Self.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text("HoldFn")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(header.state)
                        .font(.system(size: 13))
                        .foregroundStyle(header.attention ? AnyShapeStyle(Studio.errorInk) : AnyShapeStyle(.secondary))
                        .lineLimit(Self.stateLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 8)
            .accessibilityElement(children: .combine)
            // "·" said as the pause it is, as the pill says it.
            .accessibilityLabel("HoldFn, " + HeaderLine.spoken(header.state))
            row(.key, "Shortcut", header.key, hint: "Opens Settings, Dictation")
            row(.microphone, "Microphone", header.microphone, note: header.microphoneNote,
                hint: "Opens Mic Check and the microphone choice")
            row(.model, "Model", header.model, note: header.modelNote, hint: "Opens Settings, Model")
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, 8)
        .padding(.bottom, 4)
        // `width` asked for, the menu's width taken (MenuBarController sets
        // the view to resize with it): fixed at 344, the rows and their
        // dividers stopped short of a menu a longer item had widened.
        .frame(minWidth: Self.width, idealWidth: Self.width, maxWidth: .infinity, alignment: .leading)
    }

    private func row(
        _ which: MenuHeaderRow, _ label: String, _ value: String, note: String? = nil, hint: String
    ) -> some View {
        VStack(spacing: 0) {
            Divider()
            Button { header.onRow?(which) } label: {
                HStack(spacing: 8) {
                    Text(label)
                        .modifier(MenuInk(.secondary))
                        .fixedSize()
                    Spacer(minLength: 8)
                    // First call on the width, and cut at the end: a name is
                    // told by how it starts. The spacer took half the room
                    // and the middle went, "Jabra E…USB-C)".
                    Text(value)
                        .modifier(MenuInk(.primary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    if let note {
                        Text(note)
                            .modifier(MenuInk([ModelNote.failed, MicrophoneNote.missing].contains(note)
                                ? AnyShapeStyle(Studio.errorInk) : AnyShapeStyle(.secondary)))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    // It opens something: said by the shape, as a menu's
                    // submenu arrow says it.
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .modifier(MenuInk(.tertiary))
                        .accessibilityHidden(true)
                }
                .font(.system(size: 13))
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(HeaderRowStyle())
            // The highlight overhangs; the text lines up with the title.
            .padding(.horizontal, -6)
            .accessibilityLabel([label, value, note].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(hint)
            // "Click Shortcut", not the whole label with its value.
            .accessibilityInputLabels([label])
        }
    }
}

/// A header row as a menu item is: under the pointer, the menu's own
/// selection behind it and its words in the selected item's colour. A 7 %
/// grey read as a button in a web page, not as an item of this menu.
private struct HeaderRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HeaderRowBody(configuration: configuration)
    }
}

private struct HeaderRowBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hovering = false

    var body: some View {
        let highlighted = hovering || configuration.isPressed
        configuration.label
            .environment(\.menuRowHighlighted, highlighted)
            .background {
                if highlighted { MenuSelection().clipShape(RoundedRectangle(cornerRadius: Studio.Radius.control)) }
            }
            .onHover { hovering = $0 }
    }
}

/// What AppKit draws under a highlighted menu item: the selection material,
/// emphasised, in the accent colour the menu's own items take.
struct MenuSelection: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .selection
        view.blendingMode = .withinWindow
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension EnvironmentValues {
    /// A header row is highlighted: its words take the selected item's colour.
    @Entry var menuRowHighlighted = false
}

/// A header row's ink, or the selected menu item's while it is highlighted.
private struct MenuInk: ViewModifier {
    let ink: AnyShapeStyle
    @Environment(\.menuRowHighlighted) private var highlighted

    init(_ ink: some ShapeStyle) { self.ink = AnyShapeStyle(ink) }

    func body(content: Content) -> some View {
        content.foregroundStyle(highlighted ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor)) : ink)
    }
}

/// What the header's state line says, and whether it is something wrong.
/// A take first, then a passing message, then what stops dictation, then
/// the model. Never "Ready" over a row that says dictation cannot work.
enum HeaderLine {
    /// The model, as far as the state line is concerned: only its absence.
    enum Model: Equatable {
        case ready
        /// No model yet, its first load under way.
        case loading
        /// No model yet, its weights arriving; how much of them, when known.
        case downloading(Double?)
        /// No model at all: the first load failed.
        case failed
    }

    /// Pure. `blocker` is the title of a problem that stops dictation;
    /// `sticky`, Sticky Keys on, when the key is tapped rather than held.
    static func line(
        key: String, recording: Bool, transcribing: Bool, handsFree: Bool, message: String?,
        waitingForPermission: Bool, blocker: String?, model: Model, sticky: Bool = false
    ) -> (text: String, attention: Bool) {
        let use = sticky ? "tap" : "hold"
        if transcribing { return ("Transcribing…", false) }
        if recording {
            return (handsFree ? "Hands-free · tap \(key) to finish" : "Listening · release \(key) to finish", false)
        }
        if let message { return (message, false) }
        if waitingForPermission { return ("Waiting for permission…", false) }
        if let blocker { return ("Not ready · \(blocker)", true) }
        switch model {
        case .failed: return ("Not ready · the model did not load", true)
        case .downloading(let fraction?): return ("Downloading the speech model · \(ModelStatus.percent(fraction))", false)
        case .downloading(nil): return ("Downloading the speech model · \(use) \(key) to dictate", false)
        case .loading: return ("Getting ready · \(use) \(key) to dictate", false)
        case .ready: return ("Ready · \(use) \(key) to dictate", false)
        }
    }

    /// The Model row: which model it names, and the note beside it. The
    /// one loading while it loads; then the one that transcribes — after a
    /// failed swap that is the old one, and the failure is the row under
    /// the header, not this one. Pure.
    static func modelRow(
        active: String?, loading: String?, failed: String?, chosen: String, downloading: Bool, fraction: Double?
    ) -> (id: String, note: String?) {
        if let loading {
            return (loading, downloading ? fraction.map(ModelStatus.percent) ?? "Downloading…" : "Loading…")
        }
        if let active {
            // Loading and failure notes outrank this one; a model that is
            // running gets said which one it is.
            return (active, OMLX.name(in: active) == nil ? nil : ModelNote.viaOMLX)
        }
        if let failed { return (failed, ModelNote.failed) }
        return (chosen, nil)
    }

    /// The line as VoiceOver says it: its "·" a pause, not "middle dot". Pure.
    static func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: " · ", with: ", ")
    }

    /// A device name short enough that the line still ends in its fix.
    static let longestDevice = 28

    /// A take that heard nothing, by the device it ran on.
    static func silence(device: String) -> String {
        let name = device.count > longestDevice ? device.prefix(longestDevice - 1) + "…" : device
        return "No audio from \(name) · check the mic and mute"
    }
}

/// A switch in the menu: on or off, and why it cannot move when it cannot.
struct MenuToggle: Equatable {
    let on: Bool
    let enabled: Bool
    let note: String?

    static let proNote = "A Pro feature"
    static let restartNote = "Pro turns on when HoldFn restarts"

    /// Off and locked, saying why, when this run is not Pro: what a take
    /// does, not what the licence now says.
    private static func locked(_ proAfterRestart: Bool) -> MenuToggle {
        MenuToggle(on: false, enabled: false, note: proAfterRestart ? restartNote : proNote)
    }

    /// Pure.
    static func preview(pro: Bool, proAfterRestart: Bool, overlay: Bool, on: Bool) -> MenuToggle {
        guard pro else { return locked(proAfterRestart) }
        guard overlay else { return MenuToggle(on: on, enabled: false, note: "Shown in the recording overlay, which is off") }
        return MenuToggle(on: on, enabled: true, note: nil)
    }

    /// Pure.
    static func fillers(pro: Bool, proAfterRestart: Bool, on: Bool) -> MenuToggle {
        pro ? MenuToggle(on: on, enabled: true, note: nil) : locked(proAfterRestart)
    }
}

/// Start Dictation in the menu: its title, and why it cannot start when it
/// cannot. Stopping is never held back.
enum DictationItem {
    /// Pure. `blocker` is the title of a problem that stops dictation from
    /// the menu (`MenuProblem.blocksMenuDictation`).
    static func state(recording: Bool, transcribing: Bool = false, blocker: String?)
        -> (title: String, enabled: Bool, note: String?)
    {
        if stops(recording: recording, transcribing: transcribing) { return ("Stop Dictation", true, nil) }
        return ("Start Dictation", blocker == nil, blocker)
    }

    /// The item ends a take that is listening. One transcribing, or waiting
    /// for the model, is past that: the key can already start the next, and
    /// so can the item — Stop Dictation then did nothing. Pure.
    static func stops(recording: Bool, transcribing: Bool) -> Bool {
        recording && !transcribing
    }
}

enum ModelNote {
    static let failed = "Did not load"
    /// Beside a model served by oMLX rather than downloaded: the same
    /// weights under a similar name are HoldFn's own, and which of the two
    /// transcribes is the one thing the menu must never leave to guesswork.
    static let viaOMLX = "via oMLX"
}

enum MicrophoneNote {
    /// Its own column, never cut: inside the name, a middle truncation made
    /// "Chosen microp…· not connected" of it.
    static let missing = "Not connected"
}

/// The last take's row: its opening words, and how it ended.
enum LastTakeRow {
    /// The opening words, quoted, cut at a word near `limit` characters.
    static func title(_ transcript: String, limit: Int = 42) -> String {
        let flat = transcript.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return "“\(flat)”" }
        let cut = flat.prefix(limit)
        let words = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return "“\(words.trimmingCharacters(in: .punctuationCharacters))…”"
    }

    /// How the take ended, in the words of the take's own outcome. Without
    /// one — a transcript kept from an earlier run — it is just the last.
    static func outcome(_ outcome: TakeOutcome?) -> String {
        switch outcome {
        case nil: return "Last transcript"
        case .typed: return "Typed"
        case .copiedFocusMoved: return "Copied because focus moved"
        case .copiedBlocked(let app): return "Copied, \(app) was blocking typing"
        case .copiedFailed: return "Copied, typing failed"
        case .copiedNotEditable: return "Copied, no text field was focused"
        }
    }

    static func subtitle(_ outcome: TakeOutcome?) -> String {
        "\(Self.outcome(outcome)) · click to copy"
    }

    /// Copy Last Transcript's word in the pill: "copied" only when the
    /// pasteboard took it.
    static func copyNotice(copied: Bool) -> String {
        copied ? "Last transcript copied · ⌘V to paste" : "Couldn’t copy the last transcript"
    }
}
