import SwiftUI

/// Uninstall HoldFn…'s confirmation: what goes, how much room it takes, what
/// stays — and, should the app not go to the Trash, what to do instead.
struct UninstallSheet: View {
    /// `Uninstall.present`, worked out as the sheet opened.
    let rows: [(title: String, bytes: Int64, optIn: Bool)]
    /// A licence is stored, so the sheet says it stays.
    let hasLicence: Bool
    let onCancel: () -> Void
    /// Carry it out, with the opt-in rows ticked, by title; the answer is
    /// whether the app went to the Trash.
    let onUninstall: (Set<String>, @escaping @MainActor (Bool) -> Void) -> Void
    let onQuit: () -> Void
    /// The app could not go to the Trash.
    @State private var stuck = false
    @State private var working = false
    /// Nothing was removed, and why (`Uninstall.refused`).
    @State private var refused: String?
    /// The opt-in rows ticked, by title: none until someone ticks one.
    @State private var ticked: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.m) {
            Text(stuck ? "Drag HoldFn to the Trash" : "Uninstall HoldFn?")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Studio.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if stuck {
                Text("Everything else is gone, but macOS did not let HoldFn move itself to the Trash. Something on this Mac may guard Applications. Quit HoldFn, then drag it from Applications to the Trash.")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("HoldFn removes these from this Mac, moves itself to the Trash and quits.")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                let planned = rows.filter { !$0.optIn }
                VStack(spacing: 0) {
                    ForEach(planned.indices, id: \.self) { i in
                        HStack {
                            Text(planned[i].title)
                                .foregroundStyle(Studio.textPrimary)
                            Spacer(minLength: Studio.Space.m)
                            size(planned[i].bytes)
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                        if i < planned.count - 1 { Divider().overlay(Studio.lineSubtle) }
                    }
                }
                .padding(.horizontal, Studio.Space.m)
                .padding(.vertical, Studio.Space.xs)
                .studioCard()
                ForEach(rows.indices.filter { rows[$0].optIn }, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline) {
                        Toggle(isOn: tick(rows[i].title)) {
                            Text(rows[i].title)
                                .foregroundStyle(Studio.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(working)
                        Spacer(minLength: Studio.Space.m)
                        size(rows[i].bytes)
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, Studio.Space.m)
                }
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
            if let refused {
                Label(refused, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Studio.Space.s) {
                if working {
                    ProgressView()
                        .controlSize(.small)
                    Text("Removing HoldFn's files…")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                }
                Spacer()
                if stuck {
                    Button("Quit HoldFn", action: onQuit)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .disabled(working)
                    Button("Uninstall", role: .destructive) {
                        working = true
                        refused = nil
                        onUninstall(ticked) { gone in
                            working = false
                            if gone { onQuit() } else if let why = Uninstall.refused { refused = why } else { stuck = true }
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

    private func tick(_ title: String) -> Binding<Bool> {
        Binding(get: { ticked.contains(title) }, set: { if $0 { ticked.insert(title) } else { ticked.remove(title) } })
    }

    private func size(_ bytes: Int64) -> some View {
        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            .monospacedDigit()
            .foregroundStyle(Studio.textSecondary)
    }
}
