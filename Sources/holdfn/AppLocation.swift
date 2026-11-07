import AppKit

/// HoldFn opened straight from its disk image, without being moved to
/// Applications first.
///
/// That copy runs from a read-only volume, or from the random read-only copy
/// App Translocation makes of a quarantined app. It cannot update itself, a
/// login item written for it points at a path that is gone by the next
/// login, and permissions granted to it are granted to a copy about to be
/// thrown away. It says so, once, and sets nothing up; it never moves itself.
enum AppLocation {
    /// Pure.
    static func isTemporary(path: String, readOnlyVolume: Bool) -> Bool {
        readOnlyVolume || path.contains("/AppTranslocation/")
    }

    /// This copy, asked once.
    static let isTemporary: Bool = {
        let bundle = Bundle.main.bundleURL
        let readOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        return bundle.pathExtension == "app" && isTemporary(path: bundle.path, readOnlyVolume: readOnly)
    }()

    @MainActor
    static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Move HoldFn to Applications first"
        alert.informativeText = """
            HoldFn is running from its disk image, so it cannot update itself or open when you log in.

            1. Quit HoldFn.
            2. In the disk image's window, drag HoldFn onto the Applications folder.
            3. Eject the disk image, then open HoldFn from Applications.
            """
        alert.addButton(withTitle: "Quit HoldFn")
        alert.addButton(withTitle: "Keep Running")
        return alert
    }

    /// Say so. True when the person keeps this copy running.
    @MainActor
    static func warn() -> Bool {
        NSApp.activate()
        guard alert().runModal() == .alertSecondButtonReturn else {
            NSApp.terminate(nil)
            return false
        }
        return true
    }
}
