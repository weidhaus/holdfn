import AppKit
import Observation
import SwiftUI

/// The top of the menu, in the concept's popover style: the icon tile, what
/// HoldFn is doing, then the key, the microphone and the model. Everything
/// under it stays a native menu (art direction §7) — this is presentation
/// over state the menu already has, set by `MenuBarController`.
@MainActor
@Observable
final class MenuHeaderModel {
    var state = ""
    /// The state is something wrong rather than something happening.
    var attention = false
    var key = ""
    var microphone = ""
    var model = ""
    /// "Loading…", "Did not load": beside the model's name, while it is so.
    var modelNote: String?
}

struct MenuHeaderView: View {
    let header: MenuHeaderModel

    static let width: CGFloat = 344

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: BrandMark.iconImage(points: 40))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("HoldFn")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(header.state)
                        .font(.system(size: 13))
                        .foregroundStyle(header.attention ? AnyShapeStyle(Studio.errorInk) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 8)
            row("Shortcut", header.key)
            row("Microphone", header.microphone)
            row("Model", header.model, note: header.modelNote)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ label: String, _ value: String, note: String? = nil) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Text(label)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(value)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note {
                    Text(note)
                        .foregroundStyle(note == ModelNote.failed ? AnyShapeStyle(Studio.errorInk) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .font(.system(size: 13))
            .padding(.vertical, 6)
        }
    }
}

enum ModelNote {
    static let failed = "Did not load"
}

/// The last take's row: its opening words, and how it ended.
enum LastTakeRow {
    /// The opening words, quoted, cut at a word near `limit` characters.
    static func title(_ transcript: String, limit: Int = 42) -> String {
        let flat = transcript.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return "“\(flat)”" }
        let cut = flat.prefix(limit)
        let words = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return "“\(words.trimmingCharacters(in: .punctuationCharacters))…”"
    }

    /// How the take ended, in the words of the take's own outcome. Without
    /// one — a transcript kept from an earlier run — it is just the last.
    static func outcome(_ outcome: TakeOutcome?) -> String {
        switch outcome {
        case nil: return "Last transcript"
        case .typed: return "Typed"
        case .copiedFocusMoved: return "Copied because focus moved"
        case .copiedBlocked(let app): return "Copied, \(app) was blocking typing"
        case .copiedFailed: return "Copied, typing failed"
        case .copiedNotEditable: return "Copied, no text field was focused"
        }
    }

    static func subtitle(_ outcome: TakeOutcome?) -> String {
        "\(Self.outcome(outcome)) · Click to copy"
    }
}
