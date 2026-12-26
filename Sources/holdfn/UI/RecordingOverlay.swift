import AppKit
import SwiftUI
import Synchronization

/// The pill: a borderless, click-through panel just under the caret, or at the
/// bottom of the screen holding the focused window when the app does not say
/// where its caret is. Driven by `TakeSession`.
///
/// It never takes focus, never accepts a click, and is never the target of the
/// text: everything it says is about the take, and recovery lives in the menu.
@MainActor
final class RecordingOverlay {
    enum State: Equatable {
        case hidden
        case recording(key: String)
        case handsFree(key: String, stopPhrase: String?)
        case transcribing
        /// The take is over but the speech model is still downloading or
        /// loading, so the transcript waits for it.
        case waitingForModel
        /// The transcript is being rewritten before it is typed, by the
        /// style's name ("As email…"). `escape`: Esc is held for it, and
        /// types it as spoken.
        case rephrasing(String, escape: Bool)
        /// Nothing was typed, and why. Shown briefly, then the pill goes.
        case failed(String)
        /// Why the transcript was not typed, and where it went instead
        /// ("Focus moved · copied, ⌘V").
        case ready(String)
        /// A word outside a take: what Copy Last Transcript did.
        case notice(String)
        /// Something worth knowing once, after a take that worked.
        case tip(String)
    }

    /// The panel: wider and taller than the pill ever gets, so the pill can
    /// grow and cast its shadow inside it without the window resizing.
    nonisolated static let stage = CGSize(width: 600, height: 132)
    /// From the stage's edge to the pill: room for the shadow.
    nonisolated static let inset: CGFloat = 26
    /// The tallest the pill gets: two lines of preview over the helper.
    nonisolated static let tallest: CGFloat = 80
    /// One spring for appearing, resizing and changing state; no bounce, so
    /// nothing overshoots while words are arriving.
    static let spring = Animation.spring(duration: 0.2, bounce: 0)
    /// Exit is faster than entry, and only a fade.
    static let exit = Animation.easeOut(duration: 0.12)

    private var window: NSPanel?
    private let model = OverlayModel()
    /// The next-runloop hop that animates the pill in. Cancelled by `hide()`,
    /// so a release inside the same turn cannot bring it back.
    private var appearing: DispatchWorkItem?
    /// The pending `orderOut`, or the auto-hide of a brief state. Cancelled by
    /// `show()`: a quick re-press used to lose the pill for a whole take to an
    /// `orderOut` scheduled by the previous one.
    private var leaving: DispatchWorkItem?
    /// Last words that arrived while the pill held a take, oldest first,
    /// each made when it is shown (`showWhenFree`).
    private var waiting: [@MainActor () -> State?] = []
    /// Which audio levels reach the bars (`LevelGate`). Asked on the
    /// capture queue, set here as the pill shows and goes.
    nonisolated private let levelGate = Mutex(LevelGate())

    /// What the pill shows, or last showed.
    var state: State { model.state }

    /// A take's microphone is open, pill or no pill — set by `TakeSession`.
    /// A last word waits until it closes: VoiceOver reading it out, or the
    /// person reading it aloud, would land in the take.
    var micOpen: () -> Bool = { false }

    func show(_ state: State) {
        appearing?.cancel()
        leaving?.cancel()
        ensureWindow()
        guard let window else { return }
        levelGate.withLock { $0.open = state.isListening }
        // The bars go down to rest as the mic closes, rather than freeze.
        if !state.isListening { withAnimation(Self.exit) { model.settle() } }
        // A new take starts clean, whether it opens listening or locked
        // hands-free from the menu; listening to hands-free is the same take.
        if state.isListening, !(window.isVisible && model.shown && model.state.isListening) { model.reset() }
        model.increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        place(window)
        guard !window.isVisible else {
            // Already up, or fading out: retarget from wherever it is.
            model.state = state
            if !model.shown { withAnimation(Self.spring) { model.shown = true } }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            model.state = state
            model.shown = false
            model.rise = 4
        }
        window.orderFrontRegardless()
        // On the next turn, so SwiftUI has laid the pill out invisible first
        // and has something to animate from.
        let appear = DispatchWorkItem { [model] in
            withAnimation(Self.spring) {
                model.shown = true
                model.rise = 0
            }
        }
        appearing = appear
        DispatchQueue.main.async(execute: appear)
    }

    /// Fade out, then take the window down. The content stays as it was: the
    /// exit used to flip the spinner back to the bars while it faded.
    func hide() {
        appearing?.cancel()
        leaving?.cancel()
        levelGate.withLock { $0.open = false }
        guard let window, window.isVisible else {
            showWaiting()
            return
        }
        withAnimation(Self.exit) {
            model.shown = false
            model.settle()
        }
        let orderOut = DispatchWorkItem { [weak self, weak window] in
            window?.orderOut(nil)
            self?.showWaiting()
        }
        leaving = orderOut
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: orderOut)
    }

    /// A last word — a failure, or where the transcript went — then the pill
    /// goes on its own. A new take's `show` cancels the countdown.
    func flash(_ state: State, for seconds: Double) {
        show(state)
        let done = DispatchWorkItem { [weak self] in self?.hide() }
        leaving = done
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: done)
    }

    /// Say, in the pill and while the key is still held, that the mic is not
    /// delivering. Cleared by the first buffer that carries any signal.
    func showWarning(_ text: String) {
        model.warning = text
    }

    /// Say, under the live words, what else the held key can do. Cleared by
    /// the next take.
    func showHint(_ text: String) {
        model.hint = text
    }

    /// Say, while listening and until the device sends its first signal,
    /// that a borrowed headset is still switching to its microphone: speech
    /// before then is lost. nil once it is listening.
    func showConnecting(_ device: String?) {
        if model.connecting != device { model.connecting = device }
    }

    /// A short notice in the pill outside a take, e.g. after Copy Last
    /// Transcript from the menu. Shown with the pill switched off too: it is
    /// rare, and the only sign that what was asked for happened.
    func showNotice(_ text: String) {
        showWhenFree { .notice(text) }
    }

    /// A last word — a notice, or an earlier take's outcome — now, or, while
    /// the pill holds a take that is still going or a take's mic is open,
    /// as soon as that take is done: never over it, never into the mic, and
    /// never lost. `make` runs when it is shown, so
    /// it can say what is true then; nil shows nothing. With the pill
    /// switched off it is shown all the same, briefly.
    func showWhenFree(_ make: @escaping @MainActor () -> State?) {
        if micOpen() || (window?.isVisible == true && model.shown && model.state.isTake) {
            waiting.append(make)
            return
        }
        if let state = make() { say(state) }
    }

    private func say(_ state: State) {
        if let seconds = state.lingers { flash(state, for: seconds) }
        if let spoken = state.spoken { Self.announce(spoken) }
    }

    /// The pill is free: the oldest waiting word that still has something to
    /// say. The rest follow as each one goes.
    private func showWaiting() {
        guard !micOpen() else { return }
        while !waiting.isEmpty {
            if let state = waiting.removeFirst()() {
                say(state)
                return
            }
        }
    }

    /// While waiting for the model: how much of it is on disk, 0...1, or nil
    /// when that is not known.
    func showProgress(_ fraction: Double?) {
        if model.downloaded != fraction { model.downloaded = fraction }
    }

    /// Push a new audio level (0…~1). Safe to call from any thread. Only
    /// the levels `LevelGate` lets through reach the main thread.
    nonisolated func pushLevel(_ level: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let level = levelGate.withLock({ $0.take(level, now: now) }) else { return }
        Task { @MainActor in
            self.model.pushLevel(level)
        }
    }

    /// Which audio levels reach the bars: none while the pill is not
    /// showing them — switched off, a notice, the moment before it appears —
    /// and, while it is, the loudest of every 1/16 s: sixteen a second,
    /// inside the spec's 12 to 20. One per buffer, 94 a second, redrew the
    /// whole pill each time, and with the window off screen kept its bars
    /// animating at a full core; thirty a second flickered.
    /// Pure, so `selftest` can drive it.
    struct LevelGate {
        static let interval = 1.0 / 16
        /// Opening or closing starts afresh: nothing held from before.
        var open = false {
            didSet {
                loudest = 0
                sent = -.infinity
            }
        }
        private var loudest: Float = 0
        private var sent = -Double.infinity

        /// The level to show now, on the uptime clock, or nil to show none.
        mutating func take(_ level: Float, now: Double) -> Float? {
            guard open else { return nil }
            loudest = max(loudest, level)
            guard now - sent >= Self.interval else { return nil }
            sent = now
            defer { loudest = 0 }
            return loudest
        }
    }

    /// Push a live transcript hypothesis. Safe to call from any thread. The
    /// pill keeps the newest words and grows to fit them.
    nonisolated func pushLiveText(_ text: String) {
        Task { @MainActor in
            self.model.setPreview(text)
        }
    }

    /// Say it to VoiceOver. Called for every take, pill or no pill.
    ///
    /// What is said within `gathered` of it goes with it, as one: two
    /// high-priority announcements back to back cut each other off —
    /// "Typed" and the notice that waited for the pill to go, say.
    static func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        saying.append(text)
        guard saying.count == 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + gathered) {
            MainActor.assumeIsolated {
                let text = joined(saying)
                saying = []
                NSAccessibility.post(
                    element: NSApp as Any, notification: .announcementRequested,
                    userInfo: [
                        .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
                    ])
            }
        }
    }

    /// Longer than the pill's fade, after which a waiting word is said.
    nonisolated static let gathered: Double = 0.3
    private static var saying: [String] = []

    /// One sentence after another. Pure, so `selftest` can drive it.
    nonisolated static func joined(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.map { $0.last.map(".!?…".contains) == true ? $0 : $0 + "." }.joined(separator: " ")
    }

    /// Debug: print render diagnostics and cache the pill's content view to a
    /// PNG so the overlay can be inspected headlessly (see `overlay-test`).
    func debugSnapshot(to path: String) {
        guard let window, let view = window.contentView else {
            FileHandle.standardError.write(Data("overlay snapshot: no window/content\n".utf8))
            return
        }
        let d = "overlay: visible=\(window.isVisible) frame=\(window.frame) "
            + "state=\(model.state) preview=\(model.preview.count) chars\n"
        FileHandle.standardError.write(Data(d.utf8))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    /// The pill's view, at stage size. Forced dark: the capsule is graphite in
    /// both appearances, and in light mode the system spinner drew dark on it.
    static func host(for model: OverlayModel) -> NSView {
        let host = NSHostingView(rootView: OverlayPill(model: model))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: stage)
        return host
    }

    private func ensureWindow() {
        if window != nil { return }
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.stage),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The pill draws its own single shadow; a window shadow would trace
        // the transparent stage.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)

        let host = Self.host(for: model)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        window = panel
    }

    /// Asked at each state change, never per frame.
    private func place(_ window: NSPanel) {
        let screens = NSScreen.screens.map(\.visibleFrame)
        let fallback = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let spot = Self.placement(anchors: FocusTarget.anchors(), screens: screens, fallback: fallback)
        window.setFrameOrigin(spot.origin)
        // The window jumped there: so does the pill inside it.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if model.hangsFromTop != spot.hangsFromTop { model.hangsFromTop = spot.hangsFromTop }
            if model.lead != spot.lead { model.lead = spot.lead }
        }
    }

    // MARK: - Geometry, pure so `selftest` can drive it

    struct Placement: Equatable {
        /// The panel's origin, screen coordinates.
        var origin: CGPoint
        /// The pill hangs from the stage's top edge and grows downward, away
        /// from the line above it; otherwise it stands on the bottom edge.
        var hangsFromTop: Bool
        /// Under a caret: where in the stage the pill's leading edge wants
        /// to be (`pillX`), so it grows rightward, the way the text will.
        /// nil: centred.
        var lead: CGFloat? = nil
    }

    /// Just below the caret's line, on the caret's screen; above the line
    /// when there is no room below; never over it. Its leading edge stays
    /// put and the bars sit under the caret, so new words grow it rightward
    /// instead of sliding the bars half their width to the left. Without a
    /// caret, the bottom centre of the screen holding the focused window —
    /// not the main screen, which on a wide desk can be a whole display away.
    nonisolated static func placement(
        anchors: FocusTarget.Anchors, screens: [CGRect], fallback: CGRect
    ) -> Placement {
        let gap: CGFloat = 6
        let margin: CGFloat = 8
        if let caret = anchors.caret, let visible = screen(holding: caret, in: screens) {
            let pill = caret.minX - OverlayPill.leading
            let x = stageX(leading: pill - inset, in: visible)
            let lead = pill - x
            let top = caret.minY - gap
            if top - tallest >= visible.minY + margin {
                return Placement(origin: CGPoint(x: x, y: top + inset - stage.height), hangsFromTop: true, lead: lead)
            }
            let bottom = caret.maxY + gap
            if bottom + tallest <= visible.maxY - margin {
                return Placement(origin: CGPoint(x: x, y: bottom - inset), hangsFromTop: false, lead: lead)
            }
        }
        let visible = anchors.window.flatMap { screen(holding: $0, in: screens) } ?? fallback
        return Placement(
            origin: CGPoint(x: stageX(centredOn: visible.midX, in: visible), y: visible.minY + 32 - inset),
            hangsFromTop: false)
    }

    /// The stage's x when centred on `x`, slid back onto the screen.
    private nonisolated static func stageX(centredOn x: CGFloat, in visible: CGRect) -> CGFloat {
        stageX(leading: x - stage.width / 2, in: visible)
    }

    /// The stage's x when it starts at `x`, slid back onto the screen.
    private nonisolated static func stageX(leading x: CGFloat, in visible: CGRect) -> CGFloat {
        guard visible.width > stage.width else { return visible.midX - stage.width / 2 }
        return min(max(x, visible.minX), visible.maxX - stage.width)
    }

    /// The pill's x in the stage, `width` wide, for a `lead` from
    /// `placement`: there, unless that would run it off the stage's
    /// trailing edge — the screen's, once the stage is slid back onto it —
    /// where it grows leftward instead. Never closer than the shadow's room
    /// to either edge.
    nonisolated static func pillX(lead: CGFloat, width: CGFloat) -> CGFloat {
        max(inset, min(lead, stage.width - inset - width))
    }

    private nonisolated static func screen(holding rect: CGRect, in screens: [CGRect]) -> CGRect? {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        if let hit = screens.first(where: { $0.contains(centre) }) { return hit }
        func overlap(_ screen: CGRect) -> CGFloat {
            let shared = screen.intersection(rect)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return screens.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
    }

    /// The newest words of a hypothesis that fit `lines` lines of `width`:
    /// whole words only, with "…" in front once older ones are dropped. Done
    /// here because SwiftUI's head truncation does not apply across lines.
    nonisolated static func trimPreview(
        _ text: String, width: CGFloat, lines: Int = 2, measure: (String) -> CGFloat
    ) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        func fits(_ candidate: [String]) -> Bool {
            lineCount(candidate, width: width, limit: lines, measure: measure) <= lines
        }
        if fits(words) { return words.joined(separator: " ") }
        var kept = 1
        while kept + 1 < words.count, fits(["…"] + words.suffix(kept + 1)) { kept += 1 }
        return (["…"] + words.suffix(kept)).joined(separator: " ")
    }

    /// How many lines a greedy wrap takes — the way the text will be set —
    /// counting no further than one past `limit`.
    nonisolated static func lineCount(
        _ words: [String], width: CGFloat, limit: Int = .max, measure: (String) -> CGFloat
    ) -> Int {
        var lines = words.isEmpty ? 0 : 1
        var line = ""
        for word in words {
            let candidate = line.isEmpty ? word : line + " " + word
            if line.isEmpty || measure(candidate) <= width {
                line = candidate
                continue
            }
            lines += 1
            if lines > limit { return lines }
            line = word
        }
        return lines
    }
}

extension RecordingOverlay.State {
    /// What the pill says: a main line — the live words once there are any —
    /// and a helper under it. `hint`, while listening, takes the place of
    /// how to finish; `connecting`, the device a borrowed headset is still
    /// switching to, takes the place of "Listening" until it sends anything.
    func lines(
        preview: String, hint: String? = nil, downloaded: Double? = nil, connecting: String? = nil
    ) -> (main: String?, helper: String?) {
        let words = preview.isEmpty ? nil : preview
        let connectingLine = connecting.map { "Connecting \($0)…" }
        switch self {
        case .hidden:
            return (nil, nil)
        case .recording(let key):
            let next = hint ?? "release \(key) to finish"
            return words.map { ($0, "Listening · \(next)") }
                ?? (connectingLine ?? "Listening", next.prefix(1).uppercased() + next.dropFirst())
        case .handsFree(let key, let phrase):
            let finish = "tap \(key) to finish" + (phrase.map { " or say “\($0)”" } ?? "")
            return words.map { ($0, "Hands-free · \(finish)") }
                ?? (connectingLine ?? "Hands-free", finish.prefix(1).uppercased() + finish.dropFirst())
        case .transcribing:
            return words.map { ($0, "Transcribing") } ?? ("Transcribing", nil)
        case .waitingForModel:
            // A percentage only while it is measured: the spec's "no
            // percentage without measurable progress".
            let waiting = downloaded.map {
                "Downloading the speech model · \(ModelStatus.percent($0))"
            } ?? "Waiting for the speech model…"
            return words.map { ($0, waiting) } ?? (waiting, nil)
        case .rephrasing(let style, let escape):
            return (style, escape ? "Esc types it as spoken" : nil)
        case .failed(let text), .ready(let text), .notice(let text), .tip(let text):
            return (text, nil)
        }
    }

    /// The pill's accessibility label: the state, not the live words.
    /// While the mic is open only the state's name — the stop phrase, read
    /// out when VoiceOver comes to the pill, would be heard by the
    /// microphone, and could end the take or land in the text.
    func label(connecting: String? = nil) -> String? {
        let (main, helper) = lines(preview: "", connecting: connecting)
        guard let main else { return nil }
        return ([main] + (isListening ? [] : helper.map { [$0] } ?? []))
            .joined(separator: ". ")
            .replacingOccurrences(of: " · ", with: ". ")
            .replacingOccurrences(of: "⌘V", with: "Command V")
    }

    /// What VoiceOver announces as the pill changes: nothing while the mic
    /// is open. Capture is already running and has no echo cancellation, so
    /// "Listening" spoken 120 ms in talked over the first words and landed
    /// in the take. What happened is said once the mic has closed.
    var spoken: String? { isListening ? nil : label() }

    /// The take's last word with `aside` after it, in the one pill: a second
    /// would replace the first. Whole, for VoiceOver: the pill cuts what it
    /// draws (`OverlayModel.fitted`).
    func adding(_ aside: String?) -> Self {
        guard let aside else { return self }
        switch self {
        case .failed(let text): return .failed("\(text) · \(aside)")
        case .ready(let text): return .ready("\(text) · \(aside)")
        default: return self
        }
    }

    /// The mic is open: listening, held or locked hands-free.
    var isListening: Bool {
        switch self {
        case .recording, .handsFree: return true
        default: return false
        }
    }

    /// How long a last word stays before the pill goes on its own; nil for
    /// a state that lasts until the take moves on. "Focus moved · copied,
    /// ⌘V" is the only sign the text was not typed, so it stays long enough
    /// to be read after looking back from the keyboard.
    var lingers: Double? {
        switch self {
        case .ready: return 4
        case .failed: return 3
        case .notice: return 2.5
        // Two lines, read once ever: long enough to read them.
        case .tip: return 5
        default: return nil
        }
    }

    /// The take is still going: listening, or waiting for its text.
    var isTake: Bool {
        switch self {
        case .recording, .handsFree, .transcribing, .waitingForModel, .rephrasing: return true
        default: return false
        }
    }

    /// Where the take is, for `takeStageChanged`; nil for what is not a
    /// take. A typed take has no pill state: `TakeSession` posts that one.
    var stage: TakeStage? {
        switch self {
        case .recording, .handsFree: return .listening
        case .transcribing, .rephrasing: return .transcribing
        case .waitingForModel: return .waitingForModel
        case .ready: return .copied
        case .failed: return .failed
        case .hidden, .notice, .tip: return nil
        }
    }
}

/// The bars' levels, apart from the pill's model: a push redraws the bars,
/// not the whole pill.
@MainActor
final class LevelMeter: ObservableObject {
    @Published var levels: [Float] = Array(repeating: 0, count: OverlayModel.barCount)
}

/// Observable state for the SwiftUI pill.
@MainActor
final class OverlayModel: ObservableObject {
    nonisolated static let barCount = 6
    /// Each bar's share of the level, fixed: the centre ones peak higher.
    /// The bars move with the voice, never with chance.
    private static let envelope: [Float] = [0.55, 0.85, 1.0, 1.0, 0.85, 0.55]
    /// The widest the live words get, and the font they are set and measured
    /// in. Tabular digits, so a percentage counting up keeps its width.
    nonisolated static let previewWidth: CGFloat = 420
    static let previewFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)

    @Published var state: RecordingOverlay.State = .hidden
    let meter = LevelMeter()
    @Published private(set) var preview = ""
    /// The width the live words are set in: their own, up to `previewWidth`.
    /// A flexible frame used to take the full width on the first word.
    @Published private(set) var previewTextWidth: CGFloat = 0
    @Published var warning: String?
    @Published var hint: String?
    /// A borrowed headset still switching to its microphone, by name.
    @Published var connecting: String?
    /// Waiting for the model: how much of it is downloaded, if known.
    @Published var downloaded: Double?
    /// The system's Increase Contrast, read at each show: the environment's
    /// value follows the appearance, and this panel pins its own.
    @Published var increaseContrast = false
    @Published var shown = false
    @Published var rise: CGFloat = 0
    @Published var hangsFromTop = false
    /// Under a caret, where the pill's leading edge wants to be in the
    /// stage (`RecordingOverlay.Placement.lead`); nil centres it.
    @Published var lead: CGFloat?
    /// The level the bars show, 0…1: up at once with the voice, and down
    /// by a fifth each update after it, as Mic Check's meter falls.
    private var level: Double = 0

    /// One level from `LevelGate`, as RMS, on Mic Check's 60 dB scale.
    func pushLevel(_ rms: Float) {
        if rms > 0, warning != nil { warning = nil }
        let heard = SoundCheckView.meterFraction(rms)
        level = heard >= level ? heard : max(heard, level * 0.8)
        meter.levels = Self.envelope.map { $0 * Float(level) }
    }

    /// The bars at rest: the mic has closed.
    func settle() {
        level = 0
        meter.levels = Array(repeating: 0, count: Self.barCount)
    }

    func setPreview(_ raw: String) {
        // Measured a little narrower than it is set, so a rounding difference
        // between this measure and SwiftUI's never adds a third line.
        let text = RecordingOverlay.trimPreview(raw, width: Self.previewWidth - 4, measure: Self.measure)
        let words = text.split(separator: " ").map(String.init)
        let oneLine = RecordingOverlay.lineCount(words, width: Self.previewWidth - 4, measure: Self.measure) <= 1
        preview = text
        previewTextWidth = oneLine ? min(Self.previewWidth, ceil(Self.measure(text)) + 2) : Self.previewWidth
    }

    func reset() {
        settle()
        preview = ""
        previewTextWidth = 0
        warning = nil
        hint = nil
        connecting = nil
        downloaded = nil
    }

    static func measure(_ text: String) -> CGFloat {
        measure(text, font: previewFont)
    }

    static func measure(_ text: String, font: NSFont) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font]).size().width
    }

    /// The width a line of the pill is set in: its own, up to the preview's
    /// measure, past which it wraps. Without it a long failure line set the
    /// pill wider than its panel and was cut off at both ends.
    nonisolated static func wrapWidth(_ text: String, measure: (String) -> CGFloat) -> CGFloat {
        min(previewWidth, ceil(measure(text)) + 2)
    }

    /// Whether the pill's two lines hold `text`, each "·" kept at the end of
    /// its line as the pill sets it.
    static func fits(_ text: String) -> Bool {
        let words = text.replacingOccurrences(of: " · ", with: "\u{00A0}· ").split(separator: " ").map(String.init)
        return RecordingOverlay.lineCount(words, width: previewWidth - 4, limit: 2) { measure($0) } <= 2
    }

    /// `text` cut to fit: the last long part first, which is Rephrase's
    /// reason when there is one, so where the take went stays. Never the
    /// part that names Parakeet: the pill would cut that one off the end.
    static func fitted(_ text: String) -> String {
        var parts = text.components(separatedBy: " · ")
        while !fits(parts.joined(separator: " · ")),
              let long = parts.lastIndex(where: { $0.count > 20 && !$0.hasSuffix("used Parakeet") }) {
            parts[long] = RephraseFallback.clipped(parts[long], to: parts[long].count - 1)
        }
        return parts.joined(separator: " · ")
    }
}

struct OverlayPill: View {
    @ObservedObject var model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    /// The pill's own blue, Ocean's ink on graphite, whatever the theme: the
    /// hub says the overlay is unaffected by it, and a state that changes
    /// colour with a preference is not a state.
    static let ink = Color(hex: Studio.Theme.ocean.inkDark)
    static let helperFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    static let warningFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    /// From the capsule's ends to what is in it, whatever the glyph: the
    /// glyph's column is its own width. The trailing pad is 2 pt less,
    /// because every line is set 2 pt wider than its words (`wrapWidth`).
    nonisolated static let leading: CGFloat = 16
    nonisolated static let trailing: CGFloat = leading - 2

    private var strongEdge: Bool { contrast == .increased || model.increaseContrast }

    var body: some View {
        let lead = model.lead ?? 0
        return capsule
            // One layer as it fades: the shadow under the fill showed
            // through it mid-fade.
            .compositingGroup()
            .opacity(model.shown ? 1 : 0)
            .offset(y: reduceMotion ? 0 : model.rise)
            .alignmentGuide(.leading) { -RecordingOverlay.pillX(lead: lead, width: $0.width) }
            .padding(.vertical, RecordingOverlay.inset)
            .frame(
                width: RecordingOverlay.stage.width, height: RecordingOverlay.stage.height,
                alignment: Alignment(
                    horizontal: model.lead == nil ? .center : .leading, vertical: model.hangsFromTop ? .top : .bottom))
            .environment(\.colorScheme, .dark)
    }

    private var capsule: some View {
        let (main, helper) = model.state.lines(
            preview: model.preview, hint: model.hint, downloaded: model.downloaded, connecting: model.connecting)
        // One helper line, whose words change: two, swapped, stood on top
        // of each other while the spring ran.
        let under = model.warning.flatMap { isListening ? ($0, Self.warningFont, Studio.errorInk) : nil }
            ?? helper.map { ($0, Self.helperFont, Studio.textSecondary) }
        return HStack(spacing: 12) {
            // Both glyphs in one place while one gives way to the other.
            ZStack { glyph }.frame(height: 22)
            Rectangle()
                .fill(Color.white.opacity(strongEdge ? 0.4 : 0.14))
                .frame(width: strongEdge ? 1 : 0.5, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                if let main { mainLine(main) }
                if let under { helperLine(under.0, font: under.1, colour: under.2) }
            }
            .lineLimit(2)
        }
        .padding(.leading, Self.leading)
        .padding(.trailing, Self.trailing)
        .padding(.vertical, 11)
        .frame(minHeight: 44)
        // Words wider than the capsule as it grows stay inside it.
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .circular))
        .background(Machined(strong: strongEdge))
        .fixedSize()
        .animation(reduceMotion ? nil : RecordingOverlay.spring, value: model.state)
        .animation(reduceMotion ? nil : RecordingOverlay.spring, value: model.previewTextWidth)
        .animation(reduceMotion ? nil : RecordingOverlay.spring, value: model.connecting)
        .animation(reduceMotion ? nil : RecordingOverlay.spring, value: model.warning)
        .animation(reduceMotion ? nil : RecordingOverlay.spring, value: model.hint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.state.label(connecting: model.connecting) ?? "")
    }

    private var isListening: Bool { model.state.isListening }

    private var isHandsFree: Bool {
        if case .handsFree = model.state { return true }
        return false
    }

    /// The lock, beside whichever line says "Hands-free": the main line
    /// until words arrive, then the helper under them.
    private func lock(_ size: CGFloat) -> some View {
        Image(systemName: "lock.fill").font(.system(size: size, weight: .semibold))
    }

    @ViewBuilder
    private func mainLine(_ text: String) -> some View {
        let isWords = !model.preview.isEmpty && text == model.preview
        let drawn = isWords ? text : OverlayModel.fitted(text)
        let working = model.state == .transcribing || model.state == .waitingForModel
        HStack(spacing: 5) {
            if isHandsFree, !isWords { lock(11) }
            // The live words are measured as they arrive; anything else —
            // a failure naming a long device — wraps at the same measure,
            // with each "·" kept at the end of its line, not starting one.
            Text(isWords ? drawn : drawn.replacingOccurrences(of: " · ", with: "\u{00A0}· "))
                .font(Font(OverlayModel.previewFont))
                .monospacedDigit()
                // New words replace the old at once: crossfaded, the two
                // stood at two x positions while the pill grew.
                .contentTransition(.identity)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                    width: isWords
                        ? model.previewTextWidth : OverlayModel.wrapWidth(drawn) { OverlayModel.measure($0) },
                    alignment: .leading)
        }
        .foregroundStyle(working && isWords ? Studio.textSecondary : Studio.textPrimary)
        .frame(minHeight: 20)
    }

    /// One line, middle-truncated at the preview's measure: the pill has no
    /// room for a second helper line under two lines of words, and a device
    /// name keeps both its ends.
    private func helperLine(_ text: String, font: NSFont, colour: Color) -> some View {
        HStack(spacing: 4) {
            if isHandsFree, !model.preview.isEmpty { lock(9) }
            Text(text)
                .font(Font(font))
                .monospacedDigit()
                .contentTransition(.identity)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(
                    width: OverlayModel.wrapWidth(text) { OverlayModel.measure($0, font: font) },
                    alignment: .leading)
        }
        .foregroundStyle(colour)
    }

    /// One glyph out, then the next in, inside the state's spring: the
    /// bars and the spinner crossfaded through each other.
    private static let swap = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.1).delay(0.08)),
        removal: .opacity.animation(.easeOut(duration: 0.08)))

    @ViewBuilder
    private var glyph: some View {
        switch model.state {
        case .hidden, .recording, .handsFree:
            Waveform(meter: model.meter).transition(Self.swap)
        case .transcribing, .waitingForModel, .rephrasing:
            Spinner().transition(Self.swap)
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Studio.errorInk)
                .transition(Self.swap)
        case .tip:
            Image(systemName: "info.circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Self.ink)
                .transition(Self.swap)
        case .ready, .notice:
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Self.ink)
                .transition(Self.swap)
        }
    }
}

/// The capsule as a machined part: the Studio surface, a faint light from
/// above, a dark outer edge that holds the shape on a light page, a white
/// ring just inside it that holds it on a dark one, and one soft shadow.
/// Circular corners: a continuous corner at half the height strokes a stray
/// straight sliver at each end of the capsule.
///
/// The ring is a full point at 30 %: on a page the colour of the pill itself
/// — a dark editor, a dark chat — it is the only edge there is, and it has
/// to make 3:1 there (measured in renders: 3.4:1, and 4.2:1 on a near-black
/// page). The half-point ring at 12 % it replaces made 1.8:1, and less at 1x.
///
/// `strong` is Increase Contrast: a full-point outer edge and a brighter ring.
private struct Machined: View {
    let strong: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .circular)
        shape.fill(Studio.surface)
            .shadow(color: .black.opacity(0.28), radius: 16, x: 0, y: 6)
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(0.06), .white.opacity(0)], startPoint: .top, endPoint: .center)))
            .overlay(shape.strokeBorder(Color.black.opacity(strong ? 0.9 : 0.5), lineWidth: strong ? 1 : 0.5))
            .overlay(
                shape.inset(by: strong ? 1 : 0.5)
                    .strokeBorder(Color.white.opacity(strong ? 0.55 : 0.3), lineWidth: 1))
    }
}

/// No animation between levels: sixteen a second move the bars on their
/// own, and a 90 ms ease per bar kept the main thread busy. Each bar is
/// set at its height, never scaled to it, so its ends stay round; at rest
/// a bar is a dot.
private struct Waveform: View {
    @ObservedObject var meter: LevelMeter
    static let bar: CGFloat = 2.5
    static let height: CGFloat = 22

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(0..<OverlayModel.barCount, id: \.self) { i in
                Capsule()
                    .fill(OverlayPill.ink)
                    .frame(width: Self.bar, height: max(Self.bar, Self.height * CGFloat(meter.levels[i])))
            }
        }
        .frame(height: Self.height)
    }
}

/// Eight dots, the brightest one stepping round ten times a second. Drawn
/// rather than a system `ProgressView`, whose colour follows an appearance
/// this capsule does not have. It exists only while transcribing, so nothing
/// keeps drawing once the take is over.
private struct Spinner: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate * 10) % 8
            Canvas { ctx, size in
                let radius = min(size.width, size.height) / 2 - 2
                for i in 0..<8 {
                    let angle = Double(i) / 8 * 2 * .pi - .pi / 2
                    let behind = Double((step - i + 8) % 8)
                    let dot = CGRect(
                        x: size.width / 2 + cos(angle) * radius - 1.6,
                        y: size.height / 2 + sin(angle) * radius - 1.6, width: 3.2, height: 3.2)
                    ctx.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.95 - behind * 0.1)))
                }
            }
        }
        .frame(width: 20, height: 20)
    }
}
