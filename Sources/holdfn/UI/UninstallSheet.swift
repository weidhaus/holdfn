import SwiftUI

/// Uninstall HoldFn…'s confirmation: what goes, how much room it takes, what
/// stays — and, should the app not go to the Trash, what to do instead.
struct UninstallSheet: View {
    /// `Uninstall.present`, worked out as the sheet opened.
    let rows: [(title: String, bytes: Int64)]
    /// A licence is stored, so the sheet says it stays.
    let hasLicence: Bool
    let onCancel: () -> Void
    /// Carry it out; the answer is whether the app went to the Trash.
    let onUninstall: (@escaping @MainActor (Bool) -> Void) -> Void
    let onQuit: () -> Void
    /// The app could not go to the Trash. Settable for a drawn check.
    @State var stuck = false
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.m) {
            Text(stuck ? "Drag HoldFn to the Trash" : "Uninstall HoldFn?")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Studio.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if stuck {
                Text("Everything else is gone, but macOS did not let HoldFn move itself to the Trash — something on this Mac may guard Applications. Quit HoldFn, then drag it from Applications to the Trash.")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("HoldFn removes these from this Mac, moves itself to the Trash and quits.")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        HStack {
                            Text(rows[i].title)
                                .foregroundStyle(Studio.textPrimary)
                            Spacer(minLength: Studio.Space.m)
                            Text(ByteCountFormatter.string(fromByteCount: rows[i].bytes, countStyle: .file))
                                .monospacedDigit()
                                .foregroundStyle(Studio.textSecondary)
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                        if i < rows.count - 1 { Divider().overlay(Studio.lineSubtle) }
                    }
                }
                .padding(.horizontal, Studio.Space.m)
                .padding(.vertical, Studio.Space.xs)
                .background(Studio.raised, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Studio.lineSubtle))
                if hasLicence {
                    Label {
                        Text("Your licence stays on this Mac, so reinstalling keeps Pro. To move it to another Mac, remove it in Settings › Licence first.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "key").foregroundStyle(Studio.accentInk)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                }
            }
            HStack {
                Spacer()
                if stuck {
                    Button("Quit HoldFn", action: onQuit)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button("Uninstall", role: .destructive) {
                        working = true
                        onUninstall { gone in
                            working = false
                            if gone { onQuit() } else { stuck = true }
                        }
                    }
                    .disabled(working)
                }
            }
            .padding(.top, Studio.Space.xs)
        }
        .padding(Studio.Space.l)
        .frame(width: 440)
        .background(Studio.surface)
    }
}
