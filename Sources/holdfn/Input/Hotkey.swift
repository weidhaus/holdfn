import CoreGraphics

/// A modifier key usable as push-to-talk.
///
/// Identified by keycode as well as flag, because the flag alone cannot tell
/// left from right: `.maskAlternate` is set by both option keys, so a hotkey
/// defined only by its flag would fire on every option-shortcut you type.
/// The keycode says which physical key actually changed.
struct Hotkey: Sendable, Equatable {
    let name: String
    let keyCode: Int64
    let flag: CGEventFlags

    /// Spelled out because the capturing initializer below removes the
    /// memberwise one the table still uses.
    init(name: String, keyCode: Int64, flag: CGEventFlags) {
        self.name = name
        self.keyCode = keyCode
        self.flag = flag
    }

    /// Keys with familiar names, for the command line and for saying what was
    /// recorded. Not a list of what holdfn accepts: anything the keyboard
    /// actually sends can be recorded, because a fixed list cannot know what
    /// is in front of you. fn is the clearest example — macOS synthesises it
    /// for Apple keyboards only, so on a third-party board it is in this list
    /// and still unreachable.
    static let all: [Hotkey] = [
        Hotkey(name: "fn", keyCode: 63, flag: .maskSecondaryFn),
        Hotkey(name: "right-option", keyCode: 61, flag: .maskAlternate),
        Hotkey(name: "left-option", keyCode: 58, flag: .maskAlternate),
        Hotkey(name: "right-command", keyCode: 54, flag: .maskCommand),
        Hotkey(name: "left-command", keyCode: 55, flag: .maskCommand),
        Hotkey(name: "right-control", keyCode: 62, flag: .maskControl),
        Hotkey(name: "left-control", keyCode: 59, flag: .maskControl),
        Hotkey(name: "right-shift", keyCode: 60, flag: .maskShift),
        Hotkey(name: "left-shift", keyCode: 56, flag: .maskShift),
        Hotkey(name: "caps-lock", keyCode: 57, flag: .maskAlphaShift),
    ]

    static let `default` = all[0]

    static func named(_ name: String) -> Hotkey? {
        let wanted = name.lowercased()
        return all.first { $0.name == wanted }
    }

    static var names: String { all.map(\.name).joined(separator: ", ") }

    /// Modifiers held together — ⌃⌥, fn⇧, ⌘⌥ — as one key: down while all
    /// of them are, either side of each, up as soon as one is let go. Only
    /// modifiers, so the tap keeps listening and never has to hold back a
    /// letter. Its keycode is this, one no key sends.
    static let comboKeyCode: Int64 = -1

    /// The most modifiers a combination may hold.
    static let comboLimit = 3

    /// The modifiers of a combination, in the order a Mac menu writes them.
    static let comboOrder: [(flag: CGEventFlags, name: String, symbol: String)] = [
        (.maskSecondaryFn, "fn", "fn"), (.maskControl, "control", "⌃"), (.maskAlternate, "option", "⌥"),
        (.maskShift, "shift", "⇧"), (.maskCommand, "command", "⌘"),
    ]

    init(combo flags: CGEventFlags) {
        let parts = Self.comboOrder.filter { flags.contains($0.flag) }
        keyCode = Self.comboKeyCode
        flag = CGEventFlags(rawValue: parts.reduce(0) { $0 | $1.flag.rawValue })
        name = parts.map(\.name).joined(separator: "+")
    }

    var isCombo: Bool { keyCode == Self.comboKeyCode }

    /// The modifiers it is made of: one for a key, two or more for a
    /// combination.
    var flags: [CGEventFlags] { Self.comboOrder.map(\.flag).filter { flag.contains($0) } }

    /// The modifier flags a recorded key can carry. Anything outside this set
    /// is not a modifier and cannot be held.
    static let modifierMasks: [CGEventFlags] = [
        .maskSecondaryFn, .maskAlternate, .maskCommand, .maskControl, .maskShift,
        .maskAlphaShift,
    ]

    /// A key the user actually pressed.
    ///
    /// Named from the table above when it is one we know, and by its keycode
    /// when it is not — an extra modifier on someone's keyboard is still a
    /// perfectly good push-to-talk key, and refusing it because it has no
    /// name in our source is how a list of six keys ends up not containing
    /// the one that works on your desk.
    init(captured keyCode: Int64, flag: CGEventFlags) {
        self.keyCode = keyCode
        self.flag = flag
        self.name =
            Hotkey.all.first { $0.keyCode == keyCode && $0.flag == flag }?.name
            ?? Hotkey.keyNames[keyCode]
            ?? "key \(keyCode)"
    }

    /// Keys a remapper or a PC keyboard turns into a modifier, by the name
    /// printed on them. A keycode means nothing to the person who pressed it.
    static let keyNames: [Int64: String] = [
        105: "f13", 107: "f14", 113: "f15", 106: "f16", 64: "f17", 79: "f18", 80: "f19",
        90: "f20", 110: "menu", 114: "insert",
    ]

    /// How the key is written in a sentence: "Fn", "Right Option", "F13". A
    /// key nobody has a name for is "the key you chose", never "Key 105".
    var label: String {
        if isCombo { return Self.comboOrder.filter { flag.contains($0.flag) }.map(\.symbol).joined() }
        guard !name.hasPrefix("key ") else { return "the key you chose" }
        return name.split(separator: "-").map(\.capitalized).joined(separator: " ")
    }

    /// Whether a recorded key can work as push-to-talk.
    enum Fit: Equatable {
        case fine
        /// It works, at a cost worth saying beside it.
        case warning(String)
        /// It cannot be held, so it is not taken.
        case refused(String)
    }

    var fit: Fit { fit(voiceOver: false) }

    /// With VoiceOver running, Control and Option are half of every
    /// VoiceOver command: either as the push-to-talk key opens the mic on
    /// each one.
    func fit(voiceOver: Bool) -> Fit {
        if isCombo, flags.count > Self.comboLimit {
            return .refused("That was \(flags.count) modifier keys. Hold up to \(Self.comboLimit) together, then let go.")
        }
        if voiceOver, isCombo, flag.contains(.maskControl) || flag.contains(.maskAlternate) {
            return .warning(Self.voiceOverWarning)
        }
        if flag == .maskAlphaShift {
            return .refused("Caps Lock switches on and off rather than being held, so it can’t be a push-to-talk key.")
        }
        if voiceOver, [CGEventFlags.maskControl, .maskAlternate].contains(flag) {
            return .warning(Self.voiceOverWarning)
        }
        switch (keyCode, flag) {
        case (55, .maskCommand):
            return .warning("Left ⌘ is used by shortcuts — every ⌘ shortcut would open the mic.")
        case (56, .maskShift):
            return .warning("Left Shift is used for capitals — every capital letter would open the mic.")
        case (58, .maskAlternate), (61, .maskAlternate):
            return .warning("Option types @, € and brackets on many layouts — typing one would open the mic.")
        default:
            return .fine
        }
    }

    static let voiceOverWarning =
        "VoiceOver uses Control and Option — every VoiceOver command would open the mic."

    /// Why two keys pressed together while recording are not taken.
    static let chordRefusal =
        "That was a shortcut with a letter or other key. Hold one modifier key, or a few together like ⌃⌥, then let go."

    /// Why a combination is not taken with Sticky Keys on: it locks each
    /// modifier as it is tapped, so several cannot be held and let go.
    static let stickyComboRefusal =
        "Sticky Keys is on, so press one key on its own, then let go."

    /// What recording a key says, for VoiceOver as well as on screen: the
    /// key now listened for and what it costs, or why it was not taken.
    static func recordedLine(_ captured: HotkeyMonitor.Captured, voiceOver: Bool) -> String {
        if let refusal = captured.refusal { return "Not recorded. \(refusal)" }
        guard case .key(let key) = captured else { return "" }
        let name = key.isCombo ? key.label : key.label.prefix(1).uppercased() + key.label.dropFirst()
        guard case .warning(let why) = key.fit(voiceOver: voiceOver) else { return "Push-to-talk key: \(name)." }
        return "Push-to-talk key: \(name). \(why)"
    }

    /// Which single modifier a flagsChanged event turned on, or nil.
    ///
    /// nil for a release (no modifier left set) and for a chord (more than
    /// one), so recording only ever completes on one unambiguous key. A user
    /// holding shift while they reach for option would otherwise record
    /// whichever the loop happened to check first.
    static func recorded(keyCode: Int64, flags: CGEventFlags) -> Hotkey? {
        let held = modifierMasks.filter { flags.contains($0) }
        guard held.count == 1, let flag = held.first else { return nil }
        return Hotkey(captured: keyCode, flag: flag)
    }

    /// How a recorded key is written to the settings file. A dictionary rather
    /// than a name, because a name is exactly what a recorded key may not have.
    var stored: [String: Any] {
        ["name": name, "keyCode": Int(keyCode), "flag": Int(flag.rawValue)]
    }

    /// The reverse. Accepts the bare name older settings files hold, so an
    /// existing install keeps the key it was set to.
    ///
    /// The file is edited by hand, so anything a recording cannot produce is
    /// A combination is stored the same way, with `comboKeyCode`; a HoldFn
    /// older than combinations reads it as nothing and uses its default.
    ///
    /// nil, and the caller's default key: a negative flag trapped in
    /// `UInt64(_:)`, and the LaunchAgent relaunched into the same crash
    /// forever. A keycode no key sends, or a flag that is not one modifier,
    /// would have been a key that can never be pressed, or never let go.
    static func fromStored(_ value: Any?) -> Hotkey? {
        if let name = value as? String { return named(name) }
        if let object = value as? [String: Any], (object["keyCode"] as? Int) == Int(comboKeyCode) {
            guard let raw = (object["flag"] as? Int).flatMap(UInt64.init(exactly:)) else { return nil }
            let combo = Hotkey(combo: CGEventFlags(rawValue: raw))
            // Every bit one of the modifiers, two to `comboLimit` of them.
            guard combo.flag.rawValue == raw, (2...comboLimit).contains(combo.flags.count) else { return nil }
            return combo
        }
        guard let object = value as? [String: Any],
            let keyCode = (object["keyCode"] as? Int).flatMap(CGKeyCode.init(exactly:)),
            let flag = (object["flag"] as? Int).flatMap(UInt64.init(exactly:)).map(CGEventFlags.init(rawValue:)),
            modifierMasks.contains(flag)
        else { return nil }
        return Hotkey(captured: Int64(keyCode), flag: flag)
    }

    /// Latch keys that can be combined with this one. A key cannot latch
    /// itself: holding it would lock the moment the take began.
    var latchOptions: [LatchKey] { LatchKey.all.filter { !flag.contains($0.flag) } }
}

/// The second key that latches a take open — sticky hold.
///
/// Held together with the push-to-talk key, it keeps the microphone open
/// after both are released, so a long dictation does not mean a finger held
/// down for two minutes. The next tap of the push-to-talk key ends it, as
/// does the spoken stop phrase.
struct LatchKey: Sendable, Equatable {
    let name: String
    let flag: CGEventFlags

    static let all: [LatchKey] = [
        LatchKey(name: "shift", flag: .maskShift),
        LatchKey(name: "control", flag: .maskControl),
        LatchKey(name: "command", flag: .maskCommand),
        LatchKey(name: "option", flag: .maskAlternate),
    ]

    static let `default` = all[0]

    static func named(_ name: String) -> LatchKey? {
        let wanted = name.lowercased()
        return all.first { $0.name == wanted }
    }

    /// The latch for this hotkey, honouring a stored choice but never
    /// returning one the hotkey would trip over itself.
    static func resolve(_ stored: String?, for hotkey: Hotkey) -> LatchKey? {
        let options = hotkey.latchOptions
        if let stored, let found = named(stored), options.contains(found) { return found }
        return options.first
    }
}
