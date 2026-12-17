import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hid
import Foundation

/// Watches a single modifier key (default: Fn) and emits recording start/stop
/// edges. Two modes, so callers only ever see start/stop:
///   - hold-to-talk: fn down starts, fn up stops (the default)
///   - sticky hold: fn plus a latch key locks the mic open hands-free —
///     release everything and keep talking; the next fn tap stops. Adding the
///     latch while already holding fn upgrades the hold to locked.
///
/// The latch used to be hardwired to shift and was never mentioned anywhere in
/// the app, so it existed and nobody knew. It is a setting now, and a Pro
/// feature: `latch` is nil when sticky hold is off or unlicensed, and the
/// state machine then never reaches `.locked`.
/// Requires Accessibility permission. If the tap fails to register, callers
/// will see an error from `start()`.
final class HotkeyMonitor {
    enum Event { case pressed, released }
    enum HotkeyError: Error { case tapCreateFailed, inputMonitoringDenied }

    /// The modifier we treat as push-to-talk. Settable so the menu can change
    /// it without restarting the daemon; the state resets so a half-finished
    /// take on the old key cannot leak into the new one.
    var hotkey: Hotkey {
        didSet {
            guard hotkey != oldValue else { return }
            state = State()
            active = hotkey
        }
    }
    /// What a take is for, by the key that began it.
    enum Intent: Equatable, Sendable { case dictate, rephrase, command, translate }

    /// A key of its own for Rephrase and for Command Mode: held alone, it
    /// starts a take that is rephrased, or that is a command — the same as
    /// holding the push-to-talk key with that modifier, for keyboards and
    /// hands that would rather press one key. Nil when not set. Settable
    /// live, like `hotkey`; never one that shares a flag with another
    /// (`FunctionKeys.conflict`).
    var rephraseKey: Hotkey? {
        didSet { if rephraseKey != oldValue, active == oldValue { state = State(); active = hotkey } }
    }
    var commandKey: Hotkey? {
        didSet { if commandKey != oldValue, active == oldValue { state = State(); active = hotkey } }
    }
    /// Translate's, alike: its take is translated into the Write in
    /// language, even with Translate every take off.
    var translateKey: Hotkey? {
        didSet { if translateKey != oldValue, active == oldValue { state = State(); active = hotkey } }
    }

    /// The key driving the take, or that will: the push-to-talk key unless
    /// a function key began the one open now.
    private(set) var active: Hotkey = .default
    /// What the open take is for (`Intent`).
    private(set) var intent: Intent = .dictate

    /// Told once a function key has begun a take, after `.pressed`.
    var onIntent: ((Intent) -> Void)?

    /// Every key that can begin a take, with what it begins. Pure.
    static func keys(hotkey: Hotkey, rephrase: Hotkey?, command: Hotkey?, translate: Hotkey? = nil) -> [(Hotkey, Intent)] {
        [(hotkey, .dictate)]
            + [rephrase.map { ($0, .rephrase) }, command.map { ($0, .command) }, translate.map { ($0, .translate) }]
            .compactMap { $0 }
    }

    /// The key an event of `keyCode` begins a take with, while none is open:
    /// a function key going down, otherwise the push-to-talk key. Pure.
    static func starter(
        keyCode: Int64, flags: CGEventFlags, hotkey: Hotkey, rephrase: Hotkey?, command: Hotkey?, translate: Hotkey? = nil
    ) -> (Hotkey, Intent) {
        keys(hotkey: hotkey, rephrase: rephrase, command: command, translate: translate).dropFirst()
            .first { ($0.0.isCombo || $0.0.keyCode == keyCode) && flags.contains($0.0.flag) } ?? (hotkey, .dictate)
    }

    /// The key that latches a take open, or nil when sticky hold is off.
    /// Settable live, like `hotkey`.
    var latch: LatchKey? {
        didSet {
            guard latch != oldValue else { return }
            // A take latched under the old key must not survive the change:
            // the key that would end it is gone.
            if state.mode == .locked { state = State() }
        }
    }

    /// Set to record the next key instead of acting on it.
    ///
    /// Recording reuses this tap rather than opening a second one: this one is
    /// already running and already carries the Input Monitoring grant, and a
    /// settings window that has to ask for a permission before it can offer a
    /// choice is a settings window nobody gets through.
    ///
    /// It listens once every modifier is up: VoiceOver presses Record a Key
    /// with Control-Option-Space, and the Control or Option let go last was
    /// once recorded as "the key you chose" (`capture`).
    var onCapture: ((Captured) -> Void)? {
        didSet { capture = Capture(ready: Self.held(CGEventSource.flagsState(.combinedSessionState)).isEmpty) }
    }
    private var capture = Capture()

    /// Waiting for the key to record.
    var isCapturing: Bool { onCapture != nil }

    /// Stop waiting. Every way out of recording calls this — Cancel, Esc,
    /// another pane, the window closing — because a capture left armed takes
    /// the next modifier pressed anywhere, the ⌘ of a ⌘W included, as the new
    /// key.
    func cancelCapture() { onCapture = nil }

    /// Sticky Keys is on (`StickyKeys`): a tapped modifier stays down until
    /// the next key, so the release a held take waits for never comes. A
    /// tap then starts a take, locked open, and the key's next event ends
    /// it (`step`). Read by `readSticky`.
    private(set) var sticky = false
    /// What `readSticky` reads; a stand-in in `selftest`.
    var stickyKeysOn: () -> Bool = { StickyKeys.isOn }
    private var stickyReadAt: TimeInterval?

    /// How long a reading of Sticky Keys stands. The key's own events read
    /// it again, and a burst of taps reads it once.
    static let stickyFresh: TimeInterval = 2

    /// Read Sticky Keys again, unless that was under `stickyFresh` ago —
    /// and only with no take open, whose end depends on what the key meant
    /// as it began. At launch, at every check, when HoldFn comes forward,
    /// as the menu shows the key, and as the key's own event arrives: System
    /// Settings and Shift pressed five times turn it on with no word to
    /// anyone else.
    @discardableResult
    func readSticky(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard state.mode == .idle, stickyReadAt.map({ now - $0 >= Self.stickyFresh }) ?? true else { return sticky }
        stickyReadAt = now
        sticky = stickyKeysOn()
        return sticky
    }

    /// Called when the latch locks a take open. Not an `Event`: callers still
    /// see only start and stop, and this is for the menu bar to show it.
    var onLock: (() -> Void)?

    /// Called when another key goes down while the hotkey is held for a
    /// take (not latched): Fn+Delete, Fn+→, Option+L for @ — a chord, not
    /// dictation, and the take is to be dropped. The release that follows
    /// ends nothing.
    var onChord: (() -> Void)?

    /// The flags of each modifier event Rephrase may read its modifier from
    /// (`modifierCounts`): flagsChanged only, which the tap already takes,
    /// so no keyDown is read for it. A held take's events come after the
    /// state machine has had them, its own press included; the press that
    /// ends a locked take comes before, while the take can still hear it.
    var onFlags: ((CGEventFlags) -> Void)?

    fileprivate let debug: Bool
    /// Set by `start`. Internal, so `selftest` can listen with no tap.
    var onEvent: ((Event) -> Void)?
    fileprivate var tap: EventTap?
    private var state = State()

    init(hotkey: Hotkey = .default, latch: LatchKey? = nil, debug: Bool = false) {
        self.hotkey = hotkey
        self.latch = latch
        self.debug = debug
        active = hotkey
    }

    func start(onEvent: @escaping (Event) -> Void) throws {
        self.onEvent = onEvent

        let promptKey = "AXTrustedCheckOptionPrompt"  // == kAXTrustedCheckOptionPrompt, which imports as a mutable global
        let trusted = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        if !trusted {
            FileHandle.standardError.write(Data(
                "accessibility not granted — system prompt opened. Grant access, then quit and relaunch holdfn.\n".utf8
            ))
            throw HotkeyError.tapCreateFailed
        }

        // A tap can be created without Input Monitoring and then never receive
        // a single event — the failure mode is silence, not an error, so check
        // it here rather than letting the daemon claim it is listening.
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            FileHandle.standardError.write(Data(
                "input monitoring not granted — the hotkey cannot fire. Grant it in System Settings → Privacy & Security → Input Monitoring, then relaunch holdfn.\n".utf8
            ))
            throw HotkeyError.inputMonitoringDenied
        }

        // flagsChanged drives the state machine (see `handle`). keyDown is
        // taken only to learn that some key went down while the hotkey is
        // held (`keyWentDown`). macOS hands the tap every one; the callback
        // drops it at once unless it carries a modifier that could be the
        // hotkey's (`wantsKeyDown`). One that does has its keycode compared
        // with the hotkey's own and 🌐's, never kept or logged, and what it
        // types is never read. keyUp is not taken at all.
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = EventTap(mask: mask, callback: hotkeyCallback, userInfo: userInfo) else {
            throw HotkeyError.tapCreateFailed
        }
        self.tap = tap
    }

    /// True while a hands-free (fn+shift) take is open.
    var isLocked: Bool { state.mode == .locked }

    /// End a locked take programmatically (e.g. spoken stop phrase) so the
    /// next fn press starts a fresh take instead of acting as the ending tap.
    func endLock() {
        if state.mode == .locked { state.mode = .idle }
    }

    /// A take started from the menu: locked open like a hands-free one, so
    /// a tap of the key ends it — and never starts a second.
    func lockFromMenu() {
        state.mode = .locked
    }

    /// Forget the key: the Mac is going to sleep, locking or switching user,
    /// and the key-up a held take waits for may never arrive — the next
    /// press would be taken for it. The take itself is the session's to end.
    func reset() {
        state = State()
    }

    /// Bring the key state in line with the keyboard after a stretch the tap
    /// may not have seen — waking, or the tap re-enabled. `.released` when
    /// that ends a held take; the caller decides what that take comes to.
    @discardableResult
    func resync(flags: CGEventFlags = CGEventSource.flagsState(.combinedSessionState)) -> Event? {
        Self.resync(state: &state, hotkey: active, flags: flags)
    }

    /// Whether a keyDown is any of HoldFn's business, asked in the tap
    /// callback before anything else is read from it. Only with the hotkey's
    /// modifier down — a chord's second key carries its flag — or, while Record
    /// a Key waits, with any modifier down, which is what makes ⌘W a shortcut
    /// rather than ⌘. Everything else, ordinary typing included, is passed on
    /// unread. Pure.
    static func wantsKeyDown(flags: CGEventFlags, hotkey: Hotkey, capturing: Bool, also: [Hotkey] = []) -> Bool {
        capturing ? !held(flags).isEmpty : ([hotkey] + also).contains { flags.contains($0.flag) }
    }

    /// A key went down somewhere. Only that, and its keycode: the event
    /// itself never gets here.
    fileprivate func keyWentDown(_ keyCode: Int64) {
        if onCapture != nil { return Self.captureKeyDown(&capture, keyCode: keyCode) }
        guard Self.isChordKey(keyCode, hotkey: active), Self.chord(state: &state, now: Date())
        else { return }
        if debug { FileHandle.standardError.write(Data("  [chord] a key went down while held — not a take\n".utf8)) }
        onChord?()
    }

    func stop() {
        tap?.remove()
        tap = nil
        onEvent = nil
        state = State()
        active = hotkey
    }

    /// One event from the tap. Internal, not private, so `selftest` can hand
    /// it one.
    func handle(type: CGEventType, event: CGEvent) {
        if debug {
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            FileHandle.standardError.write(
                Data(
                    "  [handle] type=\(type.rawValue) keycode=\(keycode) flags=\(String(event.flags.rawValue, radix: 16)) want=\(hotkey.keyCode) pressed=\(state.isPressed)\n"
                        .utf8
                ))
        }
        guard type == .flagsChanged else { return }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let all = Self.keys(hotkey: hotkey, rephrase: rephraseKey, command: commandKey, translate: translateKey)
        if onCapture != nil || all.contains(where: { $0.0.keyCode == keyCode }) { readSticky() }

        // Recording takes the event instead of the state machine, so the key
        // being chosen cannot also start a take while it is chosen.
        if let done = onCapture {
            guard let captured = Self.capture(&capture, keyCode: keyCode, flags: event.flags, sticky: sticky)
            else { return }
            onCapture = nil
            // A half-finished press of the old key must not survive into the
            // new one.
            state = State()
            done(captured)
            return
        }

        let was = state.mode
        // With no take open and no key down, the key this event is about
        // decides which key the take that may begin answers to.
        if was == .idle, !state.isPressed {
            (active, intent) = Self.starter(
                keyCode: keyCode, flags: event.flags, hotkey: hotkey, rephrase: rephraseKey, command: commandKey,
                translate: translateKey)
        }
        let emitted = Self.step(
            state: &state,
            hotkey: active,
            // Hands-free belongs to the push-to-talk key.
            latch: active == hotkey ? latch : nil,
            keyCode: keyCode,
            flags: event.flags,
            sticky: sticky)
        let counts = Self.modifierCounts(event.flags, hotkey: active, was: was, now: state.mode)
        if counts, was == .locked { onFlags?(event.flags) }
        if let emitted { onEvent?(emitted) }
        if emitted == .pressed, intent != .dictate { onIntent?(intent) }
        if isLocked, was != .locked { onLock?() }
        if counts, was != .locked { onFlags?(event.flags) }
    }

    /// Whether an event's flags may ask for Rephrase. In a held take only
    /// with the hotkey's own flag, the hand still on the key. In a locked
    /// one — the latch, Sticky Keys, the menu — only the press that ends
    /// it: ⌥L for @, ⌥E for €, or ⇧ for a capital typed while it runs asks
    /// for nothing. Pure.
    static func modifierCounts(_ flags: CGEventFlags, hotkey: Hotkey, was: Mode, now: Mode) -> Bool {
        if was == .locked { return now == .idle }
        return now == .holding && flags.contains(hotkey.flag)
    }

    /// The whole hotkey decision, as a pure function of (previous state, key
    /// event). Split out from `handle` so it can be tested without a keyboard,
    /// a window server, or Input Monitoring — everything above this line needs
    /// all three, which is why this logic went unverified for so long.
    struct State: Equatable {
        var isPressed = false
        var mode: Mode = .idle
        /// When the hotkey went down, so the latch can tell a deliberate hold
        /// from a modifier chord.
        var pressedAt: Date?
    }

    enum Mode: Equatable { case idle, holding, locked }

    /// How long the hotkey must already have been held before the latch key
    /// counts as a latch.
    ///
    /// Without it, an ordinary keystroke could open a hands-free take. Typing
    /// `\` on a German keyboard is shift+alt+7 — and alt is a push-to-talk key
    /// people choose — so the chord latched the mic open, and the next press
    /// ended *that* take instead of starting the dictation it was meant to.
    /// From outside it looked like holdfn had stopped transcribing until it
    /// was restarted.
    ///
    /// Chords are over in well under this. Going hands-free means you are
    /// already talking, so the wait costs nothing.
    static let latchDwell: TimeInterval = 0.4

    /// 🌐 on Apple keyboards, which can post a keyDown of its own while
    /// held, depending on what “Press 🌐 key to” is set to.
    static let globeKeyCode: Int64 = 179

    /// Whether a keyDown can make a chord: not one the hotkey itself posts
    /// (its own keycode), and not 🌐/Fn's, or an Fn take would drop itself.
    /// Pure.
    static func isChordKey(_ keyCode: Int64, hotkey: Hotkey) -> Bool {
        keyCode != hotkey.keyCode && keyCode != globeKeyCode && keyCode != Hotkey.default.keyCode
    }

    /// A key pressed just after the hotkey went down for a take — not
    /// latched, when typing alongside a hands-free take is fine — makes it a
    /// chord. The take is dropped, and the hotkey's own release then ends
    /// nothing. Only within `latchDwell` of the press: a chord's second key
    /// follows at once, while a key pressed seconds into a take (Return,
    /// ⌘Tab) is no reason to throw away what was said. Pure.
    static func chord(state: inout State, now: Date = Date()) -> Bool {
        guard state.mode == .holding,
            let pressedAt = state.pressedAt, now.timeIntervalSince(pressedAt) < latchDwell
        else { return false }
        state.mode = .idle
        return true
    }

    /// The keyboard says the hotkey is up: a press the tap still holds is
    /// over, and a held take with it. A key found down is left alone — the
    /// flags cannot say which of a left/right pair it is. Pure.
    static func resync(state: inout State, hotkey: Hotkey, flags: CGEventFlags) -> Event? {
        guard state.isPressed, !flags.contains(hotkey.flag) else { return nil }
        state.isPressed = false
        state.pressedAt = nil
        guard state.mode == .holding else { return nil }
        state.mode = .idle
        return .released
    }

    static func step(
        state: inout State, hotkey: Hotkey, latch: LatchKey? = nil, keyCode: Int64,
        flags: CGEventFlags, sticky: Bool = false, now: Date = Date()
    ) -> Event? {
        if sticky, keyCode == hotkey.keyCode { return stickyStep(state: &state, down: flags.contains(hotkey.flag)) }
        let wasDown = state.isPressed

        // Only the event for our own physical key tells us our key's state —
        // the flag is shared with its left/right twin. Any event that shows
        // the flag clear does prove it is up, though, so honour that too and
        // we can never latch "down" after a missed release. A combination
        // has no key of its own: every modifier event says whether all of
        // it is down.
        if keyCode == hotkey.keyCode || hotkey.isCombo {
            state.isPressed = flags.contains(hotkey.flag)
        } else if !flags.contains(hotkey.flag) {
            state.isPressed = false
        }
        let down = state.isPressed
        if down, !wasDown {
            state.pressedAt = now
        } else if !down {
            state.pressedAt = nil
        }
        // nil latch means sticky hold is off or unlicensed, and `.locked` is
        // then unreachable — the one place the gate has to hold. The dwell is
        // the second: a latch held through a chord is not a latch.
        let held = state.pressedAt.map { now.timeIntervalSince($0) } ?? 0
        let latchDown =
            (latch.map { flags.contains($0.flag) } ?? false) && held >= latchDwell

        switch state.mode {
        case .idle:
            // A fresh press starts capture; with the latch already down it locks.
            if down, !wasDown {
                state.mode = latchDown ? .locked : .holding
                return .pressed
            }
        case .holding:
            // The latch arriving mid-hold upgrades to locked — releasing the
            // hotkey will no longer stop the take.
            if down, latchDown {
                state.mode = .locked
            } else if !down, wasDown {
                state.mode = .idle
                return .released
            }
        case .locked:
            // Any fresh press (with or without the latch) ends the take. The
            // matching release lands in .idle and is ignored.
            if down, !wasDown {
                state.mode = .idle
                return .released
            }
        }
        return nil
    }
}

// MARK: - Sticky Keys and recording a key

extension HotkeyMonitor {
    /// Sticky Keys on: the key's own events, whatever their flag says. The
    /// press that latches the modifier starts a take, locked, since no
    /// release is coming; the key's next event of its own ends it. That is
    /// the next tap whether Sticky Keys locks the key on it (flag still set)
    /// or sends nothing for it (then the tap after, which clears the flag);
    /// or the latch let go by another key. A flag clearing with no take open
    /// — the tap that unlocks a locked key — starts nothing. Pure.
    static func stickyStep(state: inout State, down: Bool) -> Event? {
        defer { state.isPressed = down }
        guard state.mode == .idle else {
            state.mode = .idle
            return .released
        }
        // The flag clearing as a latch ends starts nothing.
        guard down else { return nil }
        state.mode = .locked
        return .pressed
    }

    /// What recording heard: one key on its own, or keys pressed together.
    enum Captured: Equatable {
        case key(Hotkey)
        /// A shortcut with a key that is not a modifier — ⌘W, ⌃⌥→ — not
        /// keys to hold.
        case chord
        /// Not taken, for the reason given.
        case refused(String)

        /// Why it does not become the key, or nil when it does.
        var refusal: String? {
            switch self {
            case .chord: return Hotkey.chordRefusal
            case .refused(let why): return why
            case .key(let key):
                if case .refused(let why) = key.fit { return why }
                return nil
            }
        }
    }

    /// Recording a key, between events.
    struct Capture: Equatable {
        /// Every modifier has been seen up since recording began.
        var ready = false
        /// The key that went down, waiting to be let go on its own.
        var candidate: Hotkey?
        /// A key that is not a modifier went down while it was held, or the
        /// twin of a held modifier (both ⌥ keys).
        var chord = false
        /// Every modifier held since the candidate went down: more than one
        /// makes a combination (`Hotkey(combo:)`).
        var combo: CGEventFlags = []
    }

    /// The modifiers held. Caps Lock is left out: its flag stays set while
    /// it is on, and says nothing about a key being held.
    static func held(_ flags: CGEventFlags) -> [CGEventFlags] {
        Hotkey.modifierMasks.filter { $0 != .maskAlphaShift && flags.contains($0) }
    }

    /// One modifier event while recording. A key is named by the event that
    /// put it down — a release names nothing — and taken once everything is
    /// let go: on its own the key itself, left or right; with other
    /// modifiers alongside, the combination of all of them. A key that is
    /// not a modifier makes it a shortcut (`captureKeyDown`). Caps Lock is
    /// answered at once, because it is never let go; so is any key with
    /// Sticky Keys on, which keeps it down after the tap. Pure.
    static func capture(_ c: inout Capture, keyCode: Int64, flags: CGEventFlags, sticky: Bool = false) -> Captured? {
        let down = held(flags)
        guard c.ready else {
            c.ready = down.isEmpty
            return nil
        }
        if keyCode == capsLockKeyCode {
            // Only Caps Lock switching on is a press of it. VoiceOver can
            // use Caps Lock as its own modifier, and letting go of it after
            // VO-Space pressed Record a Key must not answer for the user.
            guard flags.contains(.maskAlphaShift) else { return nil }
            guard c.candidate == nil else {
                c.chord = true
                return nil
            }
            return .key(Hotkey(captured: keyCode, flag: .maskAlphaShift))
        }
        guard let candidate = c.candidate else {
            guard let flag = down.first else { return nil }
            // A key we know whose own flag is clear was let go, not pressed:
            // Option released with Control still down. Wait for all up.
            if let known = Hotkey.all.first(where: { $0.keyCode == keyCode }), !flags.contains(known.flag) {
                c.ready = false
                return nil
            }
            let key = Hotkey(captured: keyCode, flag: flag)
            guard !sticky else {
                c = Capture(ready: true)
                return down.count > 1 ? .refused(Hotkey.stickyComboRefusal) : .key(key)
            }
            c.candidate = key
            c.combo = union(down)
            return nil
        }
        guard down.isEmpty else {
            // The held key's twin (both ⌥ keys), or a key we have no name
            // for beside it alone: keys that cannot be told apart.
            if keyCode != candidate.keyCode {
                if let known = Hotkey.all.first(where: { $0.keyCode == keyCode }) {
                    if known.flag == candidate.flag { c.chord = true }
                } else if down == [candidate.flag] {
                    c.chord = true
                }
            }
            c.combo.formUnion(union(down))
            return nil
        }
        defer { c = Capture(ready: true) }
        if c.chord { return .chord }
        return held(c.combo).count > 1 ? .key(Hotkey(combo: c.combo)) : .key(candidate)
    }

    /// Any other key going down while one is held for recording makes it a
    /// shortcut: ⌘W, VoiceOver's Control-Option-→. Pure.
    static func captureKeyDown(_ c: inout Capture, keyCode: Int64) {
        guard let candidate = c.candidate, isChordKey(keyCode, hotkey: candidate) else { return }
        c.chord = true
    }

    static let capsLockKeyCode: Int64 = 57

    private static func union(_ flags: [CGEventFlags]) -> CGEventFlags {
        flags.reduce(into: CGEventFlags()) { $0.formUnion($1) }
    }
}

/// A listen-only tap on the main run loop, and the one way it is taken
/// down. Disabled and off the run loop is not gone: the window server keeps
/// a tap registered until its port is invalidated, and each remake at the
/// minute check left one more behind (`CGGetEventTapList` counted 1→5 over
/// five).
struct EventTap {
    let port: CFMachPort
    private let source: CFRunLoopSource?

    /// .cgSessionEventTap is the right level for an accessibility-granted
    /// user process (.cghidEventTap requires root).
    init?(mask: CGEventMask, callback: CGEventTapCallBack, userInfo: UnsafeMutableRawPointer?) {
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: callback, userInfo: userInfo)
        else { return nil }
        self.port = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func remove() {
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(port)
    }

    /// The taps this process has registered, as the window server lists them.
    static func registered() -> Int {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success else { return 0 }
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count) + 8)
        guard CGGetEventTapList(UInt32(list.count), &list, &count) == .success else { return 0 }
        return list.prefix(Int(count)).filter { $0.tappingProcess == getpid() }.count
    }
}

/// Sticky Keys, as Accessibility › Keyboard sets it, read from its own
/// preferences each time: there is no notification for it.
enum StickyKeys {
    static var isOn: Bool {
        let domain = "com.apple.universalaccess" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesGetAppBooleanValue("stickyKey" as CFString, domain, nil)
    }

    /// Settings › Dictation's line while it is on: what HoldFn does, where
    /// that can fall short, and the way that cannot.
    static func note(key: Hotkey) -> String {
        "Sticky Keys is on, so HoldFn listens from one tap of \(key.label) to the next instead of while it is held. "
            + "Sticky Keys can lock \(key.label) when it is tapped twice, and then it may take an extra tap to start or finish. "
            + "Start Dictation in the HoldFn menu needs no key at all, and is the dependable way."
    }
}

/// Internal, not private, so `selftest` can hand it an event it made and
/// never posted.
func hotkeyCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()

    // Some key went down. Unless it can be part of the hotkey it is passed
    // on untouched (`wantsKeyDown`): the tap runs on the main run loop, where
    // the hotkey and Record a Key are set, and the event's own flags say
    // whether a modifier is down — no state that the hop below has yet to
    // update. Otherwise only its keycode goes on, to be told from the
    // hotkey's own (`isChordKey`), and nothing is logged; a keystroke HoldFn
    // posted itself, typing a take, is no chord. Hopped to the main queue
    // like the rest, so it is weighed after any hotkey press that came
    // before it.
    if type == .keyDown {
        guard HotkeyMonitor.wantsKeyDown(
                flags: event.flags, hotkey: monitor.hotkey, capturing: monitor.isCapturing,
                also: [monitor.rephraseKey, monitor.commandKey, monitor.translateKey].compactMap { $0 }),
            event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid())
        else {
            return Unmanaged.passUnretained(event)
        }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        nonisolated(unsafe) let target = monitor
        DispatchQueue.main.async { target.keyWentDown(keyCode) }
        return Unmanaged.passUnretained(event)
    }

    // Log at the callback itself, not just in `handle`. Three very different
    // failures look identical from outside — the tap never firing, the tap
    // firing but the main-queue hop never running, and `handle` rejecting the
    // event — and only a probe on this side of the hop separates them.
    if monitor.debug {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        FileHandle.standardError.write(Data(
            "  [tap] type=\(type.rawValue) keycode=\(code) flags=\(String(event.flags.rawValue, radix: 16))\n"
                .utf8))
    }

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if monitor.debug {
            FileHandle.standardError.write(Data("  [tap] DISABLED by system — re-enabling\n".utf8))
        }
        // The system disables a tap that is slow or that user input interrupts.
        // Re-enable rather than silently going deaf for the rest of the session.
        if let tap = monitor.tap {
            CGEvent.tapEnable(tap: tap.port, enable: true)
        }
        // A release while it was off went unheard: the keyboard says now.
        nonisolated(unsafe) let target = monitor
        DispatchQueue.main.async {
            if let event = target.resync() { target.onEvent?(event) }
        }
        return Unmanaged.passUnretained(event)
    }

    // This is a C callback, so it cannot be actor-isolated — but every piece
    // of HotkeyMonitor's mutable state is only ever touched in `handle`, which
    // always arrives on the main queue, and `copy` is uniquely owned by the
    // block below. Both facts are true and neither is expressible in the type
    // system, hence the explicit opt-out.
    nonisolated(unsafe) let copy = event.copy()
    nonisolated(unsafe) let target = monitor
    DispatchQueue.main.async {
        if let copy {
            target.handle(type: type, event: copy)
        }
    }
    return Unmanaged.passUnretained(event)
}
