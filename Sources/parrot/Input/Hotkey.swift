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

    /// Shift locks a hands-free take — except when shift *is* the hotkey, in
    /// which case every press would instantly lock.
    var supportsShiftLock: Bool { flag != .maskShift }
}
