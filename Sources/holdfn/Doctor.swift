import AVFoundation
import AppKit
import ApplicationServices
import Foundation
import IOKit.hid

enum CheckStatus {
    case ok
    case warn(String)
    case fail(String)
}

struct Check {
    let name: String
    let status: CheckStatus
    let remediation: String?
}

enum DoctorReport {
    static func run(hotkey: Hotkey = .default, deviceUID: String? = nil) -> [Check] {
        var checks = [
            checkMicrophone(hotkey: hotkey), checkAccessibility(), checkInputMonitoring(),
            checkSecureInput(),
        ]
        // Only worth checking when fn is the key we listen for; on any other
        // hotkey the system's fn mapping is none of our business.
        if hotkey == .default { checks.append(checkFnKeyMapping()) }
        // Only when the permission is already granted: the probe would
        // otherwise trigger the system prompt from inside a status report.
        if case .ok = checks[0].status { checks.append(checkMicLevel(deviceUID: deviceUID)) }
        return checks
    }

    /// Every permission check passes on a microphone that is present but
    /// delivering nothing — a docked or switched-off wireless headset is the
    /// canonical case: its USB dongle stays enumerated as a healthy device
    /// while streaming pure silence. Listen for a moment and judge the level,
    /// so "holdfn types nothing" is diagnosable from this one command.
    static func checkMicLevel(deviceUID: String?) -> Check {
        let capture = AudioCapture()
        capture.preferredDeviceUID = deviceUID
        do {
            try capture.start()
        } catch {
            return Check(
                name: "mic level",
                status: .fail("could not open the input: \(error.localizedDescription)"),
                remediation: "Run `holdfn devices` and pick a device that exists.")
        }
        // ~200ms of that is mic spin-up; the rest is enough to hear a room.
        Thread.sleep(forTimeInterval: 1.2)
        let samples = capture.stop()
        let name = capture.activeDevice?.name ?? "system default input"
        capture.shutdown()
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let shown = String(format: "%.3f", peak)
        switch MicLevel.of(peak: peak) {
        case .silent:
            return Check(
                name: "mic level",
                status: .warn("\(name) delivered silence (peak \(shown))"),
                remediation:
                    "Check that the microphone is on and unmuted — a docked or sleeping "
                    + "wireless headset still shows up as a working device. "
                    + "`holdfn doctor --mic` shows a live meter; `holdfn devices` lists alternatives.")
        case .tooQuiet:
            return Check(
                name: "mic level",
                status: .warn("\(name) is very quiet (peak \(shown))"),
                remediation:
                    "Raise the input volume in System Settings → Sound, or speak closer. "
                    + "`holdfn doctor --mic` shows a live meter.")
        case .fine:
            return Check(name: "mic level", status: .ok, remediation: nil)
        }
    }

    static func checkMicrophone(hotkey: Hotkey = .default) -> Check {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return Check(name: "microphone", status: .ok, remediation: nil)
        case .notDetermined:
            return Check(
                name: "microphone",
                status: .warn("not yet requested — will prompt on first recording"),
                remediation: "run holdfn and hold \(hotkey.name) once; macOS will prompt"
            )
        case .denied, .restricted:
            return Check(
                name: "microphone",
                status: .fail("denied"),
                remediation: "System Settings → Privacy & Security → Microphone → enable for holdfn (or your terminal, if running from one)"
            )
        @unknown default:
            return Check(name: "microphone", status: .fail("unknown state"), remediation: nil)
        }
    }

    /// Listening to keys through a CGEventTap needs Input Monitoring, which is
    /// a *separate* grant from Accessibility. Without it tapCreate still
    /// succeeds and the tap simply never receives an event — holdfn looks like
    /// it is running and silently hears nothing, so this check is not optional.
    static func checkInputMonitoring() -> Check {
        let parent = Responsible.appName() ?? "your terminal"
        let remediation =
            "System Settings → Privacy & Security → Input Monitoring → enable for holdfn (or \(parent), if running from one)"
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return Check(name: "input monitoring", status: .ok, remediation: nil)
        case kIOHIDAccessTypeDenied:
            return Check(
                name: "input monitoring", status: .fail("denied — the hotkey will never fire"),
                remediation: remediation)
        default:
            return Check(
                name: "input monitoring",
                status: .fail("not yet granted — the hotkey will never fire"),
                remediation: "run `holdfn setup`, or: \(remediation)")
        }
    }

    /// Secure input blocks both halves of holdfn at once — the tap stops
    /// receiving keys and injection stops working — and it does so silently,
    /// which is why it is worth a check rather than a support email.
    static func checkSecureInput() -> Check {
        guard let holder = SecureInput.holderName() else {
            return Check(name: "secure input", status: .ok, remediation: nil)
        }
        return Check(
            name: "secure input",
            status: .warn("active — held by \(holder)"),
            remediation:
                "the hotkey and text injection are both blocked while this is on. Quit or click away from \(holder), often a password field left focused."
        )
    }

    static func checkAccessibility() -> Check {
        if AXIsProcessTrusted() {
            return Check(name: "accessibility", status: .ok, remediation: nil)
        }
        let parent = Responsible.appName() ?? "your terminal"
        return Check(
            name: "accessibility",
            status: .fail("not granted"),
            remediation: "System Settings → Privacy & Security → Accessibility → enable for holdfn (or \(parent), if running from one)"
        )
    }

    /// macOS routes Fn (🌐) to one of: Do Nothing / Change Input Source / Show Emoji / Start Dictation.
    /// We need "Do Nothing" so Fn is a clean modifier.
    static func checkFnKeyMapping() -> Check {
        guard let value = fnUsage() else {
            return Check(
                name: "fn key mapping",
                status: .warn("unset — system default may intercept Fn"),
                remediation: "System Settings → Keyboard → Press 🌐 key to → Do Nothing"
            )
        }
        switch value {
        case 0:
            return Check(name: "fn key mapping", status: .ok, remediation: nil)
        case 1:
            return Check(
                name: "fn key mapping",
                status: .fail("set to Change Input Source"),
                remediation: "System Settings → Keyboard → Press 🌐 key to → Do Nothing"
            )
        case 2:
            return Check(
                name: "fn key mapping",
                status: .fail("set to Show Emoji & Symbols"),
                remediation: "System Settings → Keyboard → Press 🌐 key to → Do Nothing"
            )
        case 3:
            return Check(
                name: "fn key mapping",
                status: .fail("set to Start Dictation"),
                remediation: "System Settings → Keyboard → Press 🌐 key to → Do Nothing"
            )
        default:
            return Check(
                name: "fn key mapping",
                status: .warn("unknown value \(value)"),
                remediation: "System Settings → Keyboard → Press 🌐 key to → Do Nothing"
            )
        }
    }

    /// "Press 🌐 key to", as macOS stores it: 0 Do Nothing, 1 Change Input
    /// Source, 2 Show Emoji & Symbols, 3 Start Dictation; nil when it was
    /// never set. Read through CFPreferences, so the minute check spawns
    /// nothing; synchronised first, because System Settings writes it from
    /// another process. HOLDFN_FN_USAGE stands in for it, so a check does
    /// not depend on how the Mac running it has its 🌐 key set.
    static func fnUsage() -> Int? {
        if let override = ProcessInfo.processInfo.environment["HOLDFN_FN_USAGE"], !override.isEmpty {
            return Int(override)
        }
        let domain = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, domain) as? NSNumber)?.intValue
    }

    /// What holding Fn also does besides dictating, by `fnUsage`, as the
    /// menu's problem row says it; nil when it is set to Do Nothing. Unset is
    /// the system default, which does something. Pure.
    static func fnConflict(_ usage: Int?) -> String? {
        switch usage {
        case 0: return nil
        case 1: return "Fn also switches the input source"
        case 2: return "Fn also opens Emoji & Symbols"
        case 3: return "Fn also starts macOS dictation"
        default: return "Fn may also open emoji or switch keyboards"
        }
    }


    /// Whose permissions these checks actually describe.
    ///
    /// TCC grants attach to the process that asked. Run from a terminal, these
    /// report the terminal's grants; run under launchd, holdfn's own. Reporting
    /// "ok" for the wrong identity is how a daemon ends up blocked while
    /// doctor says everything is fine.
    static func identityNote() -> String {
        if let app = Responsible.appName() {
            return "checking permissions for \(app) — the background holdfn agent has its own, which may differ"
        }
        return "checking permissions for holdfn itself"
    }

    static func print(_ checks: [Check]) {
        Swift.print(identityNote())
        Swift.print("")
        for c in checks {
            let (mark, label): (String, String) = {
                switch c.status {
                case .ok: return ("✓", "ok")
                case .warn(let msg): return ("!", msg)
                case .fail(let msg): return ("✗", msg)
                }
            }()
            Swift.print("\(mark) \(c.name): \(label)")
            if let r = c.remediation {
                Swift.print("    → \(r)")
            }
        }
    }

    /// A failed check in the words the menu and a notification use.
    ///
    /// The checks above are written for a terminal: they name `holdfn setup`
    /// and allow for "your terminal" holding the grant. Neither is true of the
    /// app in the menu bar, which is what reads these.
    struct AppWording: Equatable {
        let title: String
        let detail: String
        /// The notice when it clears.
        let resolved: String
    }

    static func appWording(_ name: String) -> AppWording? {
        func pane(_ pane: String) -> String { "System Settings › Privacy & Security › \(pane) › HoldFn" }
        switch name {
        case "microphone":
            return AppWording(
                title: "Microphone access is off",
                detail: "Every take records silence until it is on: \(pane("Microphone")).",
                resolved: "microphone access is on again")
        case "accessibility":
            return AppWording(
                title: "Accessibility is off",
                detail: "HoldFn cannot type your words until it is on: \(pane("Accessibility")).",
                resolved: "Accessibility is on again")
        case "input monitoring":
            return AppWording(
                title: "Input Monitoring is off",
                detail: "HoldFn cannot hear the push-to-talk key until it is on: \(pane("Input Monitoring")).",
                resolved: "Input Monitoring is on again")
        default:
            return nil
        }
    }

    /// What the minute check makes of secure input.
    enum SecureInputVerdict: Equatable {
        /// The screen is locked or the session is not on the console:
        /// loginwindow holds secure input then by design, so say nothing and
        /// change nothing until the person is back.
        case skip
        case clear
        case held(by: String)
    }

    /// `session` is `CGSessionCopyCurrentDictionary()`. Pure, so the lock
    /// screen can be checked without locking one.
    static func secureInputVerdict(holder: String?, session: [String: Any]?) -> SecureInputVerdict {
        if session?["CGSSessionScreenIsLocked"] as? Bool == true
            || session?[kCGSessionOnConsoleKey as String] as? Bool == false
        {
            return .skip
        }
        // loginwindow on an unlocked screen is the lock or login screen on
        // its way in or out, never something the person can click away from.
        guard let holder, holder.lowercased() != "loginwindow" else { return .clear }
        return .held(by: holder)
    }

    /// Secure input, which belongs to another app rather than to a setting.
    static func secureInputWording(holder: String) -> AppWording {
        AppWording(
            title: "Secure input is on in \(holder)",
            detail: "While it is on, HoldFn cannot hear the push-to-talk key or type. It is usually a "
                + "password field left focused: click away from it, or quit \(holder).",
            resolved: "secure input is off again")
    }

    /// True if no checks are in a hard-fail state. Warnings don't block.
    static func allOK(_ checks: [Check]) -> Bool {
        checks.allSatisfy {
            if case .fail = $0.status { return false }
            return true
        }
    }
}
