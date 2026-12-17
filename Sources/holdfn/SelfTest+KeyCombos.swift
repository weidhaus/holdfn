import CoreGraphics
import Foundation

/// Key combinations: modifiers held together (⌃⌥, fn⇧) as the push-to-talk
/// key or as a Rephrase, Command or Translate key. Modifiers only, so the
/// tap stays listen-only.
extension SelfTest {
    func keyCombos(_ c: Checks) throws {
        typealias M = HotkeyMonitor
        let ctrl = CGEventFlags.maskControl, opt = CGEventFlags.maskAlternate, shift = CGEventFlags.maskShift
        let cmd = CGEventFlags.maskCommand, fnFlag = CGEventFlags.maskSecondaryFn
        let ctrlOpt = Hotkey(combo: [opt, ctrl])
        let fn = Hotkey.default

        print("\nHotkey(combo:)")
        c.expect(ctrlOpt.label, "⌃⌥", "written as a Mac menu writes it, whatever order it was held in")
        c.expect(Hotkey(combo: [shift, fnFlag]).label, "fn⇧", "fn first")
        c.expect(Hotkey(combo: [cmd, opt, ctrl]).label, "⌃⌥⌘", "three")
        c.expect(ctrlOpt.isCombo && !fn.isCombo, true, "a combination is one; a key is not")
        c.expect(ctrlOpt.flags, [ctrl, opt], "its modifiers")
        c.expect(Hotkey.recordedLine(.key(ctrlOpt), voiceOver: false), "Push-to-talk key: ⌃⌥.", "said as recorded")

        print("\nHotkey combination, stored")
        c.expect(Hotkey.fromStored(ctrlOpt.stored), ctrlOpt, "stored and read back")
        c.expect(Hotkey.fromStored(Hotkey(combo: [ctrl, opt, shift, cmd]).stored), nil,
                 "four modifiers, edited in by hand: nothing, so the default key")
        c.expect(Hotkey.fromStored(["name": "x", "keyCode": -1, "flag": Int(opt.rawValue)]), nil,
                 "a combination of one modifier: nothing")
        c.expect(Hotkey.fromStored(["name": "x", "keyCode": -1, "flag": Int(ctrlOpt.flag.rawValue | 0x100)]), nil,
                 "a bit that is not a modifier: nothing")
        c.expect(Hotkey.fromStored(["name": "x", "keyCode": -1, "flag": -5]), nil, "a negative flag: nothing, no trap")
        c.expect(Hotkey.fromStored("right-option"), Hotkey.named("right-option"), "an older file's bare name still reads")

        print("\nHotkey combination, fit")
        c.expect(Hotkey(combo: [ctrl, opt, shift, cmd]).fit.isRefused, true, "four modifiers: refused")
        c.expect(Hotkey(combo: [cmd, shift]).fit, .fine, "⇧⌘: fine")
        c.expect(ctrlOpt.fit(voiceOver: true), .warning(Hotkey.voiceOverWarning), "⌃⌥ with VoiceOver: its keys, said")
        c.expect(ctrlOpt.latchOptions.map(\.name), ["shift", "command"], "it latches with neither of its own")
        c.expect(RephraseModifier.options(hotkey: ctrlOpt, latch: LatchKey.named("command")), [.shift],
                 "Rephrase moves off its modifiers, as off a single key's")

        print("\nHotkeyMonitor.step, combination")
        var st = M.State()
        let t0 = Date()
        c.expect(M.step(state: &st, hotkey: ctrlOpt, keyCode: 59, flags: ctrl, now: t0), nil, "⌃ alone: nothing")
        c.expect(M.step(state: &st, hotkey: ctrlOpt, keyCode: 61, flags: [ctrl, opt], now: t0), .pressed,
                 "⌃ then right ⌥: a take, either side counts")
        c.expect(M.step(state: &st, hotkey: ctrlOpt, keyCode: 56, flags: [ctrl, opt, shift], now: t0), nil,
                 "⇧ added: still the take (Rephrase's modifier)")
        c.expect(M.step(state: &st, hotkey: ctrlOpt, keyCode: 59, flags: [opt, shift], now: t0), .released,
                 "⌃ let go: the take ends")
        c.expect(M.step(state: &st, hotkey: ctrlOpt, keyCode: 61, flags: [], now: t0), nil, "the rest let go: nothing")
        st = M.State()
        _ = M.step(state: &st, hotkey: ctrlOpt, latch: LatchKey.named("shift"), keyCode: 58, flags: [ctrl, opt], now: t0)
        _ = M.step(state: &st, hotkey: ctrlOpt, latch: LatchKey.named("shift"), keyCode: 56, flags: [ctrl, opt, shift],
                   now: t0 + 1)
        c.expect(st.mode, .locked, "⌃⌥ held, then ⇧ as the latch: hands-free")
        c.expect(M.wantsKeyDown(flags: [ctrl, opt], hotkey: ctrlOpt, capturing: false), true,
                 "a key with ⌃⌥ down is looked at, to drop a ⌃⌥ shortcut")
        c.expect(M.wantsKeyDown(flags: ctrl, hotkey: ctrlOpt, capturing: false), false, "with ⌃ alone it is not")

        print("\nHotkeyMonitor.starter, combination")
        c.expect(M.starter(keyCode: 58, flags: [ctrl, opt], hotkey: fn, rephrase: nil, command: nil, translate: ctrlOpt).1,
                 .translate, "⌃⌥ as the Translate key starts a translated take")
        c.expect(M.starter(keyCode: 63, flags: fnFlag, hotkey: fn, rephrase: nil, command: nil, translate: ctrlOpt).1,
                 .dictate, "fn is still dictation")

        print("\nFunctionKeys.conflict, combination")
        let latch = LatchKey.named("shift")
        c.expect(FunctionKeys.conflict(ctrlOpt, hotkey: fn, latch: latch), nil, "⌃⌥ beside fn: fine")
        c.expect(FunctionKeys.conflict(Hotkey(combo: [fnFlag, opt]), hotkey: fn, latch: latch)?.contains("push-to-talk"),
                 true, "fn⌥ goes through fn, already a take: refused")
        c.expect(FunctionKeys.conflict(Hotkey(combo: [ctrl, shift]), hotkey: fn, latch: latch)?.contains("hands-free"),
                 true, "⌃⇧ holds the hands-free key: refused")
        c.expect(FunctionKeys.conflict(ctrlOpt, hotkey: fn, latch: latch, other: Hotkey.named("right-option"))?
                    .contains("too close"), true, "⌃⌥ beside Right Option as another key: refused")
        c.expect(FunctionKeys.conflict(Hotkey(combo: [ctrl, cmd]), hotkey: fn, latch: latch, other: ctrlOpt), nil,
                 "⌃⌘ beside ⌃⌥: fine, neither holds all of the other")
        c.expect(FunctionKeys.conflict(Hotkey.named("right-option")!, hotkey: ctrlOpt, latch: nil)?.contains("push-to-talk"),
                 true, "Right Option as a key while ⌃⌥ is push-to-talk: refused")
        c.expect(FunctionKeys.conflict(Hotkey(combo: [ctrl, opt, shift, cmd]), hotkey: fn, latch: nil)?.hasPrefix("That was 4"),
                 true, "four modifiers: refused, saying why")

        print("\nFunctionKeys.hotkeyClash")
        let uses: [(meaning: String, flag: CGEventFlags)] = [("to go hands-free", shift), ("to rephrase", opt)]
        c.expect(FunctionKeys.hotkeyClash(Hotkey(combo: [ctrl, opt]), uses: uses),
                 "⌃⌥ holds ⌥, which you hold with your push-to-talk key to rephrase. "
                    + "Choose a combination without it, or change that modifier first.",
                 "⌃⌥ as push-to-talk while ⌥ rephrases: refused, saying which")
        c.expect(FunctionKeys.hotkeyClash(Hotkey(combo: [ctrl, cmd]), uses: uses), nil, "⌃⌘: fine")
        c.expect(FunctionKeys.hotkeyClash(Hotkey.named("right-option")!, uses: uses), nil,
                 "a single key is never refused for it: the modifiers move, as before")

        print("\nHotkeyMonitor, combination end to end")
        let monitor = M(hotkey: ctrlOpt)
        monitor.stickyKeysOn = { false }
        var events: [M.Event] = []
        monitor.onEvent = { events.append($0) }
        func press(_ code: Int64, _ flags: CGEventFlags) {
            let event = CGEvent(source: nil)
            event?.type = .flagsChanged
            event?.setIntegerValueField(.keyboardEventKeycode, value: code)
            event?.flags = flags
            if let event { monitor.handle(type: .flagsChanged, event: event) }
        }
        press(62, ctrl)
        press(58, [ctrl, opt])
        press(58, ctrl)
        press(62, [])
        c.expect(events, [.pressed, .released], "right ⌃ with left ⌥: one take, ended by letting go")
    }
}

private extension Hotkey.Fit {
    var isRefused: Bool { if case .refused = self { return true } else { return false } }
}
