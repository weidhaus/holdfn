import Foundation

/// What Pro adds to HoldFn.
///
/// One list, used by the licence pane to say what is being offered and by
/// each feature to ask whether it may run. Free dictates, corrects to your
/// vocabulary and rephrases on request; Pro does it without you tidying up
/// afterwards — every entry here is work HoldFn does *to* a take, or a way of
/// starting one that does not need a finger held down.
///
/// Vocabulary and Rephrase were Pro until 1.2.32. They moved to Free because
/// rivals' free tiers have both, and a dictation app that misspells your own
/// name is not worth trying.
///
/// Deliberately not on the list: the transcription models. They are other
/// people's work, downloaded from Hugging Face at runtime, and making the
/// free tier worse at the one job it has is not a gate — it is a defect with
/// a price attached.
enum ProFeature: String, CaseIterable, Identifiable {
    case snippets
    case fillerRemoval
    case stopPhrase
    case livePreview
    case stickyHold
    case commandMode
    case tones
    case translate

    var id: String { rawValue }

    var label: String {
        switch self {
        case .snippets: return "Snippets"
        case .fillerRemoval: return "Clean up fillers"
        case .stopPhrase: return "Spoken stop phrase"
        case .livePreview: return "Live preview"
        case .stickyHold: return "Hands-free"
        case .commandMode: return "Command Mode"
        case .tones: return "Tones per app"
        case .translate: return "Translate"
        }
    }

    var blurb: String {
        switch self {
        case .snippets:
            return "Say “my email” or “my phone number” and HoldFn types yours."
        case .fillerRemoval:
            return "Um, uh, äh and ähm, dropped before the text lands."
        case .stopPhrase:
            return "Finish a take by saying so, with no hand on the keyboard."
        case .livePreview:
            return "See the words appear while you are still speaking."
        case .stickyHold:
            return "Tap a second key while you hold, let go, and keep talking with your hands free."
        case .commandMode:
            return "Select text, hold ⌃ with your key and say the change. Checked before it replaces anything."
        case .tones:
            return "Casual in WhatsApp, formal in Mail, du or Sie, your own rules: set per app, kind of app or website."
        case .translate:
            return "Speak one language, write in another: German, French, Spanish and more."
        }
    }
}

extension LicenceStore {
    /// Whether Pro features may run at all.
    ///
    /// Every feature shares one gate on purpose. A per-feature entitlement is
    /// a licence format change and a support burden, for a distinction nobody
    /// buying a $19 app is asking for.
    static var allowsPro: Bool { entitlement().allowsPro }
}
