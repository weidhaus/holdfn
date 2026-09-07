import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hid
import Foundation

/// Watches a single modifier key (default: Fn) and emits recording start/stop
/// edges. Two modes, so callers only ever see start/stop:
///   - hold-to-talk: fn down starts, fn up stops (the default)
///   - lock: fn+shift together locks the mic open hands-free — release
///     everything and keep talking; the next fn tap stops. Adding shift while
///     already holding fn upgrades the hold to locked.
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
        }
    }
    fileprivate let debug: Bool
    private var onEvent: ((Event) -> Void)?
    fileprivate var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var state = State()

    init(hotkey: Hotkey = .default, debug: Bool = false) {
        self.hotkey = hotkey
        self.debug = debug
    }

    func start(onEvent: @escaping (Event) -> Void) throws {
        self.onEvent = onEvent

        let promptKey = "AXTrustedCheckOptionPrompt"  // == kAXTrustedCheckOptionPrompt, which imports as a mutable global
        let trusted = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        if !trusted {
            FileHandle.standardError.write(Data(
                "accessibility not granted — system prompt opened. Grant access, then quit and relaunch parrot.\n".utf8
            ))
            throw HotkeyError.tapCreateFailed
        }

        // A tap can be created without Input Monitoring and then never receive
        // a single event — the failure mode is silence, not an error, so check
        // it here rather than letting the daemon claim it is listening.
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            FileHandle.standardError.write(Data(
                "input monitoring not granted — the hotkey cannot fire. Grant it in System Settings → Privacy & Security → Input Monitoring, then relaunch parrot.\n".utf8
            ))
            throw HotkeyError.inputMonitoringDenied
        }

        // Only flagsChanged is ever acted on (see `handle`). Subscribing to
        // keyDown/keyUp as well would hand us every keystroke on the system —
        // including passwords typed into non-secure fields — for nothing.
        let mask: CGEventMask = 1 << CGEventType.flagsChanged.rawValue
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        // .cgSessionEventTap is the right level for an accessibility-granted
        // user process (.cghidEventTap requires root).
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: hotkeyCallback,
                userInfo: userInfo
            )
        else {
            throw HotkeyError.tapCreateFailed
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        self.runLoopSource = source
    }

    /// True while a hands-free (fn+shift) take is open.
    var isLocked: Bool { state.mode == .locked }

    /// End a locked take programmatically (e.g. spoken stop phrase) so the
    /// next fn press starts a fresh take instead of acting as the ending tap.
    func endLock() {
        if state.mode == .locked { state.mode = .idle }
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        onEvent = nil
        state = State()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if debug {
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            FileHandle.standardError.write(
                Data(
                    "  [handle] type=\(type.rawValue) keycode=\(keycode) flags=\(String(event.flags.rawValue, radix: 16)) want=\(hotkey.keyCode) pressed=\(state.isPressed)\n"
                        .utf8
                ))
        }
        guard type == .flagsChanged else { return }
        let emitted = Self.step(
            state: &state,
            hotkey: hotkey,
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            flags: event.flags)
        if let emitted { onEvent?(emitted) }
    }

    /// The whole hotkey decision, as a pure function of (previous state, key
    /// event). Split out from `handle` so it can be tested without a keyboard,
    /// a window server, or Input Monitoring — everything above this line needs
    /// all three, which is why this logic went unverified for so long.
    struct State: Equatable {
        var isPressed = false
        var mode: Mode = .idle
    }

    enum Mode: Equatable { case idle, holding, locked }

    static func step(
        state: inout State, hotkey: Hotkey, keyCode: Int64, flags: CGEventFlags
    ) -> Event? {
        let wasDown = state.isPressed

        // Only the event for our own physical key tells us our key's state —
        // the flag is shared with its left/right twin. Any event that shows
        // the flag clear does prove it is up, though, so honour that too and
        // we can never latch "down" after a missed release.
        if keyCode == hotkey.keyCode {
            state.isPressed = flags.contains(hotkey.flag)
        } else if !flags.contains(hotkey.flag) {
            state.isPressed = false
        }
        let down = state.isPressed
        let shiftDown = hotkey.supportsShiftLock && flags.contains(.maskShift)

        switch state.mode {
        case .idle:
            // A fresh press starts capture; with shift already down it locks.
            if down, !wasDown {
                state.mode = shiftDown ? .locked : .holding
                return .pressed
            }
        case .holding:
            // Shift arriving mid-hold upgrades to locked — releasing the
            // hotkey will no longer stop the take.
            if down, shiftDown {
                state.mode = .locked
            } else if !down, wasDown {
                state.mode = .idle
                return .released
            }
        case .locked:
            // Any fresh press (with or without shift) ends the take. The
            // matching release lands in .idle and is ignored.
            if down, !wasDown {
                state.mode = .idle
                return .released
            }
        }
        return nil
    }
}

private func hotkeyCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()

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
            CGEvent.tapEnable(tap: tap, enable: true)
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
