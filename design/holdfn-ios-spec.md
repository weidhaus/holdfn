# HoldFn for iPhone: product and interaction specification

Design handoff · 9 October 2026. HoldFn on the iPhone is a recording client: speak, get a transcript, get a summary. It follows the Meetfacts + HoldFn art direction (`design/application-art-direction.md` in the Meetfacts repository), HoldFn's brand guide (`Branding/brand.md`, on `design/holdfn-mark` until it merges) and takes its structure from Chronato's iPhone spec (`design/chronato-ios-spec.md` in `weidhaus/Chronato`): native iOS 26, the Studio material language (graphite, satin silver, one restrained accent: Ocean), system typography, honest states, no decorative chrome. Measurements are iOS points. Example content is fictional.

**Updated 10 October 2026 (D13–D16):** Parakeet v3 through FluidAudio is the default transcriber and recognises the language by itself; Apple's transcriber is the live preview and the fallback; conversations get Speaker 1 / Speaker 2; the speech model is downloaded once (§5.5, §7, §8.2).

**Updated 11 October 2026 (D18–D19):** Apple Intelligence didn't work for the owner. Summaries get an engine choice: Automatic (Apple Intelligence, else a small on-device model, Qwen3 4B, downloaded only when Download is tapped), the on-device model, or Claude or ChatGPT with the owner's own API key, opt-in, which sends the transcript to Anthropic or OpenAI (§5.5, §5.7, §7, §8.2).

§8 is the plan; `iOS/README.md` says what is built. Claims about Apple APIs link to developer.apple.com, WWDC sessions or Apple engineers on the Developer Forums; anything else is marked *secondary*. *Unverified* means no source confirmed it, and each such point has a test in §3.4.

## 1. Product boundary and intent

**Speak. Continue., on a phone.** The Mac HoldFn types where the cursor is. The iPhone can't: a custom keyboard has no access to the microphone ([archived App Extension guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html); unverified (iOS 8-era archived page)). So HoldFn for iPhone keeps what you said, turns it into text and a summary on the iPhone, and gets out of the way.

Three jobs, in this order:

1. **Quick capture.** Thoughts and dictated words. One tap in the app, or the Action button, Control Center, the Lock Screen or Siri; speak; stop. The transcript is there seconds after Stop. Recordings of 2 minutes or more are also summarised: title, overview, key points, decisions, action items.
2. **Conversations.** Recorded in the room by this iPhone, including a call that is on speaker on *another* device. Same pipeline, after a consent step (§4; switched off for now); the transcript shows Speaker 1, Speaker 2 (D15).
3. **Calls.** A third-party iPhone app cannot get call audio (§3). Calls are recorded where that works: platform calls on the Mac (C8); iPhone and FaceTime calls relayed to the Mac only if the Mac test passes (C9, unverified); or by this iPhone as a conversation when the call is on another device's speaker. Recordings made anywhere else come in through Open in HoldFn (§6.5).

**Not in scope:**
- Dictation into other apps, a HoldFn keyboard (no microphone, above).
- Recording a cellular, FaceTime or VoIP call on the same iPhone; becoming the default dialer (§3).
- Meeting bots, cloud transcription, paid services of HoldFn's own. Each is an owner decision in §9, not v1. (Summaries by Claude or ChatGPT on the owner's own API key are opt-in, D19; audio never leaves the iPhone.)
- Naming speakers or recognising voices across recordings (Meetfacts' voice profiles). Speakers are numbered per recording.
- Choosing the language per recording: Parakeet recognises it (D13). Apple's transcriber, which takes one locale per recording ([Speech](https://developer.apple.com/documentation/speech)), uses the language in Settings only as the live preview and the fallback.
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
| `accentInk` (Ocean `#2F5BFF` / `#8EAAFF`) | 4.63 / 5.17 | 9.34 / 7.57 / 6.20 | 4.5 |
| `recordingInk` = `errorInk` (`#9A2D25` / `#FFB3AA`) | 6.78 / 7.56 | 12.28 / 9.95 / 8.15 | 4.5 |
| `controlBorder` (non-text) | 4.00 / 4.46 | 6.50 / 5.27 / 4.32 | 3.0 |
| `accentFill` `#8EAAFF` (non-text) | **2.01 / 2.25: not on light** | 9.34 / 7.57 / 6.20 | 3.0 |
| Caret on light, amber `#E08A00` (non-text, decorative) | 2.41 / 2.69 | | |
| Caret on dark, amber `#FFB547` (non-text) | | 11.95 / 9.68 / 7.93 | 3.0 |
| white on `accentInk` | 5.17 | **2.25: not allowed** | |

**The accent is allowed for:** the tint (toolbar buttons, links, picker values, checkmarks, command symbols); the level bars while recording (`accentInk`); the Dynamic Island's keyline (`#8EAAFF`, the island is always black).

**The caret is amber** (palette C, `Branding/brand.md`), and amber is nothing else: `#E08A00` on light, `#FFB547` on dark and in the Dynamic Island, picked by the colour scheme. The deeper amber is decorative (2.41:1 on the light grouped background); on the Lock Screen material and in tinted or accessory renderings the state is carried by the caret's weight, not its colour.

**Not allowed:** `accentFill` anywhere light; command-row text (a `textPrimary` title with a tinted symbol, as Chronato); `.borderedProminent` or glass-prominent buttons (white label on `accentInk` is 2.25:1 in dark); fills, cards, row backgrounds, decoration.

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

**Stack tests**, with the normal M1 build. **Precondition for S-1, S-5 and S-8:** the owner's iPhone model (§9). `SpeechTranscriber` has hardware requirements Apple doesn't list ([forum, Apple](https://developer.apple.com/forums/thread/801197)), and Apple Intelligence needs an eligible iPhone ([Apple](https://support.apple.com/en-us/121115)).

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
| S-8 Parakeet on the iPhone | Download the speech model on Wi-Fi; time it. Note the first load ("Preparing…"), then a warm load after a relaunch. Transcribe a 30 s German note, a 30 s English note and a 20-min German recording; watch memory in Xcode's gauge. Record a 10-min conversation of two people in the room, and one with a call on a Mac's speaker. Leave HoldFn right after Stopping a 20-min recording (S-3b) | the model's size (≈ 480 MB measured on the Mac); the first load (FluidAudio measured 3.4 s on an iPhone 16 Pro Max and 4.4 s on an iPhone 13, but with the encoder on the GPU, [Benchmarks](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md); HoldFn keeps FluidAudio's default, the Neural Engine, whose first load on iPhone is unmeasured); the 30 s notes within 2 s of Stop (acceptance 5); each note in its own language with no setting changed; no English phrases at the seams of the German recording (FluidAudio's issue #594, [LongTranscription](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/ASR/LongTranscription.md)); peak memory and no kill, also with Parakeet loaded through a 20-min take in the background (it stays loaded while a take runs); two speakers found in each conversation, not more; whether Parakeet runs in the continued-processing task in the background (GPU work is not allowed in the background, [Apple](https://developer.apple.com/documentation/metal/preparing-your-metal-app-to-run-in-the-background); the Neural Engine: unverified) |
| S-9 On-device summary model (D18) | Note the iPhone model and its RAM. Cold-launch HoldFn 5 times before and after the build that links MLX. Download the summary model on Wi-Fi; time it. Summarise a 20-min German recording, a 5-min English one and a 60-min conversation with Settings › Summaries on On-device Model; watch Xcode's memory gauge and the `summary` log (`os_proc_available_memory()` before loading, peak footprint); once more with Parakeet loaded by a take. Leave HoldFn during a summary; lock the iPhone during one | the download ≈ 2.3 GB; no jetsam kill (if killed: the next launch shows Couldn't summarise, not a loop, §8.2; then lower the context or the owner enables Increased Memory Limit, §8.2); peak footprint under the measured limit with a margin; the time per summary (estimate 1–2 min for 20 min of German); German and English summaries the owner calls usable; leaving HoldFn: no crash, the summary starts again at the next foreground; launch time unchanged (MLX initialises Metal before `main`, [issue #485](https://github.com/ml-explore/mlx-swift/issues/485)) |
| S-10 Cloud summaries (D19) | With the owner's keys: Claude Opus 5.5, then ChatGPT (GPT-6 Astra), on the same 20-min German recording; a wrong key; airplane mode; Summarise Automatically on with Claude, then Stop a 3-min note and leave HoldFn at once | each summary in German, the footer naming the model that answered; the wrong key reads "didn't accept the API key"; offline it waits and sends when online; the App Privacy Report shows `api.anthropic.com` and `api.openai.com` only after they were chosen; the background summary finishes in the continued-processing task |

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
  [Deutsch, Sie | Deutsch, du | English]      segmented, from the language in Settings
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
- At the bottom of the Library, over the list, the **capture bar**: the record button, centred, and Conversation (no language menu: D13). All `.buttonStyle(.glass)` ([iOS 26](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass)), never glass-prominent.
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
                         (  ●  )            [👥 Conversation]
```

- The language in a row is the transcript's (recognised by Parakeet, or the one Apple's transcriber used); a recording without a transcript shows none.

- Grouped by day: Today, Yesterday, then dates. Newest first.
- Title: the user's name, else the summary's title, else "Recording 14:20".
- Search (`.searchable`): titles, summaries, transcripts; case- and diacritic-insensitive; every term must appear (Chronato's rule). A result shows the matching line, the terms in semibold, no colour.
- Swipe: **Delete** (to Recently Deleted, §7; no confirmation because it can be undone). Context menu: Copy Transcript, Share…, Rename…, Delete.
- Empty: the system's `ContentUnavailableView`, "No Recordings", "Tap the record button, or touch and hold it to record while you hold."

### 5.3 Capture

**The record button** (centre of the capture bar, 72 pt glass circle; a 26 pt `recordingInk` circle at rest, a 22 pt rounded `recordingInk` square while recording; VoiceOver "Record", "Stop", §5.10). HoldFn's key, on glass:

- **Tap**: starts recording and opens the Capture sheet. Hands-free, like Fn+Shift on the Mac.
- **Touch and hold**: records from touch-down while held. A glass panel above the button shows the level bars and the live words (the Mac overlay's grammar). Releasing after 0.4 s or more stops and opens the new recording. Releasing sooner counts as a tap: it keeps recording and opens the sheet.
- **Conversation**: the consent sheet (§4, while its switch is on), then the Capture sheet titled "Conversation".

**The Capture sheet:**

```
Recording                                               inline title ("Conversation")
        ● Recording                                     recordingInk dot + word
        3:12                                            52 pt light, Text(timerInterval:)
        ▁▃▅▂▆▃                                           six level bars, accentInk; hidden from VoiceOver
        iPhone Microphone                               textSecondary: current input
  Live text
    Ich muss morgen noch das Angebot fertig machen,     finalised: textPrimary
    und dann …                                          the volatile tail: textSecondary
    footer: A preview in Deutsch. The transcript is made from the recording when you stop.
                        (  ■  )                          Stop where the record button was
```

The thumb doesn't move: Stop sits where Record was. The live text is Apple's transcriber in the language set in Settings (§5.5), so the footer names it; the transcript is made after Stop by Parakeet, in whatever language was spoken (§8.2). States:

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
          or: Summarised by Qwen3 4B on this iPhone, from the whole transcript in 2 parts · 14:24
          or: Summarised by Claude Opus 5.5 at Anthropic, from the whole transcript · 14:24
Transcript
  0:00  Ich muss morgen noch das Angebot fertig machen …    timestamp: Subheadline mono, textSecondary
  0:42  Und dann die drei Beispiele …
  footer: Transcribed by Parakeet on this iPhone · Deutsch
Transcript of a conversation
  Speaker 1                                                 Subheadline semibold, textSecondary; when the speaker changes
  0:00  Also, der Umzug ist jetzt für den 14. November …
  Speaker 2
  0:31  Ist der Transporter schon bestellt?
  footer: Transcribed by Parakeet on this iPhone · Deutsch · 2 speakers
```

- **Default tab:** Summary when one exists or is being written, else Transcript.
- **Timestamps** are buttons: seek and play ("Play from 42 seconds" for VoiceOver). Text is selectable.
- **Copy** (`doc.on.doc`) copies the shown tab as plain text; a `.success` haptic and a VoiceOver announcement "Copied".
- **Share** (`square.and.arrow.up`, a [`ShareLink`](https://developer.apple.com/documentation/swiftui/sharelink) menu): Summary, Transcript (text); Audio (`.m4a`, exported from `mic.caf` when shared); Markdown (`transcript.md`, `summary.md` from the folder).
- **More** (`ellipsis.circle`): Rename…, Transcribe Again… (**Automatically**: Parakeet, shown once it is downloaded; **Deutsch**, **English**: Apple's transcriber in that language, the remedy when Parakeet got the language wrong), Summarise Again, Delete.
- **Speakers** (conversations transcribed by Parakeet, D15): numbered by first appearance; a label above the first line of each turn. One speaker found: no labels. Copy, Share and the summary's input carry them as "Speaker 1: …". A conversation whose transcript has none says why under the transcript footer (`speakers_error`, §7: "The speaker model isn't on this iPhone.", "The speaker model didn't load.", "Speaker separation failed: …", "HoldFn heard only one speaker."; an Apple transcript: "Apple's transcriber can't tell speakers apart.") with **Separate Speakers** (`person.2.wave.2`): the saved transcript's lines labelled, no transcription again (Apple's lines carry real times too); the speaker model first if it is missing, on any network (a tap, D17), and downloaded again if it didn't load; only a tap downloads. It runs in the queue and shows "Separating speakers…". (11 October 2026: the owner's conversation showed neither speakers nor that step; the speaker model can be missing without anything saying so, see §8.2.)
- **Transcript footer**, the real provenance: "Transcribed by Parakeet on this iPhone" or "Transcribed by Apple on this iPhone", the language, and for conversations the number of speakers.
- **Summary footer**, always the real provenance: the engine and where it ran ("Apple Intelligence on this iPhone", "Qwen3 4B on this iPhone", "Claude Opus 5.5 at Anthropic", "GPT-6 Astra at OpenAI": the model the reply names, so a server-side fallback is named as the model that wrote it), and "from the whole transcript in 2 parts". **Summarise Again** uses the engine chosen now.
- The player is off while a recording runs: "Playback is off while recording."

### 5.5 Settings

One grouped form:

- **Live Preview:** picker Deutsch / English (default: the first of the iPhone's languages that matches, else English; the key stays `language`). Footer: "HoldFn recognises the language of each recording by itself. The live preview while you record is in this language, and so is Apple's transcriber when it stands in for Parakeet." No "Automatic" choice: Parakeet takes no language for German or English (FluidAudio's language hint only filters scripts, Latin against Cyrillic, [`TokenLanguageFilter`](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/ASR/TokenLanguageFilter.md)), so this picker only ever meant Apple's preview and fallback.
- **Speech Model:** a row **Speaker Model** after Parakeet's, its own state ("Downloaded · 21 MB", a spinner while it downloads, "Not downloaded · 21 MB" with **Download**, which fetches it alone on any network, or "Waiting for Wi-Fi" with **Download Now**), so Parakeet's "Downloaded" never stands for both. First row **Parakeet v3**: "Downloaded · 483 MB", "Downloading… 40 %" (FluidAudio's download progress), "Preparing…" (its first load, indeterminate), "Not downloaded" with **Download**, "Waiting for Wi-Fi" with **Download Now** (an automatic download waits for Wi-Fi, offline too, D17; a tap downloads on the network there is). Then one row per language for Apple's model, as before: "Downloaded", "Downloading… 40 %" (from the asset request's progress, [WWDC25-277](https://developer.apple.com/videos/play/wwdc2025/277/)), "Not downloaded" with **Download**. Footer: "Speech is turned into text on this iPhone. Parakeet recognises the language and, in a conversation, who spoke. It downloads once from Hugging Face, about 500 MB, and isn't in backups. Apple's models show the live preview and transcribe until Parakeet is ready."
- **Summaries** (D18, D19): picker **Engine** (menu, key `summaryEngine`): **Automatic** (default), **On-device Model**, **Claude**, **ChatGPT**. Then the rows the engine needs, and the toggle **Summarise Automatically** (for recordings of 2 minutes or more; otherwise a recording has a Summarise button), whose footer says where the transcript goes:

  ```
  Summaries
  Engine                 Automatic ⌄
  Apple Intelligence     Available                       or §5.7's reason; Automatic only
  Summary Model          Not downloaded · 2.3 GB  Download   Automatic and On-device Model
                         Downloading… 40 % · Downloaded · 2.3 GB · Download stopped  Download
  API Key                Not added  Add Key…             Claude and ChatGPT; Added  Change Key…
  Model                  Claude Opus 5.5 ⌄               Claude and ChatGPT
  Summarise Automatically                         ●
  footer: the engine's sentence below
  ```

  - **Summary Model** "Qwen3 4B": downloads only when **Download** is tapped, on any network; never by itself (not after a Stop, not on Wi-Fi). The size is on the row before the tap. A download that fails or is left reads "Download stopped" with **Download**, which keeps the files already finished and starts the weights again (swift-huggingface 0.11.0 doesn't resume an interrupted file); after a kill the row reads "Not downloaded · 2.3 GB". Progress as Parakeet's ("Downloading… 40 %"); no "Preparing…" (it loads in about 2 s, *secondary*, §8.2).
  - **API Key**: **Add Key…** pushes a page with one `SecureField` ("sk-ant-…" for Claude, "sk-…" for ChatGPT), **Save** and **Remove Key** (destructive, no confirmation: it can be added again). Footer: "Create a key at console.anthropic.com." / "…at platform.openai.com." and "HoldFn keeps it in this iPhone's keychain. It isn't synced to your other devices." The key is never shown again, only "Added".
  - **Model**, with the price per million tokens in and out as `textSecondary` (from the providers' pages, 11 October 2026): Claude: **Claude Opus 5.5** $4 / $20 (default), Claude Sonnet 5.5 $2 / $10, Claude Haiku 5.5 $0.10 / $0.50 (prompts up to 100K tokens; $0.50 / $2.50 above, said in the Claude footer). ChatGPT: **GPT-6 Astra** $10 / $50 (default; OpenAI: "If you're not sure where to start"), GPT-6.1 Sol $2 / $10, GPT-6 Luna $0.10 / $0.50. Keys `claudeModel`, `openAIModel`.
  - **The first time Claude or ChatGPT is chosen** (once per provider), an alert before the picker takes it: "Send transcripts to Anthropic?" — "With Claude, each summary sends the recording's transcript to Anthropic with your API key. Recordings you already have are sent only when you tap Summarise. Audio stays on this iPhone." **Use Claude** / **Cancel** (Cancel keeps the engine it was). The same for OpenAI with **Use ChatGPT**. The answer and its date are kept (`cloudConsent`), so it isn't asked again. Summarise Automatically sends only recordings started after that date: choosing Claude or ChatGPT never sends the recordings already there, which keep a **Summarise** button (`Engine.sendsAutomatically`).
  - **Footers.** Automatic: "By Apple Intelligence on this iPhone, or by the summary model once it's downloaded. Transcripts stay on this iPhone." On-device Model: "Qwen3 4B runs on this iPhone while HoldFn is open. It downloads once from Hugging Face when you tap Download, about 2.3 GB, and isn't in backups. Transcripts stay on this iPhone." Claude: "Each summary sends the transcript to Anthropic with your API key; you pay Anthropic for it. Claude Haiku 5.5's prices are for transcripts up to 100,000 tokens; above that, $0.50 / $2.50. Anthropic deletes API requests within 30 days, keeps any its safety systems flag up to 2 years, and doesn't train on them (its terms). Audio stays on this iPhone." ChatGPT: "Each summary sends the transcript to OpenAI with your API key; you pay OpenAI for it. HoldFn asks OpenAI not to store the reply; OpenAI keeps abuse-monitoring logs up to 30 days and doesn't train on API data (its terms). Audio stays on this iPhone." ([Anthropic](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data), [OpenAI](https://developers.openai.com/api/docs/guides/your-data).)
- **Storage:** "Recordings 1.2 GB" (sum of the folders); **Recently Deleted** (count) → list with Recover, Delete Now. Footer: "Recordings are in Files › On My iPhone › HoldFn and in this iPhone's backups."
- **Last Shared File** (only once a file has been opened in HoldFn, §6.5): one line, selectable — "Sprachmemo.m4a — received · 11 Oct 2026 at 13:40:02", or, where it wasn't, the system's reason for the copy failing, with "(no access to the file)" after it when the security scope was refused. Footer: "The last file opened in HoldFn from a share sheet or from Files, and what came of it. Nothing here after a share means the open never reached HoldFn." Added 11 October 2026: a share that fails on an iPhone otherwise says only "HoldFn couldn't open …" once, and the why is a unified-log line that wants a Mac to read; this is the same sentence, kept, and it tells an open that never arrived from one HoldFn couldn't take.
- **Appearance:** Match System, Light, Dark (`circle.lefthalf.filled`, `sun.max`, `moon`); footer "The Live Activity and the control follow the system."
- **About:** the icon at 56 pt, "HoldFn", "Version 1.0 (build)"; **Acknowledgements** (a pushed page of text: FluidAudio, Apache 2.0, with the fastcluster BSD notice and VBx, Apache 2.0, it includes; Parakeet TDT 0.6B v3, NVIDIA, CC BY 4.0, converted by Fluid Inference; the speaker model, from pyannote community-1 and WeSpeaker, CC BY 4.0, converted by Fluid Inference; as `MODELS.md` and the Mac's notices; each with a link to its licence, as Apache 2.0 §4(a) and CC BY 4.0 §3(a)(1)(C) ask); footer "Speak. Continue. HoldFn downloads its speech model once. Your recordings and transcripts stay on this iPhone, unless you choose Claude or ChatGPT for summaries, and recordings are included in its backups." Call Lab (lab builds only). Acknowledgements gains: Qwen3 4B Instruct 2507 (Apache 2.0, Qwen team, Alibaba Cloud; converted to MLX by mlx-community), MLX Swift and mlx-swift-lm (MIT, Apple) with MLX's third-party notices in full (its `ACKNOWLEDGMENTS.md`: PocketFFT's BSD notice among them), swift-transformers, swift-huggingface, swift-jinja, swift-collections and swift-crypto (Apache 2.0), yyjson (MIT); `MODELS.md` records the model as it records Parakeet.

### 5.6 Onboarding

Inline title "Welcome". The icon at 88 pt, "HoldFn" (Title 2 semibold), "Speak. Continue." in `textSecondary`: the mark large once, then a short list:

- **Microphone** (`mic`): "To record you." **Allow** asks the system ([`requestRecordPermission`](https://developer.apple.com/documentation/avfaudio/avaudioapplication/requestrecordpermission(completionhandler:))). Denied: "Not allowed" and **Open Settings**.
- **Speech** (`waveform`): "To turn speech into text on this iPhone." Shown only if S-1 shows `SpeechTranscriber` needs speech-recognition authorization.
- **Speech model** (`arrow.down.circle`): "About 500 MB, once. Then HoldFn works offline." **Download** fetches Parakeet and Apple's model for the language in §5.5, on any network (D17), with Parakeet's progress; if it fails: "Downloads by itself on Wi-Fi. You can record now."
- **Other people** (`person.2`): "Recording other people? Use Conversation and ask first." (While §4's switch is on.)

**Continue** is enabled once the microphone was answered either way (recording without permission shows §5.3's alert). Footer: "HoldFn downloads its speech model once. Your recordings and transcripts stay on this iPhone, unless you choose Claude or ChatGPT for summaries, and recordings are included in its backups." (as About's). Onboarding offers neither the summary model nor a cloud engine: both are chosen in Settings (D18, D19). (With D10, the footers gain "unless you add your own server for summaries".)

### 5.7 States

The pipeline of one recording, with the Library row's state line and the Recording screen. Failures keep the audio, always.

| State | Library state line | Recording screen | Outside the app |
|---|---|---|---|
| Recording | "● Recording 3:12" | opens the Capture sheet | Live Activity (§6.2) |
| Saving | "Saving…" | progress indicator | — |
| Downloading the speech model | — (recordings meanwhile go to Apple's transcriber, if its model is here) | — | Settings and onboarding: "Downloading… 40 %", then "Preparing…" (§5.5) |
| Waiting for the speech model | "Waiting for the speech model" (neither Parakeet nor Apple's model for the language is on the iPhone) | the same, footer "HoldFn is downloading its speech model, about 500 MB. Then it works offline." with Parakeet's progress; after a download on Wi-Fi that failed: "It downloads when this iPhone is online."; offline, on cellular or in Low Data Mode: Waiting for Wi-Fi, below | — |
| Waiting for Wi-Fi | — (Apple's transcriber writes recordings meanwhile, if its model is here; else "Waiting for the speech model") | Waiting for the speech model, footer "HoldFn waits for Wi-Fi to download it, about 500 MB." and **Download Now** | Settings: "Waiting for Wi-Fi" with **Download Now** (§5.5, D17); offline too, so it starts by itself when Wi-Fi comes |
| Waiting to transcribe | "Waiting to transcribe" | "Transcription continues when HoldFn is open." (an import HoldFn was left during; stops from the Live Activity, unless S-3b passes; recordings stopped by an interruption in the background) | — |
| Transcribing | "Transcribing… 40 %" (audio covered / duration) | determinate progress | the system's progress for a `BGContinuedProcessingTask` if the user leaves after Stop ([Apple](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)) |
| Separating speakers | "Separating speakers…" (conversations, after Parakeet) | indeterminate indicator, "Separating speakers…"; the transcript appears with its speakers | as above |
| Summarising | "Summarising…" | "Summarising — part 2 of 4" | as above |
| Ready | the overview, else the transcript's first words | content | — |
| No speech | "No speech" | "HoldFn didn't hear any speech in this recording." **Transcribe Again…** | — |
| Couldn't transcribe | ⚠ "Couldn't transcribe" (Parakeet and then Apple's transcriber failed, or Apple's alone before Parakeet is here) | ⚠ the reason; **Try Again** | — |
| No summary engine | — (the transcript is the content) | Summary tab, by the engine chosen (§5.5): Automatic: Apple Intelligence's reason (below), then "Or download the summary model in Settings › Summaries, about 2.3 GB."; On-device Model: "Download the summary model in Settings › Summaries, about 2.3 GB."; Claude or ChatGPT without a key: "Add your Anthropic API key in Settings › Summaries." ("OpenAI" for ChatGPT); **Settings…** opens Settings | — |
| Downloading the summary model | — | Summary tab, while the engine waits for it: "Downloading the summary model… 40 %" | Settings: "Downloading… 40 %"; after a failure, offline included: "Download stopped" with **Download**. It never starts or restarts by itself (D18) |
| Waiting to summarise | — | On-device model, HoldFn left: "The summary model runs while HoldFn is open." Claude or ChatGPT, offline: "Summarises when this iPhone is online. Then the transcript goes to Anthropic." ("OpenAI") | — |
| Couldn't summarise | — | ⚠ the reason; **Try Again**. "Apple Intelligence declined to summarise this transcript." / "Claude declined…" / "ChatGPT declined…" (a refusal); "Anthropic didn't accept the API key. Check it in Settings › Summaries." (401; "OpenAI" alike); "Anthropic is busy, or your key's rate limit is reached. Try again in a minute." (429, 529, 503 after two retries); "Your Anthropic account can't use Claude Opus 5.5. Choose another model in Settings › Summaries." (404); the provider's own message for anything else it refuses (out of credit, spend limit, region, request too large), after "Anthropic said:"; "The summary was cut off." (the reply hit its token limit); "This iPhone doesn't have enough free memory for the summary model right now. Close other apps and try again."; "HoldFn stopped while the summary model was running." (a launch found the on-device run unfinished, §8.2: not started again by itself) | — |
| Recovered | metadata "Recovered" | footer "HoldFn stopped unexpectedly during this recording. The audio up to 14:32 is kept." | — |
| Recently Deleted | in Recently Deleted for 30 days | Recover, Delete Now | — |

**No Apple Intelligence**, the reasons in words ([`SystemLanguageModel`](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel); Meetfacts' sentences, for iPhone): `appleIntelligenceNotEnabled`: "iOS reports Apple Intelligence as unavailable to apps. Check that Apple Intelligence is on, that Siri (or Press Side Button for Siri) is on, and that Siri's language is the same as the iPhone's." iOS returns that reason not only when the toggle is off (D16): also when Siri is off (iOS 27, Apple Developer Forums [thread 835211](https://developer.apple.com/forums/thread/835211), *secondary*) and when Siri's language differs from the iPhone's (*secondary*, [thread 805378](https://developer.apple.com/forums/thread/805378)), so "Apple Intelligence is off" was wrong while it was on. Not eligible: "This iPhone can't run Apple Intelligence."; model not ready: "Apple Intelligence is still downloading its model. HoldFn summarises when it's ready."; language: "Apple Intelligence can't summarise in this language." Every refresh logs the raw availability with `os_log` (subsystem `com.holdfn.HoldFn`, category `summary`).

**Offline**, honestly: recording, transcription (once the model is on the iPhone), Apple Intelligence and the on-device summary model (once downloaded) need no connection, so nothing says "offline" until something needs one: the speech model's download, which by itself waits for Wi-Fi (D17); the summary model's download, which stops and waits for a tap; a Claude or ChatGPT summary, which waits for a connection and says so (Waiting to summarise).

### 5.8 Honest wording

- *Recording* only while buffers arrive; *Starting…* before.
- *Stopped by a call* only when `CXCallObserver` reports a call that hasn't ended at the interruption; otherwise *Stopped: another app took the microphone*. Never "saved": everything before is kept, and nothing after is recorded.
- HoldFn never starts recording on its own.
- Progress is a percentage only where it is measured (audio covered); otherwise an indeterminate indicator or "part 2 of 4".
- "Copied" only after the pasteboard write; no "Saved", "Synced", "Transcribed successfully"; never "in the cloud".
- No absolute storage claims: recordings are in this iPhone's backups (§7).
- The summary footer and the transcript footer name the engine that wrote them; a cloud summary also names the company ("at Anthropic", "at OpenAI"). Never "in the cloud", "AI", "securely" or "privately" for a cloud engine: say who gets the transcript.
- No language is shown for a recording until its transcript says which one was spoken.
- "HoldFn downloads its speech model once", never "sends nothing anywhere": the download is a network request (§7).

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

Chronato's rules apply (its §10): the system re-renders archived control and Live Activity views in modes HoldFn doesn't control, so containers are the system's (the Lock Screen's material); text uses `.primary` and `.secondary`; buttons are `.bordered` with `.tint(.primary)`; the only colour is the caret, amber (§2): `#E08A00` on light and `#FFB547` on dark and in the Dynamic Island (on the Lock Screen material and in tinted or accessory renderings the state is carried by the caret's weight, not its colour). Times use `Text(timerInterval:)` with monospaced digits; nothing else animates. No transcript text on the Lock Screen or in the island: it is private and would not fit the 4 KB Live Activity budget ([ActivityKit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)).

### 6.2 Live Activity and Dynamic Island

Every recording has a Live Activity: required when recording through `AudioRecordingIntent` ("If you don't start a Live Activity, the audio recording stops", [Apple](https://developer.apple.com/documentation/appintents/audiorecordingintent)), and kept for in-app recordings so the Lock Screen always shows that the mic is on. `ContentState`: state (recording, stopped by a call, stopped by another app), the start date for the timer, the input (no language: it isn't known until the transcript, D13). At Stop it ends and is dismissed. When an interruption stops the recording, it ends with the stopped state, which the default dismissal policy keeps on the Lock Screen for up to four hours ([ActivityKit](https://developer.apple.com/documentation/activitykit/activityuidismissalpolicy/default)).

**Live Activities off for HoldFn** ([`areActivitiesEnabled`](https://developer.apple.com/documentation/activitykit/activityauthorizationinfo/areactivitiesenabled) false): a recording started outside the app would stop (the `AudioRecordingIntent` rule above), so the intent doesn't start one; the control and Siri open HoldFn to the Capture sheet, which records in the foreground (how an intent opens the app: S-3). In-app recordings don't depend on the Live Activity.

| Surface | Recording | Stopped (by a call or another app) |
|---|---|---|
| Island, compact | leading: the mark, *Listening* glyph (white lines, heavy amber caret); trailing: the time, Subheadline semibold, 60 pt wide | the system's (an ended activity) |
| Island, minimal | the *Listening* mark | the system's |
| Island, expanded | the mark; the time; "Recording"; **Stop** | the system's |
| Lock Screen | the mark (amber caret); "Recording" and the time (Title 2, monospaced); "iPhone Microphone"; **Stop** | the *Idle* mark; "Stopped by a call at 14:22" or "Stopped: another app took the microphone"; "Everything before is kept."; no button |
| Keyline | Ocean `#8EAAFF` | none |

The caret is the live element: heavy and coloured while recording, thin and grey when stopped. **Stop** runs Stop Recording (§6.4), a `LiveActivityIntent`, so it runs in the app's process, where the recorder is. An intent runs in the widget extension unless it sets `openAppWhenRun` or adopts `AudioPlaybackIntent`, `ForegroundContinuableIntent`, `LiveActivityIntent` or `PushToTalkTransmissionIntent` ([Apple](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)); `AudioRecordingIntent` is not on that list and does not inherit from `LiveActivityIntent` ([Apple](https://developer.apple.com/documentation/appintents/audiorecordingintent)). Whether Stop works while the iPhone is locked: S-3.

### 6.3 Control Center, Lock Screen control, Action button

One control, **HoldFn Recording**, a [`ControlWidgetButton`](https://developer.apple.com/documentation/widgetkit/controlwidgetbutton) whose intent (Record or Stop, §6.4) checks the recorder and starts or stops. The Live Activity and Dynamic Island show the state. Not a `ControlWidgetToggle`: a toggle keeps showing "on" after the app is killed from the App Switcher, and Apple DTS: "There is no supported way to do this" ([thread 763727](https://developer.apple.com/forums/thread/763727)); on the Action button that would mean two presses to start again after a kill or crash. It can sit in Control Center, on the Lock Screen and on the Action button ([WWDC24-10157](https://developer.apple.com/videos/play/wwdc2024/10157/)). Symbol: the SF Symbol `mic`. On the Action button each press starts or stops; hold-to-talk exists only on the in-app record button.

### 6.4 App Intents and Siri

| Intent | Kind | Notes |
|---|---|---|
| Start Recording (optional language: the live preview's and the fallback's, §5.5) | `AudioRecordingIntent` and `LiveActivityIntent` | Siri and Shortcuts. `AudioRecordingIntent` is the documented way to record from outside the app ([Apple](https://developer.apple.com/documentation/appintents/audiorecordingintent)); `LiveActivityIntent` runs it in the app's process and lets it start the Live Activity from a control without opening the app ([Apple](https://developer.apple.com/documentation/appintents/liveactivityintent)). Adopting both protocols in one intent: unverified (S-3) |
| Record or Stop | the same | the control (§6.3): stops when recording, else starts |
| Stop Recording | `LiveActivityIntent` | the Live Activity's Stop; Siri. As Chronato's state-changing intents |
| Get Latest Transcript | returns text | for Shortcuts: append to a note, send, copy. The iPhone's stand-in for typing at the cursor |

Siri phrases ([`AppShortcutsProvider`](https://developer.apple.com/documentation/appintents/appshortcutsprovider)): "Record with HoldFn", "Stop recording in HoldFn"; „Aufnahme mit HoldFn starten", „Aufnahme in HoldFn beenden". The conversation flow has no intent: it needs the consent sheet (while §4's switch is on).

### 6.5 Open in HoldFn

**HoldFn** in the share sheet's app row and in "Open in…" for audio files: the app declares audio document types ([`CFBundleDocumentTypes`](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundledocumenttypes): `public.audio`, `com.apple.m4a-audio`, `public.mpeg-4-audio`, `com.microsoft.waveform-audio`, `public.aiff-audio`, `public.mp3`), with `LSHandlerRank` Alternate, so HoldFn is never the default app for them. Audio only; no share extension and no App Group (owner decision, 10 October 2026).

The file opens HoldFn itself. SwiftUI's [`onOpenURL`](https://developer.apple.com/documentation/swiftui/view/onopenurl(perform:)) receives it, also the URL a cold launch brings (checked in the Simulator with `simctl openurl`). HoldFn copies it into its own import inbox, `Library/Application Support/Inbox/`, which Files doesn't show: inside the file's security scope when it is opened in place from Files ([`LSSupportsOpeningDocumentsInPlace`](https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace)), and through `NSFileCoordinator`, so a file in iCloud Drive is downloaded before it is read. A file opened in place stays where it is; a copy the system made in `Documents/Inbox/` is removed once copied (one left there without the open reaching HoldFn is received at the next launch or foreground). Then the import as before: exported to `.m4a` in the temporary folder, then its recording folder (kind *imported*, the language from Settings), transcribed at once, since HoldFn is open. A kill or a failed export leaves the inbox file for the next open. A coordinated read that fails is tried once more as a plain copy inside the same scope, the sender's temporary export being a file `NSFileCoordinator` has no business with. A file HoldFn can't copy (e.g. one in iCloud Drive while offline) stays where it was, and HoldFn says so: "HoldFn couldn't open “Neue Aufnahme.m4a”", then why — the system's reason for the copy failing, and "(no access to the file)" where the security scope was refused, that being the one thing a share sheet's hand-over needs and a Files open doesn't — and "It's still where it was." The same line, with the time, stays in Settings › Last Shared File (§5.5). A file that has to be re-encoded (WAV, MP3) appears in the Library once its export has finished. A file AVFoundation can't read (e.g. Ogg Opus voice messages; unverified) becomes a recording that says "HoldFn can't read this file." and keeps the file.

## 7. Data and privacy

**Where.** `Documents/Recordings/<yyyy.MM.dd-HHmm>/`, one folder per recording, in **Meetfacts' session layout**, so a later Mac hand-off (M3) is a folder copy and Meetfacts reads them as they are:

| File | What |
|---|---|
| `meta.json` | `started`, `ended`, `duration_seconds`, `files: {"mic": "mic.caf"}` (Meetfacts' keys); HoldFn's own: `kind` (note, conversation, imported), `locale` (the language in Settings until Parakeet's transcript replaces it with the language it recognised, §8.2), `interrupted` (`{at_ms, reason}`, reason `call` or `other`, §5.3), `consent`, `recovered`, `source_name` for imports, `speakers_error` (why a conversation Parakeet transcribed has no speakers, §5.4; Transcribe Again and a successful Separate Speakers clear it), `summary_running` (an on-device summary under way, §8.2) |
| `mic.caf` | 16 kHz mono 16-bit LPCM while recording, written buffer by buffer: CAF survives a crash because its data size can stay unset ([CAF spec](https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/CAF_overview/CAF_overview.html)); about 115 MB/h. After a clean stop, AAC in place, still in the CAF container (Meetfacts' `Transcode.toAAC`, about 29 MB/h); a failed compression keeps the LPCM. Shared as `.m4a`, exported when shared (§5.4) |
| `transcript.json`, `.md` | Meetfacts' `Transcript` (`segments: [{speaker, start_ms, end_ms, text}]`; speaker "Speaker 1", "Speaker 2" in a conversation transcribed by Parakeet, else empty; `engine`/`model` "parakeet"/"parakeet-tdt-0.6b-v3-coreml", Meetfacts' strings, or "Apple SpeechTranscriber"/the locale) |
| `summary.json`, `.md` | Meetfacts' `MeetingSummary` (title, overview, key points, decisions, action items, engine, date) |
| `name.txt` | the user's name for it |

**Visible in Files** (On My iPhone › HoldFn) through [`UIFileSharingEnabled`](https://developer.apple.com/documentation/bundleresources/information-property-list/uifilesharingenabled) and [`LSSupportsOpeningDocumentsInPlace`](https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace): that is the "export everything". The Library is rebuilt from the folders on every foreground, as Meetfacts does, so a folder changed in Files never breaks it.

**The speech model** stays where FluidAudio puts it, as on the Mac: `Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3/` (461 MB: the encoder 425 MB, decoder 23 MB, joint 12 MB, measured on the Mac on 10 October 2026; 483 MB of files, 495 MB on disk, in the Simulator) and `…/speaker-diarization/` (21 MB, the offline pipeline's files; Meetfacts' "~130 MB" comment predates it): about 505 MB the first time. Before the download's first file HoldFn sets `isExcludedFromBackup` on `Application Support/FluidAudio`, so partial files aren't backed up either: it can be downloaded again, so it shouldn't fill iCloud Backup ([Apple](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)); Caches would let the system delete it and cost another 500 MB. Not in Files (it is under `Library`). Removed with the app; no Delete button in v1.

**The summary model** (D18), only after **Download**: `Library/Application Support/SummaryModel/`, swift-huggingface's cache layout (`models--mlx-community--Qwen3-4B-Instruct-2507-4bit/` with `blobs/` and a `snapshots/<revision>/` of links): `model.safetensors` 2,263 MB plus 17 MB of tokenizer and configuration, 2.28 GB, one copy (the cache path is loaded directly, not copied to a second folder). `isExcludedFromBackup` on `SummaryModel` before the first file, for Parakeet's reasons. Not in Files. Removed with the app; no Delete button in v1 (*ponytail:* add one if 2.3 GB on a phone that uses Claude matters).

**API keys** (D19): the Keychain, generic passwords, service `com.holdfn.HoldFn.summaries`, account `anthropic` or `openai`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronizable: never synced to other devices or restored to a new one, and readable by the finishing task while the iPhone is locked, as the recordings are (`completeUntilFirstUserAuthentication`). Never in `UserDefaults`, files, logs or `meta.json`.

**Protection:** `completeUntilFirstUserAuthentication`, so a recording started from the Lock Screen can be written and transcribed while the iPhone stays locked ([Apple](https://developer.apple.com/documentation/foundation/fileprotectiontype/completeuntilfirstuserauthentication)). Recordings are part of the iPhone's backups, like any app data outside the caches ([Apple](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)).

**Recovery:** at launch, a folder with `mic.caf` and no `ended` is finished from the file (Meetfacts' `recoverMeta`), marked `recovered` and transcribed. At an interruption, HoldFn stops: it closes the file and writes `meta.json` with `ended` and `interrupted` before the app can be suspended, so a kill during a call loses nothing. The call finished that take: it reads "Stopped by a call" (§5.4), not Recovered.

**Retention:** kept until deleted. Delete moves the folder to `Documents/Recently Deleted/`; it is removed 30 days later, at a launch. **Delete Now** asks: "Delete this recording now? This can't be undone."

**Export:** per recording, the Share menu (§5.4); everything, through Files.

**Later: iCloud** (M3, D6). Recordings written into a public iCloud Drive folder (`iCloud.com.holdfn.HoldFn`) that Meetfacts watches; the container URL is fetched off the main thread ([Apple](https://developer.apple.com/documentation/foundation/filemanager/url(forubiquitycontaineridentifier:))). Whether Meetfacts (not sandboxed, no iCloud entitlement) reads evicted files is unverified. CloudKit is not planned: it would need Developer ID provisioning profiles for both Mac apps ([Apple](https://developer.apple.com/support/developer-id/)).

**Privacy promises, and how they hold:**

- HoldFn sends audio nowhere. Recordings are app data, so they are in this iPhone's backups, including iCloud Backup if it is on.
- Text leaves the iPhone only when the owner shares or copies it, or when the owner has chosen Claude or ChatGPT in Settings › Summaries and confirmed it (D19): then each summary sends the transcript (its text, with speaker labels in a conversation) and the language instruction to `api.anthropic.com` or `api.openai.com`, with the owner's key. Nothing else goes with it: no audio, no title, no name, no date. Anthropic deletes API inputs and outputs within 30 days ([Anthropic](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data)); HoldFn sends OpenAI `store: false`, so the response isn't kept for retrieval, and OpenAI keeps abuse-monitoring logs up to 30 days ([OpenAI](https://developers.openai.com/api/docs/guides/your-data)); neither trains on API data by default (same pages). Automatic and On-device Model never choose a cloud engine, and a cloud engine never falls back to another.
- **Network requests**, all of them: (1) the speech model's download (D14, below); (2) the summary model's download, only when **Download** is tapped (D18): `huggingface.co` (the revision's file listing and files, which redirect to Hugging Face's download hosts) through swift-huggingface's `HubClient`, no token, nothing about the owner; (3) with Claude or ChatGPT chosen, the summary requests to that one provider (D19, §8.2). HoldFn's own code has one `URLSession`, in `Shared/Summary/CloudSummaryEngine.swift`.
- **The speech model's download (D14):** Parakeet v3 and the speaker model, from `huggingface.co` (its file listing and files, which redirect to Hugging Face's download hosts), through FluidAudio's own downloader, once, the first time they're needed: by itself only on Wi-Fi, on any network when **Download** is tapped (§8.2, D17). Hugging Face sees the iPhone's IP address and which public files it fetches; nothing about the owner or the recordings. Apple's models are downloaded by the system through `AssetInventory`. FluidAudio runs with `ModelHub.offlineMode` on, lifted only while HoldFn downloads: a model that fails to load is not deleted and downloaded again by FluidAudio ([`ModelHub.loadModels`](https://github.com/FluidInference/FluidAudio)); HoldFn deletes Parakeet's folder, Settings shows "Not downloaded", and the download's rules (§8.2) apply again.
- No analytics, no account, no phone-home.
- `PrivacyInfo.xcprivacy`: no tracking, no collected data (unchanged: fetching public model files collects nothing; a transcript the owner sends to Anthropic or OpenAI on his own account is not collected by HoldFn's developer, a reading to check again before any App Store release, D7; FluidAudio ships no manifest and its file-size reads fall under `C617.1` below); required reasons ([Apple](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype)): disk space `E174.1` (the free-space check that stops a recording) and `85F4.1` (shown as minutes left); user defaults `CA92.1` (`AppearanceMode`, Settings); file timestamp `C617.1` (folder sizes and dates in the app container).

## 8. Technical plan

### 8.1 Project

Chronato's iPhone project, copied and renamed, in this repository:

| Item | Value |
|---|---|
| Location | `iOS/HoldFn.xcodeproj` in `weidhaus/holdfn`. It does not reference the root Swift package (an AppKit executable) |
| Folders (Xcode 16 synchronized) | `App/` (app), `Shared/` (app + widget extension, `WIDGET_EXTENSION` in the widget build), `Widgets/`, `Config/` (Info.plist additions) |
| Targets | HoldFn (app), HoldFnWidgets (control, Live Activity) |
| Bundle ids | `com.holdfn.HoldFn` (the Mac app's id, as Chronato's iPhone app shares the Mac's; D1), `.widgets`; both registered in the developer account (10 October 2026) |
| Package | [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.15.5, exact (the version both Mac apps resolve; 0.x minors rename API; it supports iOS 17 and later, so nothing newer is needed), Apache 2.0 (its `LICENSE`; it compiles in fastcluster, BSD 2-clause, and VBx, Apache 2.0, both in its `ThirdPartyLicenses/`): Acknowledgements (§5.5). Linked into the app target only: the widget extension compiles `Shared/` but must not carry it, so `Shared/Parakeet.swift`, the only file that imports FluidAudio, is `#if !WIDGET_EXTENSION` |
| Packages for the summary model (D18). Building MLX needs Xcode's **Metal Toolchain** component (`xcodebuild -downloadComponent MetalToolchain`), not installed on the build Mac on 11 October 2026; `LocalSummaryEngine.swift` compiles its MLX part only with the packages (`canImport(MLXLLM)`), so unlinking them gives a build without the On-device Model. swift-huggingface is a direct dependency at 0.11.0, exact, which keeps swift-transformers' range from resolving the 2-day-old 1.0.0 | [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) 3.32.3, exact (MIT; it brings [mlx-swift](https://github.com/ml-explore/mlx-swift) 0.32.3, MIT, with MLX's C++ and Metal kernels): products `MLXLLM` and `MLXLMCommon` only, not `MLXHuggingFace` (its macros pull in the FoundationModels bridge and the vendored xgrammar); [swift-transformers](https://github.com/huggingface/swift-transformers) 1.3.4, exact (Apache 2.0): product `Tokenizers`, which brings [swift-huggingface](https://github.com/huggingface/swift-huggingface) (Apache 2.0; its `HubClient` is the download, its `Xet` trait stays off), swift-jinja (Apache 2.0), swift-collections and swift-crypto (Apache 2.0) and yyjson (MIT). App target only, like FluidAudio: `Shared/Summary/LocalSummaryEngine.swift`, the only file importing them, is `#if !WIDGET_EXTENSION`, and the archive check fails if the widget binary contains MLX. Exact pins: 0.x and 3.x minors rename API, as FluidAudio's did. The archive check prints the app's size before and after (S-9) |
| App Group | none, and no entitlements: Open in HoldFn hands a file to the app itself (§6.5); the widget extension's intents run in the app's process (§6.2). Neither Increased Memory Limit nor Background GPU Access for the summary model (§8.2), unless S-9 calls for the first |
| Signing | team 5SB3S8ESR3, automatic; TestFlight through `scripts/ios-release.sh` (Chronato's, with `--dry-run` and `--lab`; `--lab` uploads go to the internal testers group only), the App Store Connect API key from the environment, UTC-timestamp build numbers |
| Minimum | iOS 26.0, iPhone only. iOS 27 features behind `if #available` |
| Info.plist | `NSMicrophoneUsageDescription` "HoldFn records your voice and turns it into text on this iPhone."; `UIBackgroundModes` `audio` ([DTS, thread 826462](https://developer.apple.com/forums/thread/826462)); `NSSupportsLiveActivities`; `BGTaskSchedulerPermittedIdentifiers` for the finishing task; `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`; `CFBundleDocumentTypes` for audio, Alternate (§6.5); `ITSAppUsesNonExemptEncryption` NO; `NSSpeechRecognitionUsageDescription` only if S-1 needs it |
| Icon | `../Branding/HoldFn.icon`, referenced (lands with `design/holdfn-mark`, D2); the 88 pt `Brandmark` image from a full-bleed iOS PNG that `make icon` writes, as Chronato's |
| Verification | `-HoldFnFixture <state>`: one argument per row of §5.3's and §5.7's state tables, named after the row (`starting`, `cantStart`, `recording`, `noLivePreview`, `stoppedByCall`, `stoppedByOtherApp`, `noInput`, `lowSpace`, `spaceStop`, `limit`, `micDenied`, `saving`, `waitingForModel` (with `-HoldFnScreen settings`: Downloading the speech model), `waitingForWiFi` (with `-HoldFnScreen settings`: Parakeet's row waiting), `waitingToTranscribe`, `transcribing`, `separatingSpeakers`, `summarising`, `ready`, `noSpeech`, `transcribeFailed`, `noAI` (No summary engine, Automatic), `noKey` (No summary engine, Claude), `summaryModelDownloading` (with `-HoldFnScreen settings`: the Summary Model row downloading), `waitingToSummarise` (Claude, offline), `summaryFailed`, `keyRejected`, `cloudRateLimited`, `cloudDeclined` (Couldn't summarise, with those reasons), `recovered`, `recentlyDeleted`), plus `empty`, `library`, `onboarding`, `cloudConfirm` (with `-HoldFnScreen settings`: the one-time alert for Claude); `ready` gains a second recording summarised by Claude Opus 5.5, for the footer; `ready` is a conversation with Speaker 1 and Speaker 2; `-HoldFnScreen recording|consent|settings`; `-appearance light|dark`; Debug: `-HoldFnRenderWidgets YES` writes every control and Live Activity state to `Documents/WidgetGallery/*.png`, light and dark. Screenshots to look, never scripted taps |

### 8.2 Engine

- **Recorder** (`Shared/Recorder.swift`, app only): `AVAudioSession` `.record` while recording, `.playback` for the player; activated in the foreground (DTS, [thread 826462](https://developer.apple.com/forums/thread/826462)); from outside the app through `AudioRecordingIntent`: unverified (S-3). `setPrefersNoInterruptionsFromSystemAlerts(true)`. `AVAudioEngine` input tap → `AVAudioConverter` to 16 kHz mono → `AVAudioFile` CAF. Interruptions: the legacy notification on 26, the resumption notifications on 27 ([Apple](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)); at `began`, read `CXCallObserver` for a call that hasn't ended (reason `call`, else `other`), stop, close the file, write `meta.json`, end the Live Activity with the stopped state; never record again by itself. A free-space check before and during recording. Logs session activation, interruptions, route changes and `CXCallObserver` events with `os_log` (subsystem `com.holdfn.HoldFn`, category `recorder`), readable in Console on the Mac.
- **Transcriber** (`Shared/Transcriber.swift`, `Shared/Parakeet.swift`): two engines. **Parakeet is the default** (D13), Apple's transcriber the live preview and the fallback. File transcriptions run one at a time, in a queue, inside a `BGContinuedProcessingTask` started by the Stop tap ([Apple](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask)) with real progress.
  - **Parakeet TDT 0.6B v3** through FluidAudio (`FluidInference/parakeet-tdt-0.6b-v3-coreml`; 25 European languages, German 5.9 % WER on FLEURS, [Benchmarks](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md)). An actor holding `AsrManager` and `AsrModels`, HoldFn Mac's `ParakeetTranscriber` pattern: `AsrModels.downloadAndLoad(version: .v3)`, `loadModels`, a fresh `TdtDecoderState` per file, then `transcribe(url, decoderState:)` on the whole file: batch, not streaming; files over 30 s are read from disk in chunks at constant memory (`transcribeDiskBacked`). One difference from the Mac's `.default`: `ASRConfig(melChunkContext: false)`, FluidAudio's setting for v3 multilingual long-form audio, because the default context makes v3 drift into English at chunk seams (issue #594, [LongTranscription](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/ASR/LongTranscription.md)); S-8 checks it. Segments from the token timings (`buildWordTimings`), grouped as Meetfacts' `ParakeetEngine` does: at a sentence end, a gap over 1 s, or 60 words. Progress from `transcriptionProgressStream` (files over 15 s). The encoder on the Neural Engine, the preprocessor on the CPU (FluidAudio's defaults): the GPU is not allowed in the background, where the finishing task runs ([Apple](https://developer.apple.com/documentation/metal/preparing-your-metal-app-to-run-in-the-background)). Under 0.3 s of audio (`ASRConstants.minimumAudioDurationSeconds`) is No speech, not a failure.
  - **Language:** Parakeet returns none: `ASRResult` holds text, confidence and timings, and FluidAudio's `language:` parameter is an input hint that filters scripts. HoldFn runs [`NLLanguageRecognizer`](https://developer.apple.com/documentation/naturallanguage/nllanguagerecognizer) with `languageConstraints` German and English on the transcript's text and writes the result to `meta.json`'s `locale`: the transcript's language in the Library and the summary's output language, pinned as before. *ponytail:* two languages; a French recording is summarised in the nearer of the two; add `Language` cases when a third is wanted.
  - **Speakers** (D15; conversations, after Parakeet): FluidAudio's `OfflineDiarizerManager` (pyannote community-1 segmentation, WeSpeaker embeddings, VBx clustering; Meetfacts' `SpeakerDiarizer`), its models loaded with `OfflineDiarizerModels.load(configuration:)` and `.cpuAndNeuralEngine` (its default `.all` may choose the GPU) and handed over with `initialize(models:)`, then `process(url)` → turns. Not `prepareModels`: after any one failed load it deletes the whole speaker model, even in offline mode, and reports only "required models missing" (11 October 2026, reproduced in the Simulator). A conversation whose speaker step is skipped or fails keeps the reason in `meta.json` (§5.4, §7); when the speaker model arrives or comes again (a download after a Stop that found it missing, which may finish after that recording was transcribed; a Separate Speakers that downloaded it again), and after any download ends, the conversations whose reason is "missing" or "didn't load" are separated in the queue by themselves; queued like this, a separation never downloads, so a model that keeps failing to load can't loop through downloads. While FluidAudio is online (a download running, which writes the files into their final folder), the speaker step doesn't load the model: the reason is "missing", healed when the download ends. A Settings download of the speaker model is the download a Separate Speakers waits for, never a second one beside it. Each segment takes the speaker overlapping it most, else the nearest turn within 2 s (Meetfacts' `SpeakerLabeler.label`, copied without the voice registry and the `speakers.json` sidecar), named "Speaker N" by first appearance; one speaker found: no labels. FluidAudio's default clustering threshold (0.6, for clean audio; Meetfacts uses 0.5 for call audio: S-8 decides). If it fails, the transcript is kept without speakers (Meetfacts' rule). The transcript is written once, after both.
  - **The download** (D14): one step, through FluidAudio's own downloader: `isExcludedFromBackup` on `Application Support/FluidAudio` first (§7), then `ModelHub.download` of what is missing, Parakeet's files, then the speaker model's (best effort: if it fails, Parakeet is still Downloaded and conversations have no speakers until a later download fetches it), then Parakeet's first load, which compiles it. `ModelHub.download` rather than `AsrModels.downloadAndLoad`: when a file fails after its retries, `loadModels` deletes the whole repo, partial files too, while `download` keeps them to resume. Started by onboarding's or Settings' **Download** (or **Download Now**) on any network, else after the first Stop that finds Parakeet or the speaker model missing, or for a recording waiting for it (once per foreground), and then only on Wi-Fi (D17): Network's [`NWPathMonitor`](https://developer.apple.com/documentation/network/nwpathmonitor), iterated as an async sequence, no polling; a path that is satisfied, not expensive (cellular, a personal hotspot, [`isExpensive`](https://developer.apple.com/documentation/network/nwpath/isexpensive)) and not constrained (Low Data Mode, [`isConstrained`](https://developer.apple.com/documentation/network/nwpath/isconstrained)). Otherwise it waits and says so (§5.5, §5.7: "Waiting for Wi-Fi", **Download Now**), Apple's transcriber writes recordings meanwhile (rule 3 below), and it starts by itself when such a network comes while HoldFn is open, or at the next foreground. An automatic download that loses Wi-Fi is cancelled (FluidAudio's downloader stops on task cancellation and doesn't retry it) and waits again, then continues from its partial files; a tapped one carries on, and if it fails off Wi-Fi (offline, or cut off on cellular) it waits for Wi-Fi the same way. The speaker model alone (21 MB) follows the same rule. FluidAudio's `ProgressHandler` phases: `.listing` and `.downloading` → "Downloading… 40 %", then "Preparing…"; the speaker model's 21 MB reports no progress and comes under "Preparing…" (in the Simulator, 10 October 2026, on a fast line: Parakeet downloaded and loaded in 19 s, the speaker model's 24 files in 11 s). It runs while HoldFn is open; left halfway, it continues from its partial files (FluidAudio's `.partial` and `.etag`: resuming unverified on iOS). "Downloaded" means `AsrModels.modelsExist`, checked without a request; the speaker model's files are checked apart.
  - **Memory:** Parakeet loads when a take starts in the foreground, so Stop finds it warm (acceptance 5); it stays loaded while HoldFn is open and is released when HoldFn goes to the background with nothing left to transcribe, and on a memory warning. Its footprint on the iPhone: S-8.
  - **Apple's transcriber:** `SpeechAnalyzer` + `SpeechTranscriber` for the language in Settings, assets through `AssetInventory` ([WWDC25-277](https://developer.apple.com/videos/play/wwdc2025/277/)); its model downloads with onboarding's **Download**, and when a take starts without it. `DictationTranscriber`, Apple's path for older hardware ([forum, Apple](https://developer.apple.com/forums/thread/801197)), only if S-1 shows `SpeechTranscriber.isAvailable == false` on the owner's iPhone. Live: buffers in, volatile results as the preview; if the analyzer can't start (`insufficientResources`, the system limits simultaneous analyzers, [Apple](https://developer.apple.com/documentation/speech/speechanalyzer)), the Capture sheet says so (§5.3) and the recording carries on.
  - **Which engine** writes the transcript:
    1. Transcribe Again… in a language: Apple's, in that language (remembered in memory, as Summarise is; a kill before it runs means rule 2).
    2. Parakeet downloaded: Parakeet. If it fails (not cancelled, not cut short by the background), Apple's in the recording's `locale`, in the same job, logged.
    3. Otherwise Apple's: the live analyzer's finalised results when they cover the whole file without a gap (a foreground take, no interruption, a live preview throughout), at once, which keeps a quick note fast; else the file again (`analyzeSequence(from:)`) once its model is installed; with neither model, the recording waits for whichever arrives first (§5.7).
  - Logs (`transcriber`): the engine chosen, a fallback and its reason, Parakeet's load time and real-time factor, the download's start and end.
- **Summaries** (`Shared/Summary/`): Meetfacts' `MeetingSummary`, `SummaryPrompt` and `Summarizer`, copied; four engines behind the existing `SummaryEngine` protocol (`name`, `budget`, `tokens`, `respond`), so the Summarizer's split–condense–summarise recipe and `SummaryPrompt.parse` serve all of them unchanged (D18, D19). `SummaryError`'s sentences take the engine's name ("Claude declined…") instead of saying Apple Intelligence.
  - **Which engine** (`summaryEngine`, §5.5), decided when a job starts: **Automatic**: Apple Intelligence when it can summarise the transcript's language; else the on-device model when it is downloaded; else none (No summary engine, §5.7). Never a cloud engine. **On-device Model**, **Claude**, **ChatGPT**: that engine, else none with its reason; no fallback to another engine, so a transcript reaches a company only when the owner chose it, and an on-device choice never waits for Apple Intelligence. `nextJob` asks `summaryUnavailable` per engine as it now asks Apple's reasons; pure and in the self-test (acceptance 3).
  - **Apple Intelligence** (`AppleSummaryEngine`, Meetfacts'), copied with one change: it chunks by `tokenCount(for:)` against `contextSize` and condenses, Apple's recipe ([TN3193](https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)), instead of truncating. `String` output with [`permissiveContentTransformations`](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/guardrails/permissivecontenttransformations), parsed by `SummaryPrompt.parse`; `@Generable` only if S-5 shows parsing failing. The output language is pinned to the transcript's (recognised, above; [Apple](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models)). Availability is read at every refresh and logged raw (`os_log`, category `summary`); `appleIntelligenceNotEnabled` reads as §5.7 says (D16). Apple Intelligence works in the EU and in German since iOS 18.4 ([Apple](https://www.apple.com/newsroom/2025/03/apple-intelligence-features-expand-to-new-languages-and-regions-today/)). Summaries run in the foreground or in the finishing task. `rateLimited` applies only in the background ([Apple](https://developer.apple.com/documentation/foundationmodels/languagemodelsession/generationerror/ratelimited(_:))); whether the finishing task counts as background is unverified (S-3b). `OMLXEngine` (as `ServerEngine`) comes only with D10.
  - **The on-device model** (D18; `Shared/Summary/LocalSummaryEngine.swift`, an actor, app target only): **Qwen3 4B Instruct 2507, 4-bit MLX** ([`mlx-community/Qwen3-4B-Instruct-2507-4bit`](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit), pinned to revision `50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b`; Apache 2.0 from [Qwen](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507); non-thinking only, so no `<think>` to strip), run by mlx-swift-lm: `loadModelContainer(from: snapshotFolder, using: tokenizerLoader)`, local files only, no network at load; the tokenizer through swift-transformers' `AutoTokenizer.from(modelFolder:)` behind mlx-swift-lm's `TokenizerLoader` and `Tokenizer` protocols (the adapter mlx-swift-lm's [`using.md`](https://github.com/ml-explore/mlx-swift-lm/blob/main/Libraries/MLXLMCommon/Documentation.docc/using.md) describes, about 30 lines, as its macros would generate). One fresh generation per request, the instructions as the system message (`SummaryPrompt.instructions`, which pins the language as for Apple's model), Qwen's recommended sampling (temperature 0.7, top-p 0.8, top-k 20, its model card), at most 1,000 tokens out (`replyTokens`). `tokens` is the model's own tokenizer count. `name` "Qwen3 4B on this iPhone".
    - **Context: 4,096 tokens per request**, the size of Apple's model, so the same recipe applies: a 20-minute German recording (about 4,500 tokens) is condensed in 2 parts, then summarised. *ponytail:* one fixed context, for memory; raise it if S-9 shows headroom on the owner's iPhone.
    - **Memory:** the weights 2.26 GB (MLX Swift peaked at 2.3–2.5 GB with Qwen3 4B 4-bit on an iPhone 17 Pro on short prompts, [apple-silicon-llm-bench](https://github.com/john-rocky/apple-silicon-llm-bench), *secondary*) plus the KV cache, 144 KB a token (36 layers × 8 KV heads × 128 × keys and values × 2 bytes, from its `config.json`), 0.6 GB at 4,096: about 3.1 GB at the peak, with MLX's buffer cache capped at 20 MB (`MLX.Memory.cacheLimit`, ml-explore's advice for iOS, [Running on iOS](https://github.com/ml-explore/mlx-swift/blob/main/Source/MLX/Documentation.docc/Articles/running-on-ios.md)). Parakeet is released before it loads; it is released when its job ends (it loads again in about 2 s, *secondary*), and on a memory warning. Before loading, [`os_proc_available_memory()`](https://developer.apple.com/documentation/os/os_proc_available_memory) must report at least 3.5 GB, else "not enough free memory" (§5.7) instead of a jetsam kill. Apple publishes no per-app limit; reports put a 12 GB iPhone near 6 GB (Developer Forums, *secondary*); an 8 GB iPhone 17 is unmeasured: S-9.
    - **Increased Memory Limit: not needed by this design, not requested.** Apple: the entitlement tells the system core features "may perform better by exceeding the default app memory limit", and "an increased memory limit is only available on some device models" ([Apple](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit)). If S-9 shows a kill: lower the context to 2,048, or add `com.apple.developer.kernel.increased-memory-limit`. It can't be enabled for `com.holdfn.HoldFn` through the App Store Connect API: `bundleIdCapabilities`' `CapabilityType` (OpenAPI spec 4.5.1, 6 October 2026) has 28 values and none for memory. The owner enables **Increased Memory Limit** on the App ID in Certificates, Identifiers & Profiles (or Xcode's automatic signing does when the capability is added to the target), then the entitlements file carries it. (ml-explore's own iOS example, LLMEval, ships with it.)
    - **Foreground only.** MLX runs on the GPU; in the background a `BGContinuedProcessingTask` may use it only with the Background GPU Access capability (`com.apple.developer.background-tasks.continued-processing.gpu`) on a device whose `BGTaskScheduler.supportedResources` contains `.gpu` ([Apple](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)). Not in v1: the queue skips on-device summaries while HoldFn is in the background (the finishing task still transcribes, and cloud summaries run there); a running one is cancelled at `willResignActive`, before the app reaches the background with GPU work queued, and runs again at the next foreground (Waiting to summarise, §5.7). *ponytail:* add Background GPU Access when a summary after a locked Stop matters.
    - **Crash safety:** before an on-device run `meta.json` gets `summary_running` (the engine and the start); it is removed when the run ends either way. A launch that finds it without a summary writes Couldn't summarise ("HoldFn stopped while the summary model was running.") and doesn't start it again, so a kill can't repeat at every launch; **Try Again** does.
    - **Speed:** unmeasured on the owner's iPhone. MLX Swift on an iPhone 17 Pro: about 28 tokens/s out and 120–350 tokens/s in, on short prompts (*secondary*, same bench). A 20-minute German recording: two parts of about 2,600 tokens and the final request, about 1–2 minutes. S-9.
    - **Not in the Simulator:** MLX needs a Metal GPU family the Simulator doesn't have ([Running on iOS](https://github.com/ml-explore/mlx-swift/blob/main/Source/MLX/Documentation.docc/Articles/running-on-ios.md)); the Simulator checks its states through fixtures; it runs on the owner's iPhone (S-9).
    - **Why this model** (D18): permissive licence, German and English, a 4-bit MLX conversion that mlx-swift-lm's `qwen3` code runs, and under 2.5 GB. EuroEval's German leaderboard ([data, April 2026](https://github.com/EuroEval/leaderboards), summarisation on MLSum-de): Qwen3-4B without thinking ranks 2.22 (MLSum 34.9), the best of the permissive instruct models of this size that fit; its 2507 update scores higher on German MMLU (51.3 against 48.0) and GermanQuAD (55.4 against 53.4) but has no complete German row yet; Qwen's card reports MultiIF 61.3 → 69.0, MMLU-ProX 49.6 → 61.6 and WritingBench 68.5 → 83.4 over Qwen3-4B. The rest are in D18.
  - **The summary model's download** (D18): only from **Download** in Settings › Summaries, on any network; never by itself. swift-huggingface's [`HubClient`](https://github.com/huggingface/swift-huggingface) (already resolved through `Tokenizers`), created with no token and `HubCache(cacheDirectory: Application Support/SummaryModel)`, `downloadSnapshot(of: "mlx-community/Qwen3-4B-Instruct-2507-4bit", revision: <pinned>)`, which returns the snapshot folder in the cache: one copy. `isExcludedFromBackup` first (§7). Its `Progress` → "Downloading… 40 %". A failure, a cancellation or HoldFn's suspension stops it and the row reads "Download stopped" with **Download**; the files already finished stay, the interrupted one starts again (swift-huggingface 0.11.0 resumes an `.incomplete` blob only after a successful ranged download, and an interrupted task leaves none: `HubClient+Files.swift`). While HoldFn is open; no continued-processing task. "Downloaded" means the snapshot holds `config.json`, `tokenizer.json` and a `model.safetensors` of 2,263,022,417 bytes, checked without a request. A model that fails to load is kept, unlike Parakeet: the weights' exact size already proves the download complete, a load can fail for memory or Metal, and deleting costs another 2.3 GB; the summary says why, with Try Again. Logs (`summary`): start, end, bytes, failures.
  - **Claude and ChatGPT** (D19; `Shared/Summary/CloudSummaryEngine.swift`, one struct with a provider, HoldFn's only `URLSession` code; raw HTTP: Swift has no official Anthropic SDK, and no OpenAI-compatible shim for Claude). An ephemeral `URLSession` (no cookies, no URL cache), request timeout 600 s. **No chunking:** `budget` 400,000 tokens, `tokens` = characters ÷ 2 (the Apple engine's safe count), so even an 8-hour recording (about 100,000 tokens) goes whole in one request. The key from the Keychain (§7) per request; a missing key is No summary engine, not a request. `name` "Claude Opus 5.5 at Anthropic" / "GPT-6 Astra at OpenAI", from the `model` the reply names (display names for the six models of §5.5, else the id).
    - **Schema** (both): `{"type":"object","additionalProperties":false,"required":["title","overview","keyPoints","decisions","actionItems"],"properties":{"title":{"type":"string"},"overview":{"type":"string"},"keyPoints":{"type":"array","items":{"type":"string"}},"decisions":{"type":"array","items":{"type":"string"}},"actionItems":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["task","owner"],"properties":{"task":{"type":"string"},"owner":{"type":"string"}}}}}}`. `owner` is `""` when the transcript doesn't say (no `null`, so one schema meets both APIs' strict rules); `SummaryPrompt.parse` already reads `""` as no owner. The reply's text goes through `SummaryPrompt.parse` as every engine's does.
    - **Claude** ([Messages API](https://platform.claude.com/docs/en/api/messages), [structured outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs), [errors](https://platform.claude.com/docs/en/api/errors)):
      ```
      POST https://api.anthropic.com/v1/messages
      content-type: application/json
      x-api-key: <key>
      anthropic-version: 2023-06-01
      anthropic-beta: server-side-fallback-2026-07-01        (Opus 5.5 and Sonnet 5.5 only)

      {"model": "claude-opus-5-5", "max_tokens": 16000,
       "fallbacks": "default",                                  (Opus 5.5 and Sonnet 5.5 only)
       "system": "<SummaryPrompt.instructions(language)>",
       "messages": [{"role": "user", "content": "<SummaryPrompt.build(transcript:)>"}],
       "output_config": {"effort": "low", "format": {"type": "json_schema", "schema": {…}}}}
      ```
      No `thinking` field (Opus 5.5 always thinks adaptively; `disabled` or `budget_tokens` is a 400), no sampling parameters, no assistant prefill (a 400). Haiku 5.5 has no server-side fallback: neither the header nor `fallbacks`. The reply: `stop_reason` first: `refusal` → declined; `max_tokens` → cut off; otherwise the text of the `content` blocks whose `type` is `text`, joined (`thinking` blocks, present and empty, and a `fallback` block are skipped); the top-level `model` is the model that wrote it.
    - **ChatGPT** ([Responses API](https://developers.openai.com/api/reference/resources/responses/methods/create), [Structured Outputs](https://developers.openai.com/api/docs/guides/structured-outputs)):
      ```
      POST https://api.openai.com/v1/responses
      Content-Type: application/json
      Authorization: Bearer <key>

      {"model": "gpt-6-astra", "store": false,
       "instructions": "<SummaryPrompt.instructions(language)>",
       "input": "<SummaryPrompt.build(transcript:)>",
       "reasoning": {"effort": "low"},
       "max_output_tokens": 16000,
       "text": {"format": {"type": "json_schema", "name": "summary", "strict": true, "schema": {…}}}}
      ```
      `store: false` because the API keeps responses for retrieval unless told not to ("Defaults to true when omitted"). `low` is an effort all three models accept (Luna also `none`, Astra and Sol not). `max_output_tokens` counts reasoning too. The reply: `status` `incomplete` with `incomplete_details.reason` `max_output_tokens` → cut off, `content_filter` → declined; otherwise the `message` item's `content`: `refusal` → declined, `output_text` → the text; `model` names the model.
    - **Errors and retries** (§5.7's words; [OpenAI's codes](https://developers.openai.com/api/docs/guides/error-codes)): Anthropic 400 `invalid_request_error`, 401 `authentication_error`, 403 `permission_error`, 404 `not_found_error`, 413 `request_too_large`; OpenAI 400, 401, 403 (region), 404, and 429 whose `code` is `insufficient_quota`, `credit_balance_exhausted` or a spend limit: not retried; shown with the provider's message where §5.7 has no sentence. Anthropic 429 `rate_limit_error`, 500 `api_error`, 529 `overloaded_error`; OpenAI 429 rate limits, 500, 503: retried at most twice, after `retry-after` (seconds, at most 60 s), else 2 s and then 8 s; then "busy". `URLError`s of the network (offline, connection lost) are not failures; a timeout is (after 600 s the provider may have answered and billed it, so Try Again is the owner's choice): the job waits (Waiting to summarise) and the queue runs again when `NWPathMonitor` reports a satisfied path. Cloud jobs run in the foreground and in the finishing task: continued-processing tasks may use the network ([Apple](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)). Logs (`summary`): provider, model, status code, retries, duration; never the key or the text.
- **Not in v1:** the owner's own server (D10); Apple's Private Cloud Compute model (iOS 27, entitlement, text leaves the phone, [Apple](https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel)); WhisperKit; a live preview by Parakeet (v3 is batch; FluidAudio's streaming models are English-only or a different model, [Models](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Models.md)); naming speakers; vocabulary; deleting the speech model or the summary model; the on-device model in the background (Background GPU Access); a second on-device model for smaller iPhones; streaming a cloud summary as it is written; any cloud engine besides the two the owner chose.

### 8.3 Shared with the Mac app

Little, by copy rather than a package (the art direction's rule for two small apps):

| Shared | How |
|---|---|
| Studio tokens | `iOS/Shared/Studio.swift`, same names and values as `Sources/holdfn/UI/Studio.swift` |
| The mark and the glyph states | numbers from `BrandMark.swift`, drawn in SwiftUI |
| The icon | `Branding/HoldFn.icon`, referenced |
| Summary code, session layout | from the Meetfacts repository (`Summary/`, `SessionStore`, `Transcode`); the chunking fix goes back to Meetfacts |
| Parakeet and speakers | FluidAudio 0.15.5, the package the Mac apps use; the calls as HoldFn Mac's `ParakeetTranscriber`; segment grouping and speaker labelling copied from Meetfacts (`ParakeetEngine`, `SpeakerLabeler`) |
| API keys in the Keychain (D19) | HoldFn Mac's oMLX key helpers (`Sources/holdfn/Transcription/OMLX.swift`, `SecItemCopyMatching`/`SecItemDelete`/`SecItemAdd`), copied, with the iPhone's service and accounts and `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` instead of the Mac's `AfterFirstUnlock` (§7) |

Not shared: WhisperKit and oMLX (Mac only), Apple's transcriber (iPhone only), voice profiles (Meetfacts only), hotkey, text injection, licence, trial, Pro, Sparkle. With D10: `OMLX.address` (with the `https` default) and the Keychain service name.

### 8.4 Milestones

| Milestone | Contents | Done when |
|---|---|---|
| **M0 · Mac test** | the Mac test M-1 to M-5 (§3.4) and the Meetfacts follow-ups it calls for; Meetfacts' consent step (D12; switched off for now). No iPhone code | C8 and C9 have results in §3.1, and the owner records a call on the Mac the way the result allows |
| **M1 · v1 TestFlight** | §5–§7: Library, Capture, Conversation with consent (switched off, §4), Recording, Settings, onboarding, Live Activity, control, intents, Open in HoldFn; Parakeet with speakers and Apple's fallback (D13–D15); the summary engines (D18, D19); the Call Lab (C-4, C-6) in `--lab` builds | §8.5 passes; the owner has the build |
| **M2 · Tests** | S-1 to S-10, Call Lab C-4 (C-6 if D4 is weighed); §3.1 updated with results. If S-5 shows Apple's summaries unavailable or poor in German: your server (D10). If S-8 shows Parakeet too slow for acceptance 5: the live text becomes the transcript at once and Parakeet's replaces it | every unverified point in this spec has a result |
| **M3 · Mac hand-off** (D6) | iCloud Drive folder, Meetfacts watches it; Meetfacts recordings readable on the iPhone | a recording made on the iPhone appears in Meetfacts, and the reverse |
| **M4 · Call routes** (D4, D5) | the chosen recording line with §4's announcement; the chosen transcript importers | its service tests (§3.4) pass |
| Later | Pause and Continue in one file (D9); a Home Screen widget with the last recording; the mark as a custom control symbol | — |

### 8.5 Acceptance (M1)

Simulator, with fixtures, light and dark (the transcriber isn't available in the Simulator, [forum](https://developer.apple.com/forums/thread/802969)):

1. Bars, sheets, buttons and the search are the system's; no cards, tinted rows, fills, shadows or gradients; the accent only as §2 allows; white never on Ocean.
2. Every state of §5.3 and §5.7 reads as specified, with its words, through its `-HoldFnFixture` argument (§8.1); the gallery shows every control and Live Activity state.
3. The HoldFn scheme builds without warnings; `scripts/ios-release.sh --dry-run` passes, and it fails if `URLSession` appears in any Swift file of `iOS/` but `Shared/Summary/CloudSummaryEngine.swift` (the cloud summaries are HoldFn's only network code; FluidAudio's and swift-huggingface's downloaders are the packages', acceptance 13). The widget extension links neither FluidAudio nor MLX (the script checks its binary too). The self-test also checks which summary engine a job gets (Automatic never a cloud engine; no fallback from a chosen engine), the cloud request bodies (the fallback header and field only for Opus 5.5 and Sonnet 5.5, `store: false`, the schema), the reply parsing (refusal, cut off, text blocks only, the model named) and the retry rule (which codes, `retry-after`, at most two). `-HoldFnSelfTest YES` passes, with checks for the speaker labels (most overlap, the nearest turn within 2 s, one speaker no labels), the language recognised in a German and an English transcript, the engine rules of §8.2 (which engine, when the live text is the transcript), and the download's network rule (D17: by itself only when satisfied, not expensive and not constrained; tapped, on any network). Speakers are not checked in the Simulator: FluidAudio found its diarizer's results random there ([report](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Diarization/InvestigationReport.md)). (Parakeet and the diarizer do run there, on the CPU: on 10 October 2026 a German and an English `say` note opened in HoldFn came out in their languages, and two `say` voices as Speaker 1 and Speaker 2; the iPhone is what counts, S-8.)

On the owner's iPhone (iOS 26 or later):

4. Tap: *Recording* appears only with the first buffer. Say "eins" the moment the finger lands: "eins" is the first transcript word in 9 of 10 takes. Touch and hold, release: the recording opens with its transcript.
5. A 30-second note recorded in the foreground shows its transcript within 2 s of Stop: Parakeet's, with the speech model downloaded (loaded when the take started; S-8); before the download, the live text (Apple's).
6. 30 minutes locked (S-2): one complete file, no kill.
7. A call during a recording: "Stopped by a call at …"; the audio before is kept; nothing during or after the call is recorded; **Record Again** starts a new recording; HoldFn never records by itself; the `recorder` log shows the interruption and the call. If a Clock alarm interrupts a recording, it reads "Stopped: another app took the microphone."
8. Killed during a recording: the next launch shows it Recovered, with the audio up to the kill. Killed during a call that stopped a recording (7): the call finished the take, so the next launch shows it "Stopped by a call", not Recovered, with the audio up to the call (§7).
9. A 20-minute German recording: a fact said only in the last 2 minutes appears in the summary, and the footer names the engine and the parts; with each engine the owner can use (Apple Intelligence if it works, the on-device model, Claude, ChatGPT). Summarise Automatically off: nothing is summarised until Summarise is tapped. Airplane mode with the speech model and the summary model downloaded, engine Automatic or On-device Model: recording, transcript, speakers and summary all work.
10. Lock Screen control and Action button with HoldFn force-quit start a recording with the indicator and Live Activity; or, if S-3 fails, open HoldFn and record with no further tap; Stop keeps the file.
11. A Voice Memos `.m4a` sent to HoldFn from the share sheet opens HoldFn and is transcribed at once; killed before it is imported, at the next open (S-6).
12. While §4's switch is on: Record a Conversation never records before **Everyone Agreed**; `meta.json` holds the consent, and the file's first seconds hold the question and the answers.
13. The only requests are the model downloads and the chosen cloud summaries (D14, D18, D19, §7): the App Privacy Report (Settings › Privacy & Security) and Instruments' Network template show HoldFn reaching `huggingface.co` and Hugging Face's download hosts only while the speech model downloads, and while the summary model downloads after **Download** was tapped (never otherwise, also on Wi-Fi); `api.anthropic.com` or `api.openai.com` only with Claude or ChatGPT chosen and confirmed, one request per summary plus at most two retries, to that provider only; and nothing during record, transcribe, separate speakers (except a **Separate Speakers** tap with the speaker model missing or not loading, which downloads it, D17), summarise (Automatic or On-device Model) and import. HoldFn's own `URLSession` is in one file (acceptance 3).
14. A German note, then an English note, no setting changed: each transcript in its language, each summary in its language, the Library showing Deutsch and English.
15. A 10-minute conversation of two people in the room: the transcript shows Speaker 1 and Speaker 2 at their turns, and Copy carries them; a note shows no speakers. If speaker separation fails, the transcript is kept without them, says why, and **Separate Speakers** labels it once the speaker model works.
16. Before the download, offline: a note is transcribed by Apple's transcriber, and its footer says so; Settings shows Parakeet "Waiting for Wi-Fi" with **Download Now** (tapped offline, it fails and waits again). On cellular or in Low Data Mode, after a Stop: Settings shows "Waiting for Wi-Fi" with **Download Now**, and nothing is downloaded until it is tapped. On Wi-Fi, with HoldFn open, the download starts by itself; leaving Wi-Fi during it stops it, and back on Wi-Fi it continues from its partial files. It shows "Downloading… %" then "Preparing…", and the next note is transcribed by Parakeet. With Apple Intelligence on and Siri off, Settings › Summaries shows §5.7's sentence for `appleIntelligenceNotEnabled`, and Console shows the raw availability under the `summary` category.
17. The on-device model (S-9): Settings shows "Not downloaded · 2.3 GB"; nothing downloads until **Download** is tapped, also after Stops on Wi-Fi; leaving HoldFn mid-download stops it at "Download stopped", and **Download** starts the weights again. With Apple Intelligence unavailable and engine Automatic, a 3-minute note is summarised by "Qwen3 4B on this iPhone"; HoldFn left during a summary: no crash, and it runs again at the next foreground; a kill during one (Xcode's Stop) shows "HoldFn stopped while the summary model was running." at the next launch, not a second run; the widget binary carries no MLX; launch time as before.
18. Cloud summaries (S-10): choosing Claude shows the one-time alert, and Cancel keeps the engine; no key: No summary engine with "Add your Anthropic API key…"; a wrong key: "Anthropic didn't accept the API key…"; offline: Waiting to summarise, then summarised once online with no tap; the footer names the model that answered ("at Anthropic", "at OpenAI"); the key survives a relaunch, isn't in `UserDefaults` or any file, and is gone after **Remove Key**; recordings from before the confirmation aren't sent by themselves and keep **Summarise**; the same for ChatGPT.

## 9. Owner decisions

**Cost of v1:** no new cost: it uses the existing Developer Program membership; the own server (D10, if chosen) needs HTTPS set up by the owner. Claude or ChatGPT (D19), if chosen, is paid by the owner to Anthropic or OpenAI per summary: estimated from 5,000 tokens in and 1,500 out for a 20-minute recording, about $0.05 with Claude Opus 5.5, $0.13 with GPT-6 Astra, $0.03 with Claude Sonnet 5.5 or GPT-6.1 Sol, under $0.01 with Claude Haiku 5.5 or GPT-6 Luna.

**Owner input before S-1, S-5, S-8 and S-9:** the iPhone model (an iPhone 17 has 8 GB, an Air or 17 Pro 12 GB). Apple's speech model's hardware requirement, Apple Intelligence eligibility, Parakeet's and the summary model's speed and memory all depend on it (§3.4).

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
| D10 | Summaries by your server: only if S-5 shows Apple's summaries unavailable or poor in German (11 October 2026: the owner reports that Apple Intelligence summaries don't work for him, reason not yet logged; D18 and D19 answer that first, D10 stays open). Then: HTTPS only (tailnet certificate or reverse proxy), or also plain HTTP on the home network (Local Network permission, [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), and an ATS exception, [`NSAllowsLocalNetworking`](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking)) | not in v1; HTTPS only if chosen |
| D11 | Wording for work conversations (GDPR applies): say how long recordings are kept, and check your employer's policy before recording colleagues; drop "geht an niemanden weiter" if transcripts are shared | the wording in §4 |
| D12 | Meetfacts consent step: a sheet before every recording, or only when a call is detected | before every recording; the owner disabled it on 2026-10-10 (code kept, meetfacts#13), as HoldFn's (§4) |
| D13 | Transcriber | **decided by the owner, 2026-10-10:** FluidAudio's Parakeet v3 is the default, with automatic language detection (no per-recording German/English choice); Apple's `SpeechAnalyzer`/`SpeechTranscriber` stays as the fallback (before Parakeet's model is downloaded, if the download fails, if Parakeet fails on a file) and as the live preview (§8.2) |
| D14 | Network | **decided by the owner, 2026-10-10:** the Parakeet model is downloaded once from Hugging Face, through FluidAudio's own downloader, the first time it's needed, then HoldFn works offline. Audio and transcripts never leave the iPhone. The privacy wording says HoldFn downloads its speech model once, instead of "sends nothing anywhere"; acceptance 13: the only network request is that download (§7). Since then: the speaker model comes with it (D15); a model is downloaded again only when it is missing or doesn't load (Parakeet by itself under D17's rule, the speaker model on a Separate Speakers tap); D18 and D19 add the summary model and the cloud summaries |
| D15 | Speakers | **decided by the owner, 2026-10-10:** FluidAudio's diarizer, as Meetfacts uses it, for conversations: Speaker 1, Speaker 2 (§5.4, §8.2) |
| D16 | Apple Intelligence wording | **decided by the owner, 2026-10-10 (bug):** Settings said "Apple Intelligence is off" while it was on. `appleIntelligenceNotEnabled` also comes when Siri is off or Siri's language differs from the iPhone's; the message names those checks, and each refresh logs the raw availability (§5.7) |
| D17 | The speech model's download and the network | **decided by the owner, 2026-10-10:** Parakeet and the speaker model (about 500 MB) download by themselves only on Wi-Fi or another network that isn't expensive, and not in Low Data Mode; **Download** in Settings or onboarding (and **Download Now** where HoldFn waits) downloads on any network, as the owner's explicit choice. While it waits (offline too), HoldFn says so, Apple's transcriber keeps transcribing, and the download starts by itself when Wi-Fi comes while HoldFn is open (§5.5, §5.7, §8.2) |
| D18 | Summaries when Apple Intelligence can't | **decided by the owner, 2026-10-11:** a small on-device model, private and offline: **Qwen3 4B Instruct 2507** (Apache 2.0), 4-bit MLX through mlx-swift-lm, about 2.3 GB from Hugging Face, downloaded only when **Download** is tapped (big downloads are explicit), offline afterwards; Automatic uses it when Apple Intelligence can't; foreground only; no Increased Memory Limit unless S-9 needs it, and then the owner enables it on the App ID (the App Store Connect API can't) (§5.5, §7, §8.2). Not chosen: Qwen3 1.7B (Apache 2.0, 1.0 GB, EuroEval German rank 2.55 against Qwen3-4B's 2.22; the fallback if S-9 shows 4B too heavy), Qwen3.5 2B and 4B (Apache 2.0, ranks 2.51 and 2.55, larger downloads with vision weights), Phi-4-mini (MIT, 2.2 GB, no German EuroEval result; its reasoning sibling ranks low), SmolLM3 3B (Apache 2.0, rank 2.76), Granite 4.0 Micro (Apache 2.0, rank 2.24, but no 4-bit MLX conversion published; the hybrid H-Micro ranks 2.50), Ministral 3 3B (Apache 2.0, rank 2.55, 2.8 GB with vision), Gemma 4 E2B and E4B (Apache 2.0, ranks 2.51 and 2.14, but 3.6 and 5.2 GB as 4-bit MLX with their audio and vision towers) |
| D19 | Cloud summaries | **decided by the owner, 2026-10-11:** optional **Claude** (Anthropic) or **ChatGPT** (OpenAI) with the owner's own API key for better summaries: chosen in Settings › Summaries and confirmed once per provider; each summary sends the transcript (text, never audio) to that provider; nothing goes to a provider the owner didn't choose, and no engine falls back to a cloud one. Raw HTTP from one file; keys in the Keychain, this device only. Defaults Claude Opus 5.5 and GPT-6 Astra, cheaper models in the picker; the cost is the owner's (above). Privacy wording (§7), acceptance 13 and the archive check name these requests |
