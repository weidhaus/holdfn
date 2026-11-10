import AppKit
import SwiftUI

/// Stands in for a control that Pro would have.
///
/// Shown in the control's place rather than as a greyed-out copy of it: a
/// disabled switch invites clicking and says nothing about why it will not
/// move. This says what the feature does, and what happens without it — the
/// second half matters, because the free tier is meant to be worth using
/// rather than a demo with the lights off. And it says where to get it: a
/// lock with no way through it is a dead end.
struct ProLocked: View {
    let feature: ProFeature
    /// What still works without it.
    var note: String?
    /// Off for the second and later lock in one pane: one way to buy is enough.
    var showsBuy = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Image(systemName: "lock")
                .font(.system(size: 11))
                .foregroundStyle(Studio.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(feature.label) is a Pro feature")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text(feature.blurb)
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showsBuy {
                    BuyPro()
                        .padding(.top, Studio.Space.xs)
                }
            }
        }
    }
}

/// The way to Pro: Polar's checkout, in the browser.
struct BuyPro: View {
    /// The Meetfacts bundle as well, where there is room to explain it.
    var offerBundle = false

    var body: some View {
        HStack(spacing: Studio.Space.s) {
            // The only way through a lock, so the prominent one; beside the
            // bundle, at the Licence pane's top, one of two.
            if offerBundle {
                Button("Buy HoldFn Pro…", action: buy)
            } else {
                Button(action: buy) { Text("Buy HoldFn Pro…").onAccentLabel() }
                    .buttonStyle(.borderedProminent)
            }
            if offerBundle {
                Button("Bundle with Meetfacts…") { NSWorkspace.shared.open(Purchase.url(Purchase.bundle)) }
                    .help("HoldFn Pro and Meetfacts together, from the same checkout.")
            }
        }
    }

    private func buy() { NSWorkspace.shared.open(Purchase.url(Purchase.pro)) }
}

enum Purchase {
    static let pro = "https://buy.polar.sh/polar_cl_kCHm1nUmeD26yiD1yrdFsqoYAudPKBziqqYQt4WniEb"
    static let bundle = "https://buy.polar.sh/polar_cl_RSwLYMVnvF0ECCj4mCmNPny3xAdC1yITpM36c2bi32y"

    /// Polar's checkout in German for someone whose Mac prefers German, and
    /// in its default otherwise — `locale` is only ever set to a language the
    /// person chose.
    static func url(_ link: String, languages: [String] = Locale.preferredLanguages) -> URL {
        let german = languages.first.map { Locale.Language(identifier: $0).languageCode?.identifier == "de" } ?? false
        // Both links are constants above, so this never fails.
        return URL(string: german ? link + "?locale=de" : link)!
    }
}

/// Pro changed while HoldFn was running, so what it gates still follows the
/// launch. Says so where those controls are, with the restart beside it.
///
/// Pro that arrives mid-run is turned on for the run at once
/// (`LicenceStore.turnOnProForThisRun`), so this is mostly Pro that ended:
/// it stays until the restart. Pro turned on by another process — the CLI —
/// still asks for one.
struct RestartForPro: View {
    /// What the licence allows now, when the caller has already read it; the
    /// keychain otherwise.
    var allowsPro: Bool?
    @State private var failed = false

    var body: some View {
        // Not the daemon: nothing to restart, and no keychain read.
        if let launched = Relaunch.launchedWithPro {
            let on = allowsPro ?? LicenceStore.allowsPro
            if launched != on { notice(on: on) }
        }
    }

    private func notice(on: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Image(systemName: "arrow.clockwise.circle")
                .foregroundStyle(Studio.accentInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? "Restart HoldFn to turn on Pro" : "Pro stays on until HoldFn restarts")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text(on ? restartNote : "This run started with Pro, and keeps it until it ends.")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if failed {
                    Label(Relaunch.restartFailed, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Studio.Space.s)
            if on {
                Button(Relaunch.canRestart ? "Restart HoldFn" : "Quit HoldFn") {
                    failed = !Relaunch.restart()
                }
            }
        }
        .padding(Studio.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Studio.accentInk.opacity(0.10), in: RoundedRectangle(cornerRadius: Studio.Radius.card))
    }

    private var restartNote: String {
        let what = "Hands-free, vocabulary, clean up fillers, the stop phrase, live preview and Rephrase start with the next launch."
        return Relaunch.canRestart ? what : what + " Quit HoldFn, then open it again."
    }
}
