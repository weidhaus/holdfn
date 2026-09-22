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

    static let all: [Hotkey] = [
        Hotkey(name: "fn", keyCode: 63, flag: .maskSecondaryFn),
        Hotkey(name: "right-option", keyCode: 61, flag: .maskAlternate),
        Hotkey(name: "left-option", keyCode: 58, flag: .maskAlternate),
        Hotkey(name: "right-command", keyCode: 54, flag: .maskCommand),
        Hotkey(name: "right-control", keyCode: 62, flag: .maskControl),
        Hotkey(name: "right-shift", keyCode: 60, flag: .maskShift),
    ]

    static let `default` = all[0]

    static func named(_ name: String) -> Hotkey? {
        let wanted = name.lowercased()
        return all.first { $0.name == wanted }
    }

    static var names: String { all.map(\.name).joined(separator: ", ") }

    /// Latch keys that can be combined with this one. A key cannot latch
    /// itself: holding it would lock the moment the take began.
    var latchOptions: [LatchKey] { LatchKey.all.filter { $0.flag != flag } }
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
