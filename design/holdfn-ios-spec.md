# HoldFn for iPhone: product and interaction specification

Design handoff · 9 October 2026. HoldFn on the iPhone is a recording client: speak, get a transcript, get a summary. It follows the Meetfacts + HoldFn art direction (`design/application-art-direction.md` in the Meetfacts repository), HoldFn's brand guide (`Branding/brand.md`, on `design/holdfn-mark` until it merges) and takes its structure from Chronato's iPhone spec (`design/chronato-ios-spec.md` in `weidhaus/Chronato`): native iOS 26, the Studio material language (graphite, satin silver, one restrained accent: Ocean), system typography, honest states, no decorative chrome. Measurements are iOS points. Example content is fictional.

**Nothing here is implemented yet;** §8 is the plan. Claims about Apple APIs link to developer.apple.com, WWDC sessions or Apple engineers on the Developer Forums; anything else is marked *secondary*. *Unverified* means no source confirmed it, and each such point has a test in §3.4.

## 1. Product boundary and intent

**Speak. Continue., on a phone.** The Mac HoldFn types where the cursor is. The iPhone can't: a custom keyboard has no access to the microphone ([archived App Extension guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html); unverified (iOS 8-era archived page)). So HoldFn for iPhone keeps what you said, turns it into text and a summary on the iPhone, and gets out of the way.

Three jobs, in this order:

1. **Quick capture.** Thoughts and dictated words. One tap in the app, or the Action button, Control Center, the Lock Screen or Siri; speak; stop. The transcript is there seconds after Stop. Recordings of 2 minutes or more are also summarised: title, overview, key points, decisions, action items.
2. **Conversations.** Recorded in the room by this iPhone, including a call that is on speaker on *another* device. Same pipeline, after a consent step (§4; switched off for now).
3. **Calls.** A third-party iPhone app cannot get call audio (§3). Calls are recorded where that works: platform calls on the Mac (C8); iPhone and FaceTime calls relayed to the Mac only if the Mac test passes (C9, unverified); or by this iPhone as a conversation when the call is on another device's speaker. Recordings made anywhere else come in through Open in HoldFn (§6.5).

**Not in scope:**
- Dictation into other apps, a HoldFn keyboard (no microphone, above).
- Recording a cellular, FaceTime or VoIP call on the same iPhone; becoming the default dialer (§3).
- Meeting bots, cloud transcription, paid services. Each is an owner decision in §9, not v1.
- Speaker separation. One mixed track, no diarization in v1 (§8.4, M2).
- Automatic language detection: Apple's transcriber takes one locale per recording ([Speech](https://developer.apple.com/documentation/speech)). The user picks Deutsch or English.
- Editing transcripts; action items as checkboxes or reminders (the art direction: an action item is prose). Rename only.
- Pause, and continuing after an interruption in the same file (D9). An interruption stops the recording; **Record Again** starts a new one.
- Summaries by the owner's own server (D10, M2 at the earliest).
- A Home Screen widget with the last recording: later. The control (§6.3) covers the Lock Screen, Control Center and the Action button.
- iPad, Apple Watch, Mac Catalyst. Sync between devices (the iCloud Drive hand-off is M3).
- Licences, trial, Pro gating, Sparkle. TestFlight updates the app.

## 2. Identity and colour

**Mark.** The app icon (`Branding/HoldFn.icon`, referenced from the project as Chronato references its `.icon`) large once: 88 pt in onboarding, 56 pt in Settings › About. Everywhere else the flat mark, **The line continues**: `iOS/Shared/Brand.swift` draws it as a SwiftUI `Shape` from `BrandMark.master`'s numbers (copied, because `BrandMark.swift` imports AppKit), with the menu-bar glyph's states from `brand.md`: *Idle* (thin lines, thin caret), *Listening* (heavy caret), *Transcribing* (heavy lines), *Needs attention* (a "!" in the caret's place). The caret is the only coloured piece and the only live element.

**Tokens.** `iOS/Shared/Studio.swift` holds HoldFn Mac's tokens (`Sources/holdfn/UI/Studio.swift`) with the same names and values, resolved with a `UIColor` dynamic provider; Ocean only, no theme picker. On iPhone they are inks and lines over the system's grouped backgrounds, as in Chronato's table: backgrounds and bars are the system's, body `textPrimary`, metadata `textSecondary`, the tint `accentInk` (root `.tint` and the `AccentColor` asset, light and dark).

**Contrast, computed** (WCAG 2.x, sRGB; light `#F2F2F7` / `#FFFFFF`; dark `#000000` / `#1C1C1E` / `#2C2C2E`):

| Pair | Light | Dark | Target |
|---|---|---|---|
| `textPrimary` | 14.14 / 15.78 | 19.35 / 15.68 / 12.84 | 4.5 |
| `textSecondary` | 5.59 / 6.24 | 11.11 / 9.00 / 7.37 | 4.5 |
| `accentInk` (Ocean `#1F4A80` / `#B5D1FF`) | 8.01 / 8.94 | 13.53 / 10.96 / 8.98 | 4.5 |
| `recordingInk` = `errorInk` (`#9A2D25` / `#FFB3AA`) | 6.78 / 7.56 | 12.28 / 9.95 / 8.15 | 4.5 |
| `controlBorder` (non-text) | 4.00 / 4.46 | 6.50 / 5.27 / 4.32 | 3.0 |
| `accentFill` `#B5D1FF` (non-text) | **1.39 / 1.55: not on light** | 13.53 / 10.96 / 8.98 | 3.0 |
| Caret on light `#3A78D6` (non-text) | 3.89 / 4.34 | 4.84 / 3.92 / 3.21 | 3.0 |
| Ocean `#5E9BF5` (non-text) | 2.51 / 2.81 | 7.48 / 6.06 / 4.97 | 3.0 |
| white on `accentInk` | 8.94 | **1.55: not allowed** | |

**The accent is allowed for:** the tint (toolbar buttons, links, picker values, checkmarks, command symbols); the level bars while recording (`accentInk`); the mark's caret (`#3A78D6` in the control and on the Lock Screen, the value that clears 3:1 on the system backgrounds in the table above in both appearances; on the Lock Screen material and in tinted or accessory renderings the state is carried by the caret's weight, not its colour; Ocean `#5E9BF5` in the Dynamic Island, which is always black).

**Not allowed:** `accentFill` anywhere light; command-row text (a `textPrimary` title with a tinted symbol, as Chronato); `.borderedProminent` or glass-prominent buttons (white label on `accentInk` is 1.55:1 in dark); fills, cards, row backgrounds, decoration.

**Recording and errors share one colour** (`recordingInk` = `errorInk`, as on the Mac), so neither relies on it: recording is the dot **and** the word *Recording* **and** a ticking time; an error is `exclamationmark.triangle.fill` **and** words. Warnings: system orange symbol, text in `textPrimary`.

**Typography:** the system font and Dynamic Type everywhere.

| Role | iPhone |
|---|---|
| Recording title (detail header) | Title 2 semibold, wraps |
| Elapsed time while recording | 52 pt light, monospaced digits, `@ScaledMetric` relative to Large Title (Chronato's running time) |
| Summary headings | Headline |
| Transcript, summary, live text | Body |
| Metadata, captions, footers | Subheadline, `textSecondary` |
| Timestamps, durations | Subheadline or Caption, monospaced digits |

No uppercase microtext. Spacing between things uses `Studio.Space` (4 / 8 / 12 / 16 / 24 / 32). Formats as Chronato: `h:mm:ss` or `m:ss` for durations, "14:20" today, else "Fri, 9 Oct, 17:30". UI language English in v1 (as the Mac app); Siri phrases and the consent wording also in German (§9, D8).

## 3. Calls, honestly

### 3.1 Every route

Researched 9 October 2026 for an owner in Germany (EU), iOS 26 and 27, macOS 26 and 27.

| # | Route | Verdict | Cost | Privacy | In HoldFn |
|---|---|---|---|---|---|
| C1 | Apple's call recording (Phone app, saved to Notes) | not available in the EU ([iPhone User Guide](https://support.apple.com/guide/iphone/record-and-transcribe-a-call-iph57c6590e9/ios)) | — | — | nothing to build |
| C2 | HoldFn already recording when a cellular, FaceTime or CallKit/LiveCommunicationKit VoIP call (WhatsApp, Teams, Zoom, Meet app) rings or is answered | **does not work.** The call interrupts the session ([interruptions](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)); re-activation fails with `insufficientPriority` and the app "isn't permitted to capture the microphone of the active call" ([`setActive`](https://developer.apple.com/documentation/avfaudio/avaudiosession/setactive(_:options:))); accepting a call suspends the app ([archived guide](https://developer.apple.com/library/archive/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/HandlingAudioInterruptions/HandlingAudioInterruptions.html)); Apple DTS: no supported API for live audio of a call the app isn't carrying ([thread 841340](https://developer.apple.com/forums/thread/841340)). Which VoIP apps register with CallKit: unverified | — | — | the recording stops and keeps everything before: "Stopped by a call" (§5.3); acceptance 7 |
| C3 | Same, during a browser call that doesn't use CallKit (Meet in Safari) | **unverified.** At best the room mic (own voice, the other side faint from the speaker), never the remote stream ([thread 841340](https://developer.apple.com/forums/thread/841340)) | — | on device | Call Lab C-4 |
| C4 | HoldFn started during a call on speaker, same iPhone | **does not work** (C2's rule: the call owns the mic) | — | — | "HoldFn can't record during a call." (§5.3) |
| C5 | Screen capture: ReplayKit broadcast (iOS 26), ScreenCaptureKit (iOS 27) | **does not work** for the call: [`activePhoneCall`](https://developer.apple.com/documentation/replaykit/rprecordingerrorcode/activephonecall); one report of all-zero Zoom/Teams audio on iOS 27 ([thread 848245](https://developer.apple.com/forums/thread/848245), *secondary*) | — | screen-recording indicator | not built |
| C6 | EU default-dialer entitlement (LiveCommunicationKit) | **does not work.** It starts calls and reads history ([Apple](https://developer.apple.com/documentation/livecommunicationkit/preparing-your-app-to-be-the-default-dialer-app)); DTS: "We don't currently have any API that would allow an app to capture the audio content of a cellular call." ([thread 823193](https://developer.apple.com/forums/thread/823193)) | EU account and device | HoldFn would become the dialer | closed |
| C7 | This iPhone records a call on speaker on another device (Mac, other phone) | **works, with cost:** echo, both voices on one track, people nearby hear the call | none | on device; consent ([§201 StGB](https://www.gesetze-im-internet.de/stgb/__201.html)) | **v1:** Record a Conversation (§4) |
| C8 | Platform calls taken on the Mac (Zoom, Teams, Meet in a browser), recorded by Meetfacts (Core Audio process tap + mic) | **works** (the owner's current use; [Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)) | none | on the Mac; purple indicator; consent | **M0:** Meetfacts, no iPhone code |
| C9 | iPhone calls answered on the Mac ([Phone app](https://support.apple.com/guide/phoneapp/phn4828a6/mac)), FaceTime, WhatsApp desktop, recorded by Meetfacts | **unverified.** Rogue Amoeba (*secondary*): capture works from macOS 26.1 ([blog](https://weblog.rogueamoeba.com/2025/11/)). Meetfacts' detector probably misses these calls (call audio likely in `avconferenced`, no bundle id); a scoped tap may record silence | none; take the call on the Mac | on the Mac; both sides as clean audio; consent | **M0:** the Mac test (§3.4), before any iPhone code |
| C10 | Recording line on Twilio, joined with Merge (TapeACall's pattern, on the [German App Store](https://apps.apple.com/de/app/tapeacall-call-recorder/id573751328)) | **works, with cost.** German numbers are business-only ([Twilio](https://www.twilio.com/en-us/guidelines/de/regulatory)); the user taps Merge, the carrier must support it ([Apple](https://support.apple.com/en-us/111787)); O2 activates it via support (*secondary*); one mono narrowband track; announcement timing after the merge unsolved | ≈ $9/mo at 10 h ([pricing](https://www.twilio.com/en-us/voice/pricing/de)) | both parties' audio at Twilio (US; DPF, BCR, SCC); a DPA needed | gated: D4 |
| C11 | Same on Telnyx | **works, with cost.** Individuals can get a German local number ([Telnyx](https://support.telnyx.com/en/articles/1311450-germany-did-requirements)) | ≈ $3.50/mo plus an unpublished SIP fee ([pricing](https://telnyx.com/pricing/call-control/de)) | Telnyx (US); DPA not checked | gated: D4 |
| C12 | Own line: easybell private VoIP number answered by a SIP client on the owner's Mac | **unverified** (build test). Private tariff "not intended for commercial use" ([easybell](https://en.easybell.de/voice-over-ip/call-start/)) | €0 for 6 months, then €0.99/mo; Mac always on | only the German carrier; the recording stays on the Mac | gated: D4, preferred |
| C13 | Meeting-bot API (Recall.ai, Frankfurt region) | **works, with cost; poor fit.** Own reviewed Zoom app and OBF tokens ([Zoom](https://developers.zoom.us/docs/meeting-sdk/obf-faq/)); Meet denies risky joiners by default ([Google](https://workspaceupdates.googleblog.com/2026/02/safeguarded-guest-admit-flow-in-google-meet.html)); Teams lobbies bots (*secondary*, [office365itpros](https://office365itpros.com/2026/08/24/teams-meeting-notetaking-bots/)) | ≈ $5/mo + a server ([Recall](https://www.recall.ai/pricing)) | Recall (US); visible bot | not planned |
| C14 | Self-hosted bot ([Vexa](https://github.com/vexa-ai/vexa), [Attendee](https://github.com/attendee-labs/attendee)) | **works, with cost; poor fit.** Same platform blocks; headless Chrome per bot | VM + upkeep | own server | not planned |
| C15 | Zoom Realtime Media Streams ([Zoom](https://developers.zoom.us/docs/rtms/)) | **unverified** (credit price unknown); needs a server | credits + server | owner's server | not planned |
| C16 | Import Zoom cloud transcripts | **works, with cost:** Pro or higher, meetings you host ([Zoom](https://support.zoom.com/hc/en/article?id=zm_kb&sysparm_article=KB0064927), [API](https://developers.zoom.us/docs/api/meetings/)) | $0 with Pro | no new processor | gated: D5 |
| C17 | Import Teams transcripts (Graph) | **works, with cost:** work account only; tenant admin consent ([Graph](https://learn.microsoft.com/en-us/graph/api/calltranscript-get?view=graph-rest-1.0), [permissions](https://learn.microsoft.com/en-us/graph/permissions-reference)) | $0 | no new processor | gated: D5 |
| C18 | Import Meet transcripts | **works, with cost:** Business Standard or higher; entries deleted 30 days after the meeting ([Google](https://developers.google.com/workspace/meet/api/guides/artifacts)) | $0 if included | no new processor | gated: D5 |
| C19 | Import Webex transcripts | **works, with cost:** paid plan ([Webex](https://developer.webex.com/docs/api/v1/meeting-transcripts/list-meeting-transcripts)) | paid plan | no new processor | not planned |

### 3.2 What v1 does

- **Calls the Mac takes → Meetfacts on the Mac** (C8; C9 once the Mac test passes), tested first (M0, §8.4). The iPhone app adds nothing. Meetfacts follow-ups, in the Meetfacts repository: the consent step of §4 before recording a call (D12; switched off for now); if M-2 shows the meeting reminder doesn't fire, detection of Phone and FaceTime calls whose audio runs in a process without a bundle id; the scoped tap or mic-track fixes M-4 and M-5 call for; chunking long transcripts for Apple's model instead of cutting them at 8,000 characters (`Summary/Summarizer.swift`), written for the iPhone in M1 and copied back.
- **Conversations, and calls on another device's speaker → Record a Conversation** (C7, §4).
- **Recordings from anywhere → Open in HoldFn** (§6.5), from the share sheet's app row or Files: Voice Memos, another recorder, a recording made by a call route outside HoldFn.
- **An incoming call during a capture** (C2): HoldFn asks not to be interrupted by the ring ([`setPrefersNoInterruptionsFromSystemAlerts(true)`](https://developer.apple.com/documentation/avfaudio/avaudiosession/setprefersnointerruptionsfromsystemalerts(_:)); effective only with the banner call style). When the call interrupts, the recording stops and keeps everything before; HoldFn shows "Stopped by a call" only when [`CXCallObserver`](https://developer.apple.com/documentation/callkit/cxcallobserver) reports a call that hasn't ended (§5.3), and **never records again on its own**. **Record Again** starts a new recording.

### 3.3 What waits for a test or a decision

| Route | Waits for | Then |
|---|---|---|
| C3 | Call Lab C-4 | HoldFn's session is not mixable; whatever the system does is what happens. No browser-call code. C-4 tells the owner what to expect |
| C9 | M0: the Mac test M-1 to M-5 | Meetfacts fixes the test calls for (detector, scoped tap, mic track), in the Meetfacts repository |
| C10–C12 | Call Lab C-6 (merge probe), M0, then D4 | M4: one recording line, own line first |
| C16–C18 | D5 | M4: one importer per platform chosen |
| C6 | an Apple API for call audio | closed until then |
| C13–C15, C19 | — | not planned |

### 3.4 Feasibility build

**Mac test** (M0, first: it needs no iPhone code; settles C9, regression for C8), Meetfacts on macOS 26.7.1 and again on 27, default config:

- M-1: `meetfacts meeting` with no call, as a baseline.
- M-2: Place a cellular call from the Mac's Phone app, and separately answer an incoming one on the Mac. Start a Meetfacts recording; talk in turns for 60 s. During the call run `meetfacts meeting` and `ps -axo pid,comm | grep -E "avconferenced|FaceTime|Phone"`.
- M-3: Repeat with a FaceTime audio call, WhatsApp desktop, and one Zoom or Meet call.
- M-4: Repeat M-2 with `"system_audio": {"mode": "only", "apps": ["com.apple.FaceTime"]}`.
- M-5: Repeat M-2 on the built-in speakers, then on AirPods.
- Pass: the system track holds the other voice, the mic track the owner's, both transcribed. Note whether the meeting reminder fired (expected: not), which process `meetfacts meeting` listed, whether M-4 was silent, whether the mic track failed during the call, and whether "Call Recording" appears under More in the Mac's Phone app.

**Call Lab** is a screen inside HoldFn, compiled only into builds made with `scripts/ios-release.sh --lab` (`CALL_LAB` compilation condition), reached from Settings › About › Call Lab. `--lab` builds go to internal TestFlight testers only; TestFlight App Review covers builds for external testers ([Apple](https://developer.apple.com/help/glossary/testflight-app-review/)), so guideline 2.3.1 (no hidden features, [guidelines](https://developer.apple.com/app-store/review/guidelines/)) is not at issue, and an App Store build never contains it. It runs only the two tests that can change a decision: C-4 (Meet in Safari) and C-6 (merge probe, only while the owner weighs D4). The rest is documented by Apple or answered by DTS (§3.1, C2 and C4); the normal recorder's `os_log` (§8.2) with acceptance 7 and 8 covers a call during a recording and a kill during a call. It reuses the recorder's session code and logs everything the app receives.

```
Call Lab                                             inline title
Case        [C-4 Meet in Safari | C-6 Merge probe]
Options     Mix with others                        ○   .mixWithOthers (C-4 only)
Now         Session  active                            or the last error, e.g. '!pri' 561017449
            Input    iPhone Microphone
            Level    −38 dBFS                          per second, from the input tap
            Calls    1 · connected · not on hold       CXCallObserver
            [● Record]  [■ Stop]
Log         14:22:05.120  interruption began  reason=default
            …                                          newest last, monospaced
            [Share Log and Audio]                      JSON Lines + the CAF
```

**Logged, one JSON line per event with a millisecond timestamp:** `rms` every second (dBFS, frames received); `interruption` began/ended with reason, options and `shouldResume`, and on iOS 27 the session's inactive and resumption-recommendation notifications ([interruptions](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)); `route` changes with the input; `call` from [`CXCallObserver`](https://developer.apple.com/documentation/callkit/cxcallobserver) (outgoing, connected, on hold, ended; the UUID's last 4 characters); `activate` attempts with the result or the error code and its four characters; `engine` start, stop and configuration change; app foreground and background.

**Runs** (the owner, on his iPhone, with a second device):

| Test | Steps | Expected if the docs hold | What it changes |
|---|---|---|---|
| C-4 Meet in Safari | Record; join a Meet call in Safari from a second device; talk 30 s on speaker; leave; repeat with Mix with others on | blocked: `began` when Meet starts audio, no frames; allowed: RMS above −50 dBFS throughout, own voice clear, the other side faint | Settles C3: what a note does during a Meet call in Safari |
| C-6 Merge probe (only if D4 is weighed) | Call the second phone; Add Call; dial a third number; Merge; hang up | `call` lines for both calls; after Merge, both connected and neither on hold (no "merged" flag exists) | Whether a recording line (C10–C12) can see the merge to trigger its announcement |

Not in the Lab: screen capture (C5). Even if the microphone output carried the owner's own voice during a call, it would be half a conversation behind a screen-recording indicator, so it would not become a product route.

**Stack tests**, with the normal M1 build. **Precondition for S-1 and S-5:** the owner's iPhone model (§9). `SpeechTranscriber` has hardware requirements Apple doesn't list ([forum, Apple](https://developer.apple.com/forums/thread/801197)), and Apple Intelligence needs an eligible iPhone ([Apple](https://support.apple.com/en-us/121115)).

| Test | Steps | Pass |
|---|---|---|
| S-1 Transcriber | Print `SpeechTranscriber.isAvailable` and `supportedLocales`; install the German asset; transcribe 5 min of the owner's German; once with no speech-recognition authorization and no `NSSpeechRecognitionUsageDescription` | `isAvailable` true and `de-DE` listed (if false: `DictationTranscriber` is added, §8.2); readable German; whether speech authorization is needed (unverified; [Apple's article](https://developer.apple.com/documentation/speech/asking-permission-to-use-speech-recognition) is about server recognition). If it isn't needed, onboarding drops the Speech step |
| S-2 Long and locked | Record 30 min with the phone locked | one file, no kill. A ~50 s kill on iOS 26.5 was reported and is unexplained ([thread 826462](https://developer.apple.com/forums/thread/826462)) |
| S-3 From outside the app | Force-quit HoldFn; lock; start from the Lock Screen control, then the Action button; stop from the Live Activity | recording indicator and Live Activity appear; the file is complete. Records two unverified points: whether one intent can adopt both `AudioRecordingIntent` and `LiveActivityIntent` (§6.4); and whether Stop works on a locked iPhone, since Apple says Live Activity buttons are inactive until unlocked ([Apple](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)) while an intent's default `authenticationPolicy`, `.alwaysAllowed`, lets it run while locked ([Apple](https://developer.apple.com/documentation/appintents/appintent/authenticationpolicy)). Also how an intent opens HoldFn when Live Activities are off (§6.2) |
| S-3b Finishing after a Live Activity stop | As S-3, then check whether a `BGContinuedProcessingTask` submitted from the stop intent is accepted; separately, leave HoldFn right after a foreground Stop of a 20-min recording | if not accepted, transcription waits for the next foreground (the spec's default). Summary and file transcription keep running in the continued-processing task while backgrounded; count `rateLimited` |
| S-4 Live text while locked | Record with the live preview; lock 5 min while speaking; unlock | whether live results continued; the design doesn't depend on it |
| S-5 Summary | `SystemLanguageModel.default.availability`, `contextSize`; summarise a 20-min German transcript in parts; time it; 10 real transcripts with and without `@Generable` | available on the owner's EU account; time recorded; count of `guardrailViolation`; decides D10 |
| S-6 Import | Send a Voice Memos `.m4a` and a 200 MB file to HoldFn from the share sheet; open an `.m4a` in iCloud Drive from Files › Share › HoldFn | each opens HoldFn and is transcribed at once; the iCloud Drive file is downloaded first and stays where it was; Files › On My iPhone › HoldFn shows no `Inbox` folder afterwards (where the system puts its copies with `LSSupportsOpeningDocumentsInPlace` on: `Documents/Inbox` in the Simulator, 10 October 2026; on the device: this test) |
| S-7 Siri | "Aufnahme mit HoldFn starten" on the EU-account iPhone | the intent runs (classic App Shortcuts in the EU: assumed, unverified) |

**Service tests**, only after D4 or D5: carrier merge on the owner's SIM; DTMF "1" through the conference after the merge (decides the announcement trigger); German on-device transcription of an 8 kHz line recording; the easybell SIP client on the Mac for 30+ minutes; the Teams admin consent; the Zoom plan and a private app listing `/users/me/recordings`.

## 4. Consent

**Disabled by the owner on 2026-10-10 (code kept):** `Ask.isEnabled = false` in `iOS/Shared/Store.swift`. Record a Conversation (the button, Record Again) starts recording at the tap, as quick capture does, still as a conversation: no sheet, no 10 s prompt, no `consent` in `meta.json`, and onboarding drops its "Other people" line. The rest of this section is the step as it returns when the switch is set to true.

**Where:** before every recording of other people: Record a Conversation (in the room, or a call on another device's speaker); the Meetfacts call follow-up (D12); any recording line later. Not before quick capture: §201 StGB protects "das nichtöffentlich gesprochene Wort eines anderen", not your own ([§201](https://www.gesetze-im-internet.de/stgb/__201.html)). Quick capture (one tap, Siri, the Action button, Control Center) has no consent step, so onboarding says once: "Recording other people? Use Conversation and ask first." (§5.6).

**Why this shape** (not legal advice): recording someone's private words without permission is an offence in Germany (§201, up to three years). Purely personal use is outside the GDPR ([Art. 2(2)(c)](https://eur-lex.europa.eu/eli/reg/2016/679/oj)); work conversations are in it, the controller must be able to demonstrate consent ([Art. 7(1)](https://eur-lex.europa.eu/eli/reg/2016/679/oj)), and the German regulators require asking **before** recording starts and an active yes; carrying on after a notice is not consent ([DSK resolution, 23 March 2018](https://lfd.niedersachsen.de/download/131914)). So HoldFn asks first, records second, and the recording itself keeps the others' yes.

**The sheet** (medium detent, inline title "Record a Conversation"):

```
Record a Conversation                         Cancel · Everyone Agreed
HoldFn isn't recording yet.                   Headline
In Germany, recording someone without their   textSecondary
agreement is an offence (§ 201 StGB). Ask first.
Ask                                           section
  [Deutsch, Sie | Deutsch, du | English]      segmented, from the recording language
  „Bevor wir anfangen: …"                      Body, selectable, the question below
  footer: If anyone says no, don't record.
```

**Everyone Agreed** (`confirmationAction`) starts the recording; **Cancel** records nothing. For the first 10 s the Capture screen shows: *Ask: „Die Aufnahme läuft – sind alle einverstanden?" Wait for the yes.* Then the others' yes is in the first seconds of the file. `meta.json` keeps `consent: {confirmed_at, language, wording}`, which records only the owner's tap.

**Wording to read out** (whether "geht an niemanden weiter" stays is D11):

- Deutsch, Sie: „Bevor wir anfangen: Ich würde unser Gespräch gern aufnehmen, damit ich es später als Text und Zusammenfassung nachlesen kann. Die Aufnahme bleibt bei mir und geht an niemanden weiter. Sind Sie damit einverstanden?"
- Deutsch, du: „Bevor wir anfangen: Ich würde unser Gespräch gern aufnehmen, damit ich es später als Text und Zusammenfassung nachlesen kann. Die Aufnahme bleibt bei mir und geht an niemanden weiter. Bist du einverstanden?"
- English: "Before we start: I'd like to record this conversation so I can read it back later as text and a summary. The recording stays with me and isn't shared with anyone. Is that all right with you?"
- After starting: „Die Aufnahme läuft – sind alle einverstanden?" / "We're recording now – is everyone OK with that?"

"Bleibt bei mir": the recording is on the owner's iPhone and in his own backups (iCloud Backup if it is on, §7). A third-party processor (C10, C11, C13) would need the processor named in the question.

**A recording line (C10–C12, later)** plays its announcement after the merge and records from the question, so the answer is the first seconds of the file; on no or silence, it deletes everything and hangs up:

> „Hallo, hier ist [Name]. Ich möchte dieses Gespräch aufzeichnen und automatisch verschriftlichen und zusammenfassen lassen, nur für meine eigenen Notizen. Die Aufnahme läuft über [Anbieter] und wird nach [Frist] gelöscht. Sind Sie einverstanden? Bitte sagen Sie ‚Ja' oder drücken Sie die 1. Ohne Zustimmung wird die Aufnahme sofort gelöscht."

## 5. Screens

### 5.1 Structure

- One `NavigationStack`. Root: **Recordings** (large title), the Library. Push: a Recording. Sheets: Capture (large detent; no swipe-down while recording), Record a Conversation (§4), Settings (its own `NavigationStack`, from the `gearshape` toolbar button).
- At the bottom of the Library, over the list, the **capture bar**: the language menu, the record button, Conversation. All `.buttonStyle(.glass)` ([iOS 26](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass)), never glass-prominent.
- Until the microphone has been asked for, the app shows onboarding (§5.6).
- **Appearance** (Settings): Match System, Light, Dark, Chronato's `AppearanceMode` under the key `appearance`.

### 5.2 Library

```
Recordings                                              ⚙
[Search recordings]
Today
  Ideen für den Vortrag                                 Body semibold
  14:20 · 3:12 · Deutsch                                textSecondary
  Drei Beispiele statt Folien, Einstieg mit der Frage…  overview, 2 lines, textSecondary
  Gespräch mit Lena über den Umzug                      
  👥 11:05 · 24:40 · Deutsch                             person.2 for conversations
  ◐ Summarising…                                        the state line replaces the preview
Yesterday
  Recording 18:02                                       no title yet: the time
  ⤓ 18:02 · 0:41 · English                              square.and.arrow.down for imports
  Pick up the parcel before seven…                      the transcript's first words
──────────────────────────────────────────────────────
  [Deutsch ▾]            (  ●  )            [👥 Conversation]
```

- Grouped by day: Today, Yesterday, then dates. Newest first.
- Title: the user's name, else the summary's title, else "Recording 14:20".
- Search (`.searchable`): titles, summaries, transcripts; case- and diacritic-insensitive; every term must appear (Chronato's rule). A result shows the matching line, the terms in semibold, no colour.
- Swipe: **Delete** (to Recently Deleted, §7; no confirmation because it can be undone). Context menu: Copy Transcript, Share…, Rename…, Delete.
- Empty: the system's `ContentUnavailableView`, "No Recordings", "Tap the record button, or touch and hold it to record while you hold."

### 5.3 Capture

**The record button** (centre of the capture bar, 72 pt glass circle; a 26 pt `recordingInk` circle at rest, a 22 pt rounded `recordingInk` square while recording; VoiceOver "Record", "Stop", §5.10). HoldFn's key, on glass:

- **Tap**: starts recording and opens the Capture sheet. Hands-free, like Fn+Shift on the Mac.
- **Touch and hold**: records from touch-down while held. A glass panel above the button shows the level bars and the live words (the Mac overlay's grammar). Releasing after 0.4 s or more stops and opens the new recording. Releasing sooner counts as a tap: it keeps recording and opens the sheet.
- **Language menu** (Deutsch, English): the recording's language, default from Settings.
- **Conversation**: the consent sheet (§4, while its switch is on), then the Capture sheet titled "Conversation".

**The Capture sheet:**

```
Recording                                               inline title ("Conversation")
        ● Recording                                     recordingInk dot + word
        3:12                                            52 pt light, Text(timerInterval:)
        ▁▃▅▂▆▃                                           six level bars, accentInk; hidden from VoiceOver
        Deutsch · iPhone Microphone                     textSecondary: language, current input
  Live text
    Ich muss morgen noch das Angebot fertig machen,     finalised: textPrimary
    und dann …                                          the volatile tail: textSecondary
    footer: A preview. The transcript is made from the recording when you stop.
                        (  ■  )                          Stop where the record button was
```

The thumb doesn't move: Stop sits where Record was. States:

| State | Shown |
|---|---|
| Starting | "Starting…" with a progress indicator. *Recording* appears only when the first buffer has arrived |
| Can't start | the session can't be activated: "HoldFn can't record during a call." when `CXCallObserver` reports a call that hasn't ended, else "Another app is using the microphone."; **Close** |
| Recording | as above |
| No live preview | the live analyzer couldn't start (`insufficientResources`, e.g. while the last recording is still being transcribed, [`SpeechAnalyzer`](https://developer.apple.com/documentation/speech/speechanalyzer)): the Live text section reads "No live preview right now. The transcript is made when you stop."; recording carries on |
| Stopped by a call | an interruption while `CXCallObserver` reports a call that hasn't ended: "Stopped by a call at 14:22", footer "Everything before is kept."; **Record Again** (a new recording), **Done** (opens the recording) |
| Stopped by another app | any other interruption (an alarm, Siri, another app's audio session, [archived guide](https://developer.apple.com/library/archive/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/HandlingAudioInterruptions/HandlingAudioInterruptions.html); no interruption reason names a call, [`InterruptionReason`](https://developer.apple.com/documentation/avfaudio/avaudiosession/interruptionreason)): "Stopped: another app took the microphone. Everything before is kept."; **Record Again**, **Done** |
| No input | after 2 s without buffers while recording: warning "No sound from the microphone"; Stop |
| Low space | when the space left before the 200 MB stop is under one hour (about 315 MB free): warning "Space for about N more minutes", N = 60 × (free − 200 MB) ÷ 115 MB; under 200 MB: stops and keeps everything, "Stopped: this iPhone is almost full. Everything up to 14:52 is kept." |
| 8-hour limit | stops at 8:00:00 and keeps everything, "Stopped at 8 hours, the longest one recording can be." (Live Activities end after 8 h, [ActivityKit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities); what that does to a recording is unverified, so HoldFn stops first) |
| Microphone not allowed | no sheet; an alert "HoldFn can't use the microphone" — "Allow it in Settings › Apps › HoldFn." with **Open Settings** ([`openSettingsURLString`](https://developer.apple.com/documentation/uikit/uiapplication/opensettingsurlstring)) |

**Stop** closes the sheet and opens the new recording (§5.4) over the Library.

### 5.4 Recording

```
‹ Recordings                                   ⧉  ⇪  ⋯     Copy, Share, More
Ideen für den Vortrag                                       Title 2 semibold
Today, 14:20 · 3:12 · Deutsch · Recorded on iPhone          textSecondary; "· Stopped by a call" when it was
[▶]  ━━━━●─────────────  0:42  −2:30   ↺15  15↻            player
[ Summary | Transcript ]                                     segmented
Summary
  Drei Beispiele statt Folien, Einstieg mit der Frage …     overview, Body
  Key points                                                Headline
  • Mit der Frage aus dem Publikum anfangen
  Decisions                                                 omitted when empty
  Action items
  • Beispiele bis Freitag an Lena schicken — Lena           prose; the owner after a dash
  footer: Summarised by Apple Intelligence on this iPhone, from the whole transcript in 2 parts · 14:24
Transcript
  0:00  Ich muss morgen noch das Angebot fertig machen …    timestamp: Subheadline mono, textSecondary
  0:42  Und dann die drei Beispiele …
  footer: Transcribed on this iPhone · Deutsch
```

- **Default tab:** Summary when one exists or is being written, else Transcript.
- **Timestamps** are buttons: seek and play ("Play from 42 seconds" for VoiceOver). Text is selectable.
- **Copy** (`doc.on.doc`) copies the shown tab as plain text; a `.success` haptic and a VoiceOver announcement "Copied".
- **Share** (`square.and.arrow.up`, a [`ShareLink`](https://developer.apple.com/documentation/swiftui/sharelink) menu): Summary, Transcript (text); Audio (`.m4a`, exported from `mic.caf` when shared); Markdown (`transcript.md`, `summary.md` from the folder).
- **More** (`ellipsis.circle`): Rename…, Transcribe Again… (choose the language), Summarise Again, Delete.
- **Summary footer**, always the real provenance: "Summarised by Apple Intelligence on this iPhone", and "from the whole transcript in 2 parts".
- The player is off while a recording runs: "Playback is off while recording."

### 5.5 Settings

One grouped form:

- **Language:** picker Deutsch / English (default: the first of the iPhone's languages that matches, else English). Footer: "HoldFn transcribes each recording in one language. To change it for a recording, use Transcribe Again."
- **Speech model:** one row per language: "Downloaded", "Downloading… 40 %" (from the asset request's progress, [WWDC25-277](https://developer.apple.com/videos/play/wwdc2025/277/)), "Not downloaded" with **Download**. Footer: "Speech is turned into text on this iPhone. The model downloads once and is kept in system storage, not in HoldFn's."
- **Summaries:** Apple Intelligence's status in words (§5.7); toggle **Summarise Automatically**, footer "By Apple Intelligence on this iPhone, for recordings of 2 minutes or more. Otherwise a recording has a Summarise button."
- **Storage:** "Recordings 1.2 GB" (sum of the folders); **Recently Deleted** (count) → list with Recover, Delete Now. Footer: "Recordings are in Files › On My iPhone › HoldFn and in this iPhone's backups."
- **Appearance:** Match System, Light, Dark (`circle.lefthalf.filled`, `sun.max`, `moon`); footer "The Live Activity and the control follow the system."
- **About:** the icon at 56 pt, "HoldFn", "Version 1.0 (build)"; footer "Speak. Continue. HoldFn sends nothing anywhere. Recordings are included in this iPhone's backups." Call Lab (lab builds only).

### 5.6 Onboarding

Inline title "Welcome". The icon at 88 pt, "HoldFn" (Title 2 semibold), "Speak. Continue." in `textSecondary`: the mark large once, then a short list:

- **Microphone** (`mic`): "To record you." **Allow** asks the system ([`requestRecordPermission`](https://developer.apple.com/documentation/avfaudio/avaudioapplication/requestrecordpermission(completionhandler:))). Denied: "Not allowed" and **Open Settings**.
- **Speech** (`waveform`): "To turn speech into text on this iPhone." Shown only if S-1 shows `SpeechTranscriber` needs speech-recognition authorization.
- **German speech model** (`arrow.down.circle`; the language from §5.5): **Download** with progress; offline: "Downloads when this iPhone is online. You can record now."
- **Other people** (`person.2`): "Recording other people? Use Conversation and ask first." (While §4's switch is on.)

**Continue** is enabled once the microphone was answered either way (recording without permission shows §5.3's alert). Footer: "HoldFn sends nothing anywhere. Recordings are included in this iPhone's backups." (With D10, both footers gain "unless you add your own server for summaries".)

### 5.7 States

The pipeline of one recording, with the Library row's state line and the Recording screen. Failures keep the audio, always.

| State | Library state line | Recording screen | Outside the app |
|---|---|---|---|
| Recording | "● Recording 3:12" | opens the Capture sheet | Live Activity (§6.2) |
| Saving | "Saving…" | progress indicator | — |
| Waiting for the speech model | "Waiting for the German speech model" | the same, footer "It downloads when this iPhone is online." and the download's progress | — |
| Waiting to transcribe | "Waiting to transcribe" | "Transcription continues when HoldFn is open." (an import HoldFn was left during; stops from the Live Activity, unless S-3b passes; recordings stopped by an interruption in the background) | — |
| Transcribing | "Transcribing… 40 %" (audio covered / duration) | determinate progress | the system's progress for a `BGContinuedProcessingTask` if the user leaves after Stop ([Apple](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)) |
| Summarising | "Summarising…" | "Summarising — part 2 of 4" | as above |
| Ready | the overview, else the transcript's first words | content | — |
| No speech | "No speech" | "HoldFn didn't hear any speech in this recording." **Transcribe Again…** | — |
| Couldn't transcribe | ⚠ "Couldn't transcribe" | ⚠ the reason; **Try Again** | — |
| No Apple Intelligence | — (the transcript is the content) | Summary tab: the reason | — |
| Couldn't summarise | — | ⚠ the reason (e.g. "Apple Intelligence declined to summarise this transcript."); **Try Again** | — |
| Recovered | metadata "Recovered" | footer "HoldFn stopped unexpectedly during this recording. The audio up to 14:32 is kept." | — |
| Recently Deleted | in Recently Deleted for 30 days | Recover, Delete Now | — |

**No Apple Intelligence**, the reasons in words ([`SystemLanguageModel`](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel); Meetfacts' sentences, for iPhone): off: "Apple Intelligence is off. Turn it on in Settings › Apple Intelligence & Siri."; not eligible: "This iPhone can't run Apple Intelligence."; model not ready: "Apple Intelligence is still downloading its model. HoldFn summarises when it's ready."; language: "Apple Intelligence can't summarise in this language."

**Offline**, honestly: recording, transcription (once the model is on the iPhone) and Apple Intelligence summaries need no connection, so nothing says "offline" until something needs one: the model download.

### 5.8 Honest wording

- *Recording* only while buffers arrive; *Starting…* before.
- *Stopped by a call* only when `CXCallObserver` reports a call that hasn't ended at the interruption; otherwise *Stopped: another app took the microphone*. Never "saved": everything before is kept, and nothing after is recorded.
- HoldFn never starts recording on its own.
- Progress is a percentage only where it is measured (audio covered); otherwise an indeterminate indicator or "part 2 of 4".
- "Copied" only after the pasteboard write; no "Saved", "Synced", "Transcribed successfully"; never "in the cloud".
- No absolute storage claims: recordings are in this iPhone's backups (§7).
- The summary footer names the engine that wrote it.

### 5.9 Motion and haptics

| Event | Treatment |
|---|---|
| Sheets, navigation, menus, search | The system's. |
| The elapsed time | `Text(timerInterval:)` ticks by itself; no per-second app state. |
| Level bars | follow the input while recording; nothing else moves. Reduce Motion: drawn still; the ticking time and *Recording* show the mic is live, and No input still warns. |
| Recording started | `.start` ([`sensoryFeedback`](https://developer.apple.com/documentation/swiftui/sensoryfeedback)) when the first buffer arrives, with *Recording*; not at the tap |
| Recording stopped | `.stop` once the file is closed |
| Copied | `.success` after the pasteboard write |
| A failure (Can't start, Stopped by a call or another app, the low-space stop, Couldn't transcribe, Couldn't summarise, Microphone not allowed) | `.error` |

Nothing animates while idle.

### 5.10 Accessibility

- Dynamic Type throughout. The elapsed time scales (`@ScaledMetric`) and stays on one line with `.minimumScaleFactor(0.5)`, so "h:mm:ss" fits at accessibility sizes. Rows wrap rather than truncate.
- VoiceOver: the record button is "Record" / "Stop", and double-tap toggles (a tap: hands-free recording, Stop ends it). Touch and hold isn't offered with VoiceOver. The elapsed time is spoken as a duration; the level bars are hidden; a Library row is one element (title, time, duration, language, state); timestamps read "Play from 42 seconds"; "Copied" is announced.
- Colour is never the only cue (§2): recording is the dot **and** the word **and** the time; errors are the symbol **and** words.
- Contrast: §2's table.
- Reduce Transparency and Increase Contrast are handled by the system's glass and materials, which HoldFn does not replace.

## 6. System surfaces

### 6.1 Rules for system-drawn views

Chronato's rules apply (its §10): the system re-renders archived control and Live Activity views in modes HoldFn doesn't control, so containers are the system's (the Lock Screen's material); text uses `.primary` and `.secondary`; buttons are `.bordered` with `.tint(.primary)`; the only colour is the caret, `#3A78D6` (≥ 3:1 on the system backgrounds in §2's table; on the Lock Screen material and in tinted or accessory renderings the state is carried by the caret's weight, not its colour), and Ocean `#5E9BF5` in the Dynamic Island. Times use `Text(timerInterval:)` with monospaced digits; nothing else animates. No transcript text on the Lock Screen or in the island: it is private and would not fit the 4 KB Live Activity budget ([ActivityKit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)).

### 6.2 Live Activity and Dynamic Island

Every recording has a Live Activity: required when recording through `AudioRecordingIntent` ("If you don't start a Live Activity, the audio recording stops", [Apple](https://developer.apple.com/documentation/appintents/audiorecordingintent)), and kept for in-app recordings so the Lock Screen always shows that the mic is on. `ContentState`: state (recording, stopped by a call, stopped by another app), the start date for the timer, the language. At Stop it ends and is dismissed. When an interruption stops the recording, it ends with the stopped state, which the default dismissal policy keeps on the Lock Screen for up to four hours ([ActivityKit](https://developer.apple.com/documentation/activitykit/activityuidismissalpolicy/default)).

**Live Activities off for HoldFn** ([`areActivitiesEnabled`](https://developer.apple.com/documentation/activitykit/activityauthorizationinfo/areactivitiesenabled) false): a recording started outside the app would stop (the `AudioRecordingIntent` rule above), so the intent doesn't start one; the control and Siri open HoldFn to the Capture sheet, which records in the foreground (how an intent opens the app: S-3). In-app recordings don't depend on the Live Activity.

| Surface | Recording | Stopped (by a call or another app) |
|---|---|---|
| Island, compact | leading: the mark, *Listening* glyph (white lines, heavy Ocean caret); trailing: the time, Subheadline semibold, 60 pt wide | the system's (an ended activity) |
| Island, minimal | the *Listening* mark | the system's |
| Island, expanded | the mark; the time; "Recording · Deutsch"; **Stop** | the system's |
| Lock Screen | the mark (caret `#3A78D6`); "Recording" and the time (Title 2, monospaced); "Deutsch · iPhone Microphone"; **Stop** | the *Idle* mark; "Stopped by a call at 14:22" or "Stopped: another app took the microphone"; "Everything before is kept."; no button |
| Keyline | Ocean | none |

The caret is the live element: heavy and coloured while recording, thin and grey when stopped. **Stop** runs Stop Recording (§6.4), a `LiveActivityIntent`, so it runs in the app's process, where the recorder is. An intent runs in the widget extension unless it sets `openAppWhenRun` or adopts `AudioPlaybackIntent`, `ForegroundContinuableIntent`, `LiveActivityIntent` or `PushToTalkTransmissionIntent` ([Apple](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)); `AudioRecordingIntent` is not on that list and does not inherit from `LiveActivityIntent` ([Apple](https://developer.apple.com/documentation/appintents/audiorecordingintent)). Whether Stop works while the iPhone is locked: S-3.

### 6.3 Control Center, Lock Screen control, Action button

One control, **HoldFn Recording**, a [`ControlWidgetButton`](https://developer.apple.com/documentation/widgetkit/controlwidgetbutton) whose intent (Record or Stop, §6.4) checks the recorder and starts or stops. The Live Activity and Dynamic Island show the state. Not a `ControlWidgetToggle`: a toggle keeps showing "on" after the app is killed from the App Switcher, and Apple DTS: "There is no supported way to do this" ([thread 763727](https://developer.apple.com/forums/thread/763727)); on the Action button that would mean two presses to start again after a kill or crash. It can sit in Control Center, on the Lock Screen and on the Action button ([WWDC24-10157](https://developer.apple.com/videos/play/wwdc2024/10157/)). Symbol: the SF Symbol `mic`. On the Action button each press starts or stops; hold-to-talk exists only on the in-app record button.

### 6.4 App Intents and Siri

| Intent | Kind | Notes |
|---|---|---|
| Start Recording (optional language) | `AudioRecordingIntent` and `LiveActivityIntent` | Siri and Shortcuts. `AudioRecordingIntent` is the documented way to record from outside the app ([Apple](https://developer.apple.com/documentation/appintents/audiorecordingintent)); `LiveActivityIntent` runs it in the app's process and lets it start the Live Activity from a control without opening the app ([Apple](https://developer.apple.com/documentation/appintents/liveactivityintent)). Adopting both protocols in one intent: unverified (S-3) |
| Record or Stop | the same | the control (§6.3): stops when recording, else starts |
| Stop Recording | `LiveActivityIntent` | the Live Activity's Stop; Siri. As Chronato's state-changing intents |
| Get Latest Transcript | returns text | for Shortcuts: append to a note, send, copy. The iPhone's stand-in for typing at the cursor |

Siri phrases ([`AppShortcutsProvider`](https://developer.apple.com/documentation/appintents/appshortcutsprovider)): "Record with HoldFn", "Stop recording in HoldFn"; „Aufnahme mit HoldFn starten", „Aufnahme in HoldFn beenden". The conversation flow has no intent: it needs the consent sheet (while §4's switch is on).

### 6.5 Open in HoldFn

**HoldFn** in the share sheet's app row and in "Open in…" for audio files: the app declares audio document types ([`CFBundleDocumentTypes`](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundledocumenttypes): `public.audio`, `com.apple.m4a-audio`, `public.mpeg-4-audio`, `com.microsoft.waveform-audio`, `public.aiff-audio`, `public.mp3`), with `LSHandlerRank` Alternate, so HoldFn is never the default app for them. Audio only; no share extension and no App Group (owner decision, 10 October 2026).

The file opens HoldFn itself. SwiftUI's [`onOpenURL`](https://developer.apple.com/documentation/swiftui/view/onopenurl(perform:)) receives it, also the URL a cold launch brings (checked in the Simulator with `simctl openurl`). HoldFn copies it into its own import inbox, `Library/Application Support/Inbox/`, which Files doesn't show: inside the file's security scope when it is opened in place from Files ([`LSSupportsOpeningDocumentsInPlace`](https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace)), and through `NSFileCoordinator`, so a file in iCloud Drive is downloaded before it is read. A file opened in place stays where it is; a copy the system made in `Documents/Inbox/` is removed once copied (one left there without the open reaching HoldFn is received at the next launch or foreground). Then the import as before: exported to `.m4a` in the temporary folder, then its recording folder (kind *imported*, the language from Settings), transcribed at once, since HoldFn is open. A kill or a failed export leaves the inbox file for the next open. A file HoldFn can't copy (e.g. one in iCloud Drive while offline) stays where it was, and HoldFn says so: "HoldFn couldn't open “Neue Aufnahme.m4a”", "It's still where it was." A file that has to be re-encoded (WAV, MP3) appears in the Library once its export has finished. A file AVFoundation can't read (e.g. Ogg Opus voice messages; unverified) becomes a recording that says "HoldFn can't read this file." and keeps the file.

## 7. Data and privacy

**Where.** `Documents/Recordings/<yyyy.MM.dd-HHmm>/`, one folder per recording, in **Meetfacts' session layout**, so a later Mac hand-off (M3) is a folder copy and Meetfacts reads them as they are:

| File | What |
|---|---|
| `meta.json` | `started`, `ended`, `duration_seconds`, `files: {"mic": "mic.caf"}` (Meetfacts' keys); HoldFn's own: `kind` (note, conversation, imported), `locale`, `interrupted` (`{at_ms, reason}`, reason `call` or `other`, §5.3), `consent`, `recovered`, `source_name` for imports |
| `mic.caf` | 16 kHz mono 16-bit LPCM while recording, written buffer by buffer: CAF survives a crash because its data size can stay unset ([CAF spec](https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/CAF_overview/CAF_overview.html)); about 115 MB/h. After a clean stop, AAC in place, still in the CAF container (Meetfacts' `Transcode.toAAC`, about 29 MB/h); a failed compression keeps the LPCM. Shared as `.m4a`, exported when shared (§5.4) |
| `transcript.json`, `.md` | Meetfacts' `Transcript` (`segments: [{speaker, start_ms, end_ms, text}]`, speaker empty in v1) |
| `summary.json`, `.md` | Meetfacts' `MeetingSummary` (title, overview, key points, decisions, action items, engine, date) |
| `name.txt` | the user's name for it |

**Visible in Files** (On My iPhone › HoldFn) through [`UIFileSharingEnabled`](https://developer.apple.com/documentation/bundleresources/information-property-list/uifilesharingenabled) and [`LSSupportsOpeningDocumentsInPlace`](https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace): that is the "export everything". The Library is rebuilt from the folders on every foreground, as Meetfacts does, so a folder changed in Files never breaks it.

**Protection:** `completeUntilFirstUserAuthentication`, so a recording started from the Lock Screen can be written and transcribed while the iPhone stays locked ([Apple](https://developer.apple.com/documentation/foundation/fileprotectiontype/completeuntilfirstuserauthentication)). Recordings are part of the iPhone's backups, like any app data outside the caches ([Apple](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)).

**Recovery:** at launch, a folder with `mic.caf` and no `ended` is finished from the file (Meetfacts' `recoverMeta`), marked `recovered` and transcribed. At an interruption, HoldFn stops: it closes the file and writes `meta.json` with `ended` and `interrupted` before the app can be suspended, so a kill during a call loses nothing. The call finished that take: it reads "Stopped by a call" (§5.4), not Recovered.

**Retention:** kept until deleted. Delete moves the folder to `Documents/Recently Deleted/`; it is removed 30 days later, at a launch. **Delete Now** asks: "Delete this recording now? This can't be undone."

**Export:** per recording, the Share menu (§5.4); everything, through Files.

**Later: iCloud** (M3, D6). Recordings written into a public iCloud Drive folder (`iCloud.com.holdfn.HoldFn`) that Meetfacts watches; the container URL is fetched off the main thread ([Apple](https://developer.apple.com/documentation/foundation/filemanager/url(forubiquitycontaineridentifier:))). Whether Meetfacts (not sandboxed, no iCloud entitlement) reads evicted files is unverified. CloudKit is not planned: it would need Developer ID provisioning profiles for both Mac apps ([Apple](https://developer.apple.com/support/developer-id/)).

**Privacy promises, and how they hold:**

- HoldFn sends audio nowhere. Recordings are app data, so they are in this iPhone's backups, including iCloud Backup if it is on.
- Text leaves the iPhone only when the owner shares or copies it. v1 has no network code; the speech model is downloaded by the system through `AssetInventory`.
- No analytics, no account, no phone-home.
- `PrivacyInfo.xcprivacy`: no tracking, no collected data; required reasons ([Apple](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype)): disk space `E174.1` (the free-space check that stops a recording) and `85F4.1` (shown as minutes left); user defaults `CA92.1` (`AppearanceMode`, Settings); file timestamp `C617.1` (folder sizes and dates in the app container).

## 8. Technical plan

### 8.1 Project

Chronato's iPhone project, copied and renamed, in this repository:

| Item | Value |
|---|---|
| Location | `iOS/HoldFn.xcodeproj` in `weidhaus/holdfn`. It does not reference the root Swift package (an AppKit executable) |
| Folders (Xcode 16 synchronized) | `App/` (app), `Shared/` (app + widget extension, `WIDGET_EXTENSION` in the widget build), `Widgets/`, `Config/` (Info.plist additions) |
| Targets | HoldFn (app), HoldFnWidgets (control, Live Activity) |
| Bundle ids | `com.holdfn.HoldFn` (the Mac app's id, as Chronato's iPhone app shares the Mac's; D1), `.widgets`; both registered in the developer account (10 October 2026) |
| App Group | none, and no entitlements: Open in HoldFn hands a file to the app itself (§6.5); the widget extension's intents run in the app's process (§6.2) |
| Signing | team 5SB3S8ESR3, automatic; TestFlight through `scripts/ios-release.sh` (Chronato's, with `--dry-run` and `--lab`; `--lab` uploads go to the internal testers group only), the App Store Connect API key from the environment, UTC-timestamp build numbers |
| Minimum | iOS 26.0, iPhone only. iOS 27 features behind `if #available` |
| Info.plist | `NSMicrophoneUsageDescription` "HoldFn records your voice and turns it into text on this iPhone."; `UIBackgroundModes` `audio` ([DTS, thread 826462](https://developer.apple.com/forums/thread/826462)); `NSSupportsLiveActivities`; `BGTaskSchedulerPermittedIdentifiers` for the finishing task; `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`; `CFBundleDocumentTypes` for audio, Alternate (§6.5); `ITSAppUsesNonExemptEncryption` NO; `NSSpeechRecognitionUsageDescription` only if S-1 needs it |
| Icon | `../Branding/HoldFn.icon`, referenced (lands with `design/holdfn-mark`, D2); the 88 pt `Brandmark` image from a full-bleed iOS PNG that `make icon` writes, as Chronato's |
| Verification | `-HoldFnFixture <state>`: one argument per row of §5.3's and §5.7's state tables, named after the row (`starting`, `cantStart`, `recording`, `noLivePreview`, `stoppedByCall`, `stoppedByOtherApp`, `noInput`, `lowSpace`, `spaceStop`, `limit`, `micDenied`, `saving`, `waitingForModel`, `waitingToTranscribe`, `transcribing`, `summarising`, `ready`, `noSpeech`, `transcribeFailed`, `noAI`, `summaryFailed`, `recovered`, `recentlyDeleted`), plus `empty`, `library`, `onboarding`; `-HoldFnScreen recording|consent|settings`; `-appearance light|dark`; Debug: `-HoldFnRenderWidgets YES` writes every control and Live Activity state to `Documents/WidgetGallery/*.png`, light and dark. Screenshots to look, never scripted taps |

### 8.2 Engine

- **Recorder** (`Shared/Recorder.swift`, app only): `AVAudioSession` `.record` while recording, `.playback` for the player; activated in the foreground (DTS, [thread 826462](https://developer.apple.com/forums/thread/826462)); from outside the app through `AudioRecordingIntent`: unverified (S-3). `setPrefersNoInterruptionsFromSystemAlerts(true)`. `AVAudioEngine` input tap → `AVAudioConverter` to 16 kHz mono → `AVAudioFile` CAF. Interruptions: the legacy notification on 26, the resumption notifications on 27 ([Apple](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)); at `began`, read `CXCallObserver` for a call that hasn't ended (reason `call`, else `other`), stop, close the file, write `meta.json`, end the Live Activity with the stopped state; never record again by itself. A free-space check before and during recording. Logs session activation, interruptions, route changes and `CXCallObserver` events with `os_log` (subsystem `com.holdfn.HoldFn`, category `recorder`), readable in Console on the Mac.
- **Transcriber** (`Shared/Transcriber.swift`): `SpeechAnalyzer` + `SpeechTranscriber` for the recording's locale, assets through `AssetInventory` ([WWDC25-277](https://developer.apple.com/videos/play/wwdc2025/277/)). `DictationTranscriber`, Apple's path for older hardware ([forum, Apple](https://developer.apple.com/forums/thread/801197)), only if S-1 shows `SpeechTranscriber.isAvailable == false` on the owner's iPhone. Live: buffers in, volatile results as the preview; if the analyzer can't start (`insufficientResources`, the system limits simultaneous analyzers, [Apple](https://developer.apple.com/documentation/speech/speechanalyzer)), the Capture sheet says so (§5.3) and the recording carries on. File transcriptions run one at a time, in a queue. **Final:** if the live analyzer's finalised results cover the whole file without a gap (a foreground take, no interruption, a live preview throughout), they are the transcript at once, which keeps a quick note fast; otherwise the file is analysed again after Stop (`analyzeSequence(from:)`), inside a `BGContinuedProcessingTask` started by the Stop tap ([Apple](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask)) with real progress.
- **Summaries** (`Shared/Summary/`): Meetfacts' `MeetingSummary`, `SummaryPrompt`, `Summarizer` and `AppleSummaryEngine`, copied with one change: the Apple engine chunks by `tokenCount(for:)` against `contextSize` and condenses, Apple's recipe ([TN3193](https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)), instead of truncating. `String` output with [`permissiveContentTransformations`](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/guardrails/permissivecontenttransformations), parsed by `SummaryPrompt.parse`; `@Generable` only if S-5 shows parsing failing. The output language is pinned to the recording's ([Apple](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models)). Apple Intelligence works in the EU and in German since iOS 18.4 ([Apple](https://www.apple.com/newsroom/2025/03/apple-intelligence-features-expand-to-new-languages-and-regions-today/)). Summaries run in the foreground or in the finishing task. `rateLimited` applies only in the background ([Apple](https://developer.apple.com/documentation/foundationmodels/languagemodelsession/generationerror/ratelimited(_:))); whether the finishing task counts as background is unverified (S-3b). `OMLXEngine` (as `ServerEngine`) comes only with D10.
- **Not in v1:** the owner's own server (D10); Apple's Private Cloud Compute model (iOS 27, entitlement, text leaves the phone, [Apple](https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel)); Parakeet or WhisperKit; diarization; vocabulary.

### 8.3 Shared with the Mac app

Little, by copy rather than a package (the art direction's rule for two small apps):

| Shared | How |
|---|---|
| Studio tokens | `iOS/Shared/Studio.swift`, same names and values as `Sources/holdfn/UI/Studio.swift` |
| The mark and the glyph states | numbers from `BrandMark.swift`, drawn in SwiftUI |
| The icon | `Branding/HoldFn.icon`, referenced |
| Summary code, session layout | from the Meetfacts repository (`Summary/`, `SessionStore`, `Transcode`); the chunking fix goes back to Meetfacts |

Not shared: transcription engines (Parakeet and WhisperKit on the Mac, Apple's on the iPhone in v1), hotkey, text injection, licence, trial, Pro, Sparkle. With D10: `OMLX.address` (with the `https` default) and the Keychain service name.

### 8.4 Milestones

| Milestone | Contents | Done when |
|---|---|---|
| **M0 · Mac test** | the Mac test M-1 to M-5 (§3.4) and the Meetfacts follow-ups it calls for; Meetfacts' consent step (D12; switched off for now). No iPhone code | C8 and C9 have results in §3.1, and the owner records a call on the Mac the way the result allows |
| **M1 · v1 TestFlight** | §5–§7: Library, Capture, Conversation with consent (switched off, §4), Recording, Settings, onboarding, Live Activity, control, intents, Open in HoldFn; the Call Lab (C-4, C-6) in `--lab` builds | §8.5 passes; the owner has the build |
| **M2 · Tests** | S-1 to S-7, Call Lab C-4 (C-6 if D4 is weighed); §3.1 updated with results. If S-5 shows Apple's summaries unavailable or poor in German: your server (D10). If S-1 shows weak German, or speakers are wanted: Parakeet v3 and the diarizer through FluidAudio (the Mac apps' engine; iPhone memory and speed unverified) | every unverified point in this spec has a result |
| **M3 · Mac hand-off** (D6) | iCloud Drive folder, Meetfacts watches it; Meetfacts recordings readable on the iPhone | a recording made on the iPhone appears in Meetfacts, and the reverse |
| **M4 · Call routes** (D4, D5) | the chosen recording line with §4's announcement; the chosen transcript importers | its service tests (§3.4) pass |
| Later | Pause and Continue in one file (D9); a Home Screen widget with the last recording; the mark as a custom control symbol | — |

### 8.5 Acceptance (M1)

Simulator, with fixtures, light and dark (the transcriber isn't available in the Simulator, [forum](https://developer.apple.com/forums/thread/802969)):

1. Bars, sheets, buttons and the search are the system's; no cards, tinted rows, fills, shadows or gradients; the accent only as §2 allows; white never on Ocean.
2. Every state of §5.3 and §5.7 reads as specified, with its words, through its `-HoldFnFixture` argument (§8.1); the gallery shows every control and Live Activity state.
3. The HoldFn scheme builds without warnings; `scripts/ios-release.sh --dry-run` passes.

On the owner's iPhone (iOS 26 or later):

4. Tap: *Recording* appears only with the first buffer. Say "eins" the moment the finger lands: "eins" is the first transcript word in 9 of 10 takes. Touch and hold, release: the recording opens with its transcript.
5. A 30-second note recorded in the foreground shows its transcript within 2 s of Stop.
6. 30 minutes locked (S-2): one complete file, no kill.
7. A call during a recording: "Stopped by a call at …"; the audio before is kept; nothing during or after the call is recorded; **Record Again** starts a new recording; HoldFn never records by itself; the `recorder` log shows the interruption and the call. If a Clock alarm interrupts a recording, it reads "Stopped: another app took the microphone."
8. Killed during a recording: the next launch shows it Recovered, with the audio up to the kill. Killed during a call that stopped a recording (7): the call finished the take, so the next launch shows it "Stopped by a call", not Recovered, with the audio up to the call (§7).
9. A 20-minute German recording: a fact said only in the last 2 minutes appears in the summary, and the footer names the engine and the parts. Summarise Automatically off: nothing is summarised until Summarise is tapped. Airplane mode with the model installed: recording, transcript and summary all work.
10. Lock Screen control and Action button with HoldFn force-quit start a recording with the indicator and Live Activity; or, if S-3 fails, open HoldFn and record with no further tap; Stop keeps the file.
11. A Voice Memos `.m4a` sent to HoldFn from the share sheet opens HoldFn and is transcribed at once; killed before it is imported, at the next open (S-6).
12. While §4's switch is on: Record a Conversation never records before **Everyone Agreed**; `meta.json` holds the consent, and the file's first seconds hold the question and the answers.
13. No request leaves the app: Instruments' Network template shows none during record, transcribe, summarise and import; the code has no `URLSession`.

## 9. Owner decisions

**Cost of v1:** no new cost: it uses the existing Developer Program membership; the own server (D10, if chosen) needs HTTPS set up by the owner.

**Owner input before S-1 and S-5:** the iPhone model. The speech model's hardware requirement and Apple Intelligence eligibility both depend on it (§3.4).

| # | Decision | Default in this spec |
|---|---|---|
| D1 | Bundle id `com.holdfn.HoldFn` shared with the Mac app (as Chronato's), and an App Store Connect record "HoldFn" for iOS (created by the owner; the name must be free on the App Store) | shared id. `com.holdfn.HoldFn` and `com.holdfn.HoldFn.widgets` are registered (10 October 2026); the App Store Connect record doesn't exist yet: the owner creates it |
| D2 | First TestFlight waits for `design/holdfn-mark` to merge (icon and mark) | wait (confirmed 10 October 2026: no upload before the merge) |
| D4 | After M2: an iPhone call route — none; own line (C12: easybell + SIP on the always-on Mac, €0.99/mo after 6 months); Telnyx (C11, ≈ $3.50/mo, US processor); Twilio only with a business registration (C10) | none until M2 results |
| D5 | Transcript import for calls joined on the iPhone: Zoom (Pro, meetings you host), Teams (employer's admin consent), Meet (Business Standard), or none | none |
| D6 | Mac hand-off through iCloud Drive (M3) | yes, after M2 |
| D7 | TestFlight only, or the App Store later (App Review 2.5.14 recording indication applies; the Call Lab stays out of release builds; pricing would need a decision). TestFlight builds expire after 90 days ([Apple](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview)), so TestFlight only means a new upload at least every 90 days | TestFlight only |
| D8 | UI language: English with German Siri phrases and consent wording, or a full German localisation | English + German phrases |
| D9 | Pause and Continue in one file: later, if wanted. If kept, the session stays active while paused: the app keeps running only while its session is active ([DTS, thread 826462](https://developer.apple.com/forums/thread/826462)), so Resume from the Lock Screen would otherwise need a background activation | not in v1 |
| D10 | Summaries by your server: only if S-5 shows Apple's summaries unavailable or poor in German. Then: HTTPS only (tailnet certificate or reverse proxy), or also plain HTTP on the home network (Local Network permission, [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), and an ATS exception, [`NSAllowsLocalNetworking`](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking)) | not in v1; HTTPS only if chosen |
| D11 | Wording for work conversations (GDPR applies): say how long recordings are kept, and check your employer's policy before recording colleagues; drop "geht an niemanden weiter" if transcripts are shared | the wording in §4 |
| D12 | Meetfacts consent step: a sheet before every recording, or only when a call is detected | before every recording; the owner disabled it on 2026-10-10 (code kept, meetfacts#13), as HoldFn's (§4) |
