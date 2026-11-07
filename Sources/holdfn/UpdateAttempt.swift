import Foundation
import Sparkle

/// An update the last copy began installing, as `Updater` wrote it down just
/// before Sparkle quit it, or as it quit with one to install.
///
/// The installer runs after HoldFn has gone, so when it fails nothing reaches
/// the old app, and the old app is what comes back. The copy that starts
/// next compares itself with this (`verdict`): still older, within the day,
/// and the install did not happen — it says so once, and keeps a menu row
/// with the download until it is clicked.
struct UpdateAttempt: Codable, Equatable {
    /// "1.2.18", as people read it.
    var version: String
    /// CFBundleVersion, which is what is compared.
    var build: String
    /// The appcast item's file: the update, to install by hand.
    var download: URL?
    var at: Date
    /// The notification has gone out; the row is all that is left to show.
    var announced = false

    /// How long a failed attempt is news. A Mac asleep for longer than this
    /// after it is not told at all; the update is offered again either way.
    static let freshFor: TimeInterval = 24 * 3_600

    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/holdfn/update-attempt.json")
    }

    /// What the copy starting now does about it.
    enum Verdict: Equatable {
        /// Nothing was attempted.
        case none
        /// It worked, or it is old news: forget it.
        case clear
        /// It failed: the notification, and the menu row.
        case announce
        /// It failed and was said: the menu row only.
        case show
    }

    /// Pure. Failed means this build is still older than the one being
    /// installed, and the attempt is under `freshFor` old.
    static func verdict(_ attempt: UpdateAttempt?, runningBuild: String, now: Date) -> Verdict {
        guard let attempt else { return .none }
        let age = now.timeIntervalSince(attempt.at)
        let older = SUStandardVersionComparator.default.compareVersion(runningBuild, toVersion: attempt.build)
            == .orderedAscending
        guard older, age >= 0, age < freshFor else { return .clear }
        return attempt.announced ? .show : .announce
    }

    static func read(at url: URL = url) -> UpdateAttempt? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UpdateAttempt.self, from: data)
    }

    func write(to url: URL = Self.url) {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func clear(at url: URL = url) {
        try? FileManager.default.removeItem(at: url)
    }

    /// The notification's title, and the menu row's.
    var title: String { "HoldFn couldn't install \(version)" }
}
