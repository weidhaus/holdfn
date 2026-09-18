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
    static func run(hotkey: Hotkey = .default) -> [Check] {
        var checks = [
            checkMicrophone(hotkey: hotkey), checkAccessibility(), checkInputMonitoring(),
            checkSecureInput(),
        ]
        // Only worth checking when fn is the key we listen for; on any other
        // hotkey the system's fn mapping is none of our business.
        if hotkey == .default { checks.append(checkFnKeyMapping()) }
        return checks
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
                remediation: "run parrot and hold \(hotkey.name) once; macOS will prompt"
            )
        case .denied, .restricted:
            return Check(
                name: "microphone",
                status: .fail("denied"),
                remediation: "System Settings → Privacy & Security → Microphone → enable for parrot (or your terminal, if running from one)"
            )
        @unknown default:
            return Check(name: "microphone", status: .fail("unknown state"), remediation: nil)
        }
    }

    /// Listening to keys through a CGEventTap needs Input Monitoring, which is
    /// a *separate* grant from Accessibility. Without it tapCreate still
    /// succeeds and the tap simply never receives an event — parrot looks like
    /// it is running and silently hears nothing, so this check is not optional.
    static func checkInputMonitoring() -> Check {
        let parent = parentProcessName() ?? "your terminal"
        let remediation =
            "System Settings → Privacy & Security → Input Monitoring → enable for parrot (or \(parent), if running from one)"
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
                remediation: "run `parrot setup`, or: \(remediation)")
        }
    }

    /// Secure input blocks both halves of parrot at once — the tap stops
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
        let parent = parentProcessName() ?? "your terminal"
        return Check(
            name: "accessibility",
            status: .fail("not granted"),
            remediation: "System Settings → Privacy & Security → Accessibility → enable for parrot (or \(parent), if running from one)"
        )
    }

    /// macOS routes Fn (🌐) to one of: Do Nothing / Change Input Source / Show Emoji / Start Dictation.
    /// We need "Do Nothing" so Fn is a clean modifier.
    static func checkFnKeyMapping() -> Check {
        let raw = readDefault(domain: "com.apple.HIToolbox", key: "AppleFnUsageType")
        guard let raw, let value = Int(raw) else {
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

    private static func readDefault(domain: String, key: String) -> String? {
        let task = Process()
        task.launchPath = "/usr/bin/defaults"
        task.arguments = ["read", domain, key]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
        } catch {
            return nil
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parentProcessName() -> String? {
        let ppid = getppid()
        let task = Process()
        task.launchPath = "/bin/ps"
        task.arguments = ["-p", String(ppid), "-o", "comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
        } catch {
            return nil
        }
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        return (s as NSString).lastPathComponent
    }

    /// Whose permissions these checks actually describe.
    ///
    /// TCC grants attach to the process that asked. Run from a terminal, these
    /// report the terminal's grants; run under launchd, parrot's own. Reporting
    /// "ok" for the wrong identity is how a daemon ends up blocked while
    /// doctor says everything is fine.
    static func identityNote() -> String {
        if let parent = parentProcessName(), !parent.isEmpty, parent != "launchd" {
            return "checking permissions for \(parent) — the background parrot agent has its own, which may differ"
        }
        return "checking permissions for parrot itself"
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

    /// True if no checks are in a hard-fail state. Warnings don't block.
    static func allOK(_ checks: [Check]) -> Bool {
        checks.allSatisfy {
            if case .fail = $0.status { return false }
            return true
        }
    }
}
