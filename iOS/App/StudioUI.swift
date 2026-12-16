import SwiftUI

// The Mac's window, on the iPhone (HoldFn 1.2.36, Meetfacts 1.3.2): pages on
// `Studio.surface`, content in raised cards with a hairline edge in light,
// short labels, and the longer story behind an ⓘ rather than under every
// control.

extension View {
    /// The one card: the raised tone, a hairline in light (where the tones
    /// alone are 1.06:1), the control ink with Increase Contrast.
    func studioCard() -> some View { modifier(StudioCard()) }

    /// A page of cards: the surface behind it, the system's bars over it.
    func studioPage() -> some View {
        background(Studio.surface.ignoresSafeArea())
            .scrollContentBackground(.hidden)
    }

    /// This view with an ⓘ after it that explains it.
    func info(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            self
            InfoButton(text: text)
        }
    }
}

private struct StudioCard: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Studio.Radius.card, style: .continuous)
        content
            .background(Studio.raised, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Studio.controlBorder, lineWidth: 1)
                } else if scheme == .light {
                    shape.strokeBorder(Studio.lineSubtle, lineWidth: 1)
                }
            }
    }
}

/// An ⓘ that shows the longer story in a popover, so a page shows only its
/// controls. VoiceOver reads the text as the hint.
struct InfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle")
                .font(.subheadline)
                .foregroundStyle(Studio.textSecondary)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More information")
        .accessibilityHint(text)
        .popover(isPresented: $shown, arrowEdge: .top) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Studio.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(Studio.Space.l)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A labelled card, the Mac's `HubSection`: the title in secondary
/// semibold, its ⓘ, then the rows, a hairline between each.
struct StudioSection<Content: View>: View {
    let title: String?
    var help: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, help: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.help = help
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Studio.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    if let help { InfoButton(text: help) }
                }
                .padding(.horizontal, Studio.Space.xs)
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Divider().overlay(Studio.lineSubtle).padding(.leading, Studio.Space.l) }
                        row
                            .padding(.horizontal, Studio.Space.l)
                            .padding(.vertical, Studio.Space.m)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    }
                }
            }
            .studioCard()
        }
    }
}

/// A row that opens a page: its symbol in the accent ink, its name, what it
/// is set to, a chevron. The Mac sidebar's row, as a list on the iPhone.
struct StudioLink<Destination: View>: View {
    let title: String
    let symbol: String
    var value: String?
    @ViewBuilder var destination: Destination

    var body: some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: Studio.Space.m) {
                Image(systemName: symbol)
                    .font(.body)
                    .foregroundStyle(Studio.accentInk)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                Text(title).foregroundStyle(Studio.textPrimary)
                Spacer(minLength: Studio.Space.s)
                if let value {
                    Text(value)
                        .foregroundStyle(Studio.textSecondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Studio.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A name on the left, its value on the right: `LabeledContent` in a card.
struct StudioValue: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Studio.textPrimary)
            Spacer(minLength: Studio.Space.m)
            Text(value).foregroundStyle(Studio.textSecondary).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The page's scroll and its column, the same on every settings page.
struct StudioScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.Space.xl) { content }
                .padding(.horizontal, Studio.Space.l)
                .padding(.top, Studio.Space.s)
                .padding(.bottom, Studio.Space.xxl)
                .frame(maxWidth: Studio.readingMeasure)
                .frame(maxWidth: .infinity)
        }
        .studioPage()
    }
}

/// A list row as a card of its own, for the lists that keep swipe actions
/// (the Library, Recently Deleted): the card is the row's background, inset
/// from the screen's edges, the row's content inset again inside it.
struct StudioRowCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Studio.Radius.card, style: .continuous)
        shape
            .fill(Studio.raised)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Studio.controlBorder, lineWidth: 1)
                } else if scheme == .light {
                    shape.strokeBorder(Studio.lineSubtle, lineWidth: 1)
                }
            }
            .padding(.horizontal, Studio.Space.l)
            .padding(.vertical, Studio.Space.xs)
    }
}

extension View {
    /// This row in its own card (`StudioRowCard`).
    func studioRow() -> some View {
        listRowBackground(StudioRowCard())
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: Studio.Space.m + Studio.Space.xs, leading: Studio.Space.l * 2,
                                      bottom: Studio.Space.m + Studio.Space.xs, trailing: Studio.Space.l * 2))
    }

    /// A list's day or group header, the Mac's section title.
    func studioHeader() -> some View {
        font(.footnote.weight(.semibold))
            .foregroundStyle(Studio.textSecondary)
            .textCase(nil)
    }
}
