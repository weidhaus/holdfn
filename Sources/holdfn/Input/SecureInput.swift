import AppKit
import CoreGraphics
import Foundation

/// Detects macOS "secure input" mode.
///
/// While an app holds secure input — password fields, and some terminals that
/// enable it far too eagerly and forget to release it — the window server stops
/// delivering key events to event taps *and* refuses synthesized ones. So the
/// hotkey stops firing and injection silently does nothing, with no error
/// anywhere. Naming the culprit turns a mystery into a one-line fix.
enum SecureInput {
    /// PID of the process holding secure input, or nil if none is.
    static func holderPID() -> pid_t? {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return nil }
        // The value arrives as an NSNumber; take it via the widest type.
        guard let raw = dict["kCGSSessionSecureInputPID"] as? Int, raw != 0 else { return nil }
        return pid_t(raw)
    }

    /// Human-readable name of the holder, e.g. "Terminal", or nil if inactive.
    static func holderName() -> String? {
        guard let pid = holderPID() else { return nil }
        if let app = NSRunningApplication(processIdentifier: pid) {
            return app.localizedName ?? app.bundleIdentifier ?? "pid \(pid)"
        }
        return "pid \(pid)"
    }

    static var isActive: Bool { holderPID() != nil }
}
