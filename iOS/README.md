# HoldFn for iPhone

The iPhone app: speak, get a transcript, get a summary, all on the iPhone.
Design and plan: [`design/holdfn-ios-spec.md`](../design/holdfn-ios-spec.md);
§8 is the technical plan, §8.5 the acceptance. The project is Chronato's iPhone
project, copied and renamed. It does not reference the root Swift package (the
Mac app, AppKit); what the two share is copied (§8.3).

## Layout

| Folder | Target membership | What |
|---|---|---|
| `App/` | HoldFn | The SwiftUI app (§5): `HoldFnApp.swift` (the root, its sheets and haptics, the launch arguments `Launch` and `Fixture`), `LibraryView.swift` (the Library, search, the capture bar, the record button and its hold panel), `CaptureView.swift` (the Capture sheet and Record a Conversation), `RecordingView.swift` (a Recording and its player), `SettingsView.swift` (Settings, Recently Deleted, Acknowledgements), `OnboardingView.swift`, `Common.swift` (formats, the error and warning rows, the rename and microphone alerts); the fixtures (`Fixtures.swift`), the Debug self-test (`SelfTest.swift`), the `Brandmark` image; the Call Lab (`CallLab.swift`, lab builds only); the German Siri phrases (`AppShortcuts.xcstrings`). |
| `Shared/` | HoldFn + HoldFnWidgets | The engine (below); Studio tokens (`Studio.swift`, the Mac's names and values, Ocean only), the mark (`Brand.swift`), `Language`, the Live Activity's attributes, views and `LiveActivitySync`, App Intents, the widget gallery, `PrivacyInfo.xcprivacy`, AccentColor (`accentInk`). |
| `Widgets/` | HoldFnWidgets | The widget extension: the HoldFn Recording control and the Live Activity. |
| `Config/` | none (build settings point here) | Info.plist additions. |

The folders are Xcode 16 *synchronized folders*: a file added to one belongs
to its targets without editing `project.pbxproj`. The one file outside them is
the app icon, `../Branding/HoldFn.icon`, a plain file reference in the app
target's Resources. The widget target compiles `Shared/` with
`WIDGET_EXTENSION` set, for code that only the app may run.

The one package is [FluidAudio](https://github.com/FluidInference/FluidAudio)
0.15.5, exact (the Mac apps' version; Apache 2.0, with fastcluster, BSD
2-clause, and VBx, Apache 2.0, compiled in: Settings › About ›
Acknowledgements), linked into the app target only. `Shared/Parakeet.swift`
is the only file that imports it, behind `#if !WIDGET_EXTENSION`, with a stub
for the widget extension, which never runs the engine.

The summary model's packages (D18) are linked into the app target too, exact:
mlx-swift-lm 3.32.3 (`MLXLLM`, `MLXLMCommon`; MIT, with mlx-swift 0.32.3),
swift-transformers 1.3.4 (`Tokenizers`; Apache 2.0) and swift-huggingface
0.11.0 (`HuggingFace`, the download; a direct dependency so its version is
pinned below the 1.0.0 of 9 October 2026). MLX compiles Metal kernels, so a
build needs Xcode's **Metal Toolchain** component
(`xcodebuild -downloadComponent MetalToolchain`); without it the build fails at
`mlx-swift_Cmlx`'s Metal files. `Shared/Summary/LocalSummaryEngine.swift`
compiles its MLX part only with the packages (`#if !WIDGET_EXTENSION &&
canImport(MLXLLM)`): unlinking them gives a build with no On-device Model
(`SummaryModel.isSupported` false), Automatic then being Apple Intelligence
alone. MLX doesn't run in the Simulator (no Metal GPU family it needs); the app
still launches there.

The repository's root `.gitignore` drops `*.xcodeproj` (SwiftPM generates
them); `iOS/.gitignore` keeps this one.

## Identifiers

- App `com.holdfn.HoldFn` (the Mac app's id, D1), widget extension `com.holdfn.HoldFn.widgets`, both registered in the developer account; team `5SB3S8ESR3`, automatic signing; iOS 26.0, iPhone only. The App Store Connect app record for iOS doesn't exist yet: the owner creates it (D1).
- No App Group and no entitlements: Open in HoldFn hands a file to the app itself (§6.5), and the widget extension's buttons run intents in the app's process.
- Info.plist (`Config/HoldFn-Info.plist`): the keys of §8.1, with the audio document types (`public.audio` and its common kinds, `LSHandlerRank` Alternate) that put HoldFn in the share sheet's app row and in "Open in…". The continued-processing task is registered as `com.holdfn.HoldFn.finish.*`, the wildcard form `BGContinuedProcessingTaskRequest` asks for.

## Build and run in the simulator

From the repository root:

```sh
xcodebuild -project iOS/HoldFn.xcodeproj -scheme HoldFn \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Simulator builds sign to run locally and need no provisioning profile.
Apple's speech transcriber is not available in the simulator, so the app is
checked there with fixtures. Parakeet does run there, on the CPU: the app
downloads its models at the first refresh that finds a recording waiting (the
Mac's network isn't expensive, so it counts as Wi-Fi, D17), and
`xcrun simctl openurl "iPhone 17" "file:///path/to/Memo.m4a"` opens an audio
file in HoldFn, as "Open in…" does, which Parakeet transcribes (10 October
2026: a German and an English `say` note, each in its language; two `say`
voices as Speaker 1 and Speaker 2 once the folder's `kind` was set to
`conversation`). FluidAudio itself found its speaker separation unreliable in
the simulator, so speakers count only on the iPhone (S-8).

```sh
xcrun simctl boot "iPhone 17"
xcrun simctl install "iPhone 17" <DerivedData>/Build/Products/Debug-iphonesimulator/HoldFn.app
xcrun simctl launch "iPhone 17" com.holdfn.HoldFn -HoldFnFixture empty -appearance dark
xcrun simctl io "iPhone 17" screenshot holdfn.png
```

Screenshots to look at, never scripted taps. The launch arguments (§8.1):

| Argument | Shows |
|---|---|
| `-HoldFnFixture <state>` | one row of §5.3's or §5.7's state tables, named after the row: `starting`, `cantStart`, `recording`, `noLivePreview`, `stoppedByCall`, `stoppedByOtherApp`, `noInput`, `lowSpace`, `spaceStop`, `limit`, `micDenied`, `saving`, `waitingForModel` (with `-HoldFnScreen settings`: Downloading the speech model), `waitingForWiFi` (an automatic download waiting for Wi-Fi, with Download Now; with `-HoldFnScreen settings`: Parakeet's row), `waitingToTranscribe`, `transcribing`, `separatingSpeakers`, `summarising`, `ready` (a conversation with Speaker 1 and Speaker 2), `noSpeech`, `transcribeFailed`, `noAI` (with `-HoldFnScreen settings`: the Summaries row's reason), `summaryFailed`, `recovered`, `recentlyDeleted`, `speakersSkipped` (a conversation Parakeet transcribed without speakers, its reason and Separate Speakers), `noKey` (Claude without a key), `summaryModelDownloading` (with `-HoldFnScreen settings`: the Summary Model row), `waitingToSummarise` (Claude, offline), `keyRejected`, `cloudRateLimited`, `cloudDeclined`, `cloudConfirm` (with `-HoldFnScreen settings`: "Send transcripts to Anthropic?"); and `empty`, `library`, `onboarding`. §5.3's states open the Capture sheet by themselves. `-summaryEngine automatic\|onDevice\|claude\|chatGPT` picks Settings' engine for a fixture without one of its own |
| `-HoldFnScreen recording\|consent\|settings` | that screen over the Library: the Recording screen (the newest recording, real ones too, once the first refresh lists them; with a §5.7 fixture, in that state), Record a Conversation, Settings. `-HoldFnFixture recording -HoldFnScreen consent`: with the consent step on, the consent sheet turned into the Capture sheet of a conversation 3 s in, with its "Ask" prompt. The consent step is disabled by the owner on 2026-10-10 (code kept, `Ask.isEnabled`): `-HoldFnScreen consent` still shows the dormant sheet, and with `-HoldFnFixture recording` it is the plain Capture sheet of a conversation 3 s in, no prompt; `-HoldFnFixture recentlyDeleted -HoldFnScreen settings` opens Recently Deleted |
| `-HoldFnScreen hold` | with a §5.3 fixture: the record button held, its panel of level bars and live words over the Library |
| `-HoldFnTab summary\|transcript` | the Recording screen's tab (by default Summary only when there is one or it is being written) |
| `-HoldFnSearch <terms>` | the Library filtered by a search (the field itself stays hidden until pulled down, as iOS does) |
| `-HoldFnScreen lab` | Settings › Call Lab, in a build with `CALL_LAB_CONDITION=CALL_LAB` |
| `-HoldFnScreen acknowledgements` | Settings › About › Acknowledgements |
| `-appearance light\|dark\|system` | Settings › Appearance itself (the `appearance` key) |
| `-HoldFnRenderWidgets YES` | Debug: the control (Control Center, Lock Screen), the Live Activity on the Lock Screen in all three states, the island compact, minimal and expanded, and the marks, light and dark, as PNGs in `Documents/WidgetGallery`, drawn with the widget extension's own views |

```sh
xcrun simctl launch "iPhone 17" com.holdfn.HoldFn -HoldFnFixture empty -HoldFnRenderWidgets YES
open "$(xcrun simctl get_app_container "iPhone 17" com.holdfn.HoldFn data)/Documents/WidgetGallery"
```

In Xcode, the shared scheme has these under Run › Arguments, switched off.
`xcrun simctl ui "iPhone 17" appearance dark` switches the system's appearance.

**State of the app:** every screen of §5 is built on the engine: the
Library, Capture (tap, touch and hold), Record a Conversation, a Recording,
Settings with Recently Deleted, onboarding (shown until the microphone has
been asked for); and every surface of §6 (below), with the Call Lab in
`--lab` builds.

To screenshot every state, light and dark (`en_DE` gives the owner's 24-hour
times):

```sh
for f in starting cantStart recording noLivePreview stoppedByCall stoppedByOtherApp noInput lowSpace spaceStop limit micDenied \
         saving waitingForModel waitingForWiFi waitingToTranscribe transcribing separatingSpeakers summarising ready noSpeech transcribeFailed noAI summaryFailed \
         recovered recentlyDeleted empty library onboarding; do
  for a in light dark; do
    xcrun simctl terminate "iPhone 17" com.holdfn.HoldFn; xcrun simctl ui "iPhone 17" appearance $a
    xcrun simctl launch "iPhone 17" com.holdfn.HoldFn -AppleLocale en_DE -appearance $a -HoldFnFixture $f   # add -HoldFnScreen recording for §5.7
    sleep 3; xcrun simctl io "iPhone 17" screenshot $f-$a.png
  done
done
```

## The engine (§8.2, §7)

`Engine` (`Shared/Engine.swift`) is the single source of truth, as Chronato's
`PhoneTracker`: views read it (`recordings`, `deleted`, `capture`, `phases`,
`models`, `parakeet`, `hasSpeakerModel`, `waitsForWiFi`, `summaryUnavailable`, `summaryChoice`,
`cloudKeys`, `summaryModel`, `storageBytes`, `status(of:)`,
`summaryStatus(of:)`), only its methods change it (`record`, `stop`,
`dismissCapture`, `rename`, `delete`, `restore`, `deleteNow`,
`transcribeAgain`, `summarise`, `separateSpeakers`, `downloadModel`, `downloadParakeet`,
`downloadSpeakerModel`, `choose`, `setKey`, `downloadSummaryModel`, `audioToShare`, `open`). The
app creates it and calls `refresh()` at launch and on every return to the
foreground, and `open(_:)` with each file opened in HoldFn; `Engine.shared` is
the one intents act on.

| File | What |
|---|---|
| `Store.swift` | `Documents/Recordings/<yyyy.MM.dd-HHmm>/` in Meetfacts' session layout: `meta.json` (`Meta`: Meetfacts' keys plus `kind`, `locale`, `interrupted {at_ms, reason}`, `consent {confirmed_at, language, wording}`, `recovered`, `source_name`, and HoldFn's `deleted_at`, `transcribe_error`, `summary_error`, `speakers_error` (why a conversation has no speakers), `summary_running` (an on-device summary under way, for the crash check)), `name.txt`; `Recording`; crash recovery; Recently Deleted (30 days); Open in HoldFn (`receive`: a copy into the import inbox, `Library/Application Support/Inbox/`) and the import; free space; `Prefs`, `Ask` (§4's wording, and `Ask.isEnabled`, the consent step's switch: disabled by the owner on 2026-10-10, code kept). |
| `Recorder.swift` | `AVAudioSession` `.record`, not mixable, no interruptions from system alerts; an `AVAudioEngine` tap through `Resampler` to 16 kHz mono 16-bit LPCM `mic.caf`; interruptions (the legacy notification on 26, `didBecomeInactive` on 27) stop it for good, `call` when `CXCallObserver` has a call that hasn't ended, else `other`; a new input carries on in the same file. Logs to `com.holdfn.HoldFn` / `recorder`. |
| `Parakeet.swift` | The default transcriber (D13): Parakeet TDT 0.6B v3 through FluidAudio, an actor with HoldFn Mac's calls (`AsrModels.downloadAndLoad(version: .v3)`, a fresh `TdtDecoderState` per file, `ASRConfig(melChunkContext: false)`), loaded when a take starts in the foreground and released in the background with nothing to do or on a memory warning; the speaker turns of a conversation (`OfflineDiarizerModels.load` handed to an `OfflineDiarizerManager`, `.cpuAndNeuralEngine`; not `prepareModels`, which deletes the speaker model after any failed load and hides the error; a load failure reads "The speaker model didn't load.", and the files stay); `Speakers`, the reasons a conversation has none; the download (D14: `isExcludedFromBackup` first, then `ModelHub.download` of what is missing of both models, the speaker model best effort, once, from Hugging Face; FluidAudio is in `offlineMode` everywhere else, and a Parakeet that fails to load is deleted and shows Not downloaded). The pure part, self-tested: words into lines (Meetfacts' `ParakeetEngine` grouping), lines and turns into "Speaker N" (Meetfacts' `SpeakerLabeler.label`). Logs to `transcriber`. |
| `Transcriber.swift` | Apple's `SpeechAnalyzer` + `SpeechTranscriber`, the live preview and Parakeet's fallback: a file with progress; `SpeechModel` (`AssetInventory` status and download; its statuses are Parakeet's too); `LivePreview`, volatile and finalised text while recording, and the transcript itself when it covered a foreground, uninterrupted take before Parakeet is downloaded. |
| `Transcript.swift`, `Transcode.swift` | Meetfacts' `Transcript` and `Transcode.toAAC`, copied; `exportM4A` for Share › Audio and imports. |
| `Summary/` | Meetfacts' `MeetingSummary`, `SummaryPrompt`, `Summarizer`, `AppleSummaryEngine`, copied with TN3193's change: parts by the model's token count against its context size, condensed, then summarised; permissive guardrails; the output language pinned to the transcript's. `appleIntelligenceNotEnabled` names the Siri checks (D16); the raw availability is logged to `summary` at every refresh. `Summarizer.route`: which engine a job gets (Automatic: Apple Intelligence, else the summary model, never a cloud engine; a chosen engine never falls back). `CloudSummaryEngine.swift` (D19): Claude (Messages API) and ChatGPT (Responses API), raw `URLSession` (HoldFn's only network code), one JSON schema, refusal and cut-off handling, at most two retries on 429/500/503/529 after `retry-after`; `Keychain`, the keys, this device only. `LocalSummaryEngine.swift` (D18): Qwen3 4B through mlx-swift-lm, its download through swift-huggingface's `HubClient`, a 4,096-token context, refused under 3.5 GB of free memory, released after each job. |
| `Engine.swift` | The take (`Capture`: starting, recording, can't start, stopped by a call, another app, a full iPhone or the 8-hour limit; levels, live text, no input, minutes left), finishing (meta.json first, then the live transcript, AAC, the queue), the one-at-a-time queue (transcribe, separate speakers when Separate Speakers is tapped (only a tap downloads the speaker model) or a download ends for a conversation that missed the model or couldn't load it, then summarise 2 minutes or more; the summary model only in the foreground, cancelled at `willResignActive`, Claude and ChatGPT only online and, by themselves, only for recordings started after their confirmation), §8.2's engine rules (`route`: Transcribe Again in a language is Apple's in it, else Parakeet once downloaded, Apple's in the same job if it fails, else Apple's, else wait; `liveIsTranscript`), the transcript's language (`Language.recognised`, `NLLanguageRecognizer`) into `meta.json`'s `locale`, the download's network rule (D17, `mayDownload`: Download tapped on any network; by itself only on a path `NWPathMonitor` reports satisfied, not expensive and not constrained, else `waitsForWiFi` until such a path comes while HoldFn is open, offline too; an automatic download is cancelled off Wi-Fi and resumes from its partial files, and a tapped one that fails off Wi-Fi waits for Wi-Fi too), `Finisher` (the `BGContinuedProcessingTask` a Stop tap submits, with progress). |

The filesystem is the queue: what a folder lacks is what is left to do, so a
kill retries at the next launch, and a folder changed in Files never breaks
the Library. A failure is written to `meta.json` only when HoldFn was open and
nothing cut the work short; Try Again clears it.

**Self-test** (Debug): the engine's logic, in the Simulator, one line per
check, exit status 0 or 1:

```sh
xcrun simctl launch --console-pty "iPhone 17" com.holdfn.HoldFn -HoldFnSelfTest YES
```

It covers `meta.json`'s keys and reading a Meetfacts one, the store (names,
titles, Transcribe Again, Recently Deleted, the 30-day purge, Recover), crash
recovery (AAC after it, after a kill mid-compression, and a kill after a call
stopped the take: Stopped by a call, not Recovered), the transcript, the
live-text rule and word joining, §8.2's engine rules, the download's network
rule (expensive, constrained and offline paths, tapped against automatic), the language recognised
in a German and an English transcript, Parakeet's words into lines, the
speaker labels (most overlap, the nearest turn within 2 s, one speaker no
labels) and "Speaker N:" in Copy, the automatic-summary rule,
summary parsing, the summarizer's parts against a fake 100-token engine, which
summary engine a job gets, the Claude and ChatGPT request bodies and headers,
their replies (text blocks only, refusal, cut off, the model named), error
words and retries through a fake transport (no request leaves), the Keychain
in a test service, the speaker step's reasons, AAC
and `.m4a`, the resampler (100 buffers, no frame lost), Open in HoldFn's
copy into the import inbox (a system copy already taken, a file it can't
copy) and the import, an open that arrives while a refresh is in flight
(the share sheet's cold launch), and every
§5.7 state through its fixture. `-HoldFnSelfTestRecord YES` adds two seconds
from the microphone through the engine, once the microphone is allowed
(`xcrun simctl privacy "iPhone 17" grant microphone com.holdfn.HoldFn`); on a
Mac that gives the Simulator no microphone, CoreAudio aborts there.

**Fixtures** (`App/Fixtures.swift`) are real folders in `Caches/Fixture`, read
through the store: every fixture but `empty` and `onboarding` has the same
five recordings; a §5.7 state adds the newest one in that state (the one
`-HoldFnScreen recording` opens); a §5.3 state sets `capture`.

## System surfaces (§6)

| What | Where | How |
|---|---|---|
| Live Activity, Dynamic Island | `Shared/LiveActivity.swift`, `Widgets/` | Started with a take's first buffer; Stop ends it at once, an interruption ends it with the stopped state (kept up to four hours). At launch a "Recording" activity left by a crash or a kill is ended at once. The caret is the live element. Stop runs Stop Recording. |
| HoldFn Recording control | `Widgets/` | A `ControlWidgetButton` (`mic`) running Record or Stop: Control Center, the Lock Screen, the Action button. |
| App Intents | `Shared/Intents.swift` | Start Recording (optional language) and Record or Stop are `AudioRecordingIntent` and `LiveActivityIntent`, `supportedModes` background plus `.foreground(.dynamic)`: with Live Activities off, the microphone not yet allowed, or a session the background couldn't activate while no call holds the microphone (S-3's fallback), they `continueInForeground` and record there, where the Capture sheet follows the take. Stop Recording is a `LiveActivityIntent`; Get Latest Transcript returns the newest finished recording's text. All act on `Engine.shared`, which is the app's engine. |
| Siri | `HoldFnShortcuts`, `App/AppShortcuts.xcstrings` | "Record with HoldFn", "Stop recording in HoldFn"; „Aufnahme mit HoldFn starten", „Aufnahme in HoldFn beenden" (D8). The catalog puts a `de.lproj` in the app, so on a German iPhone the system draws its own words in German (search's Cancel, `ContentUnavailableView.search`); HoldFn's dates and times are fixed English patterns ("Fri, 9 Oct", "00:40"). |
| Open in HoldFn | `Config/HoldFn-Info.plist`, `App/HoldFnApp.swift`, `Store.receive` | The audio document types put HoldFn in the share sheet's app row and in "Open in…". `onOpenURL` (SwiftUI also delivers a cold launch's URL there) hands the file to `Engine.open`, which copies it at once — not at the next refresh (WEI-378): a share sheet's temporary export and its one-shot grant need not outlive a launch refresh. The copy is made with the file's security scope and through `NSFileCoordinator`, into `Library/Application Support/Inbox/`, and the import follows on the refresh. The system's copy in `Documents/Inbox/` is removed once copied (one left there without an open is received at the next refresh); a file opened in place stays where it is. The recording's folder appears only once the `.m4a` is exported; a kill or a failed export leaves the inbox file for the next open. A failed coordinated read is retried as a plain copy in the same scope. What came of the open — `arrived`, then `received` or the reason — is written to `Prefs.lastOpen` and shown in Settings › Last Shared File, and the reason is in the alert: on a device that is the whole diagnosis, no Mac and no unified log (WEI-378). |
| Finishing after a Live Activity Stop | `Engine`, `Finisher` | The stop submits the continued-processing task too; whether the system accepts it from the background is S-3b (`engine` log: "finishing task not accepted" or "running"). |

**Call Lab** (§3.4, `App/CallLab.swift`, only with `CALL_LAB`): C-4 and
C-6 on the recorder's own session code (Mix with others switches it to
`.playAndRecord` + `.mixWithOthers`). It logs one JSON line per event to
`Caches/Call Lab/<time>.jsonl`, `{"event": …, "t": <ISO 8601 with ms>, …}`:
`rms` every second (`dbfs`, `frames`), `interruption`, on iOS 27 `inactive`
and `resumption`, `route`, `call` (CXCallObserver), `activate`, `engine`,
`app` (foreground, background), `mediaServicesReset`. Share Log and Audio
sends the log and the last CAF. A release archive has no trace of it:
`scripts/ios-release.sh` fails a build without `--lab` whose binary contains it.

## The mark and the icon

`Shared/Brand.swift` draws the flat mark as a SwiftUI shape from the Mac's
`BrandMark` numbers (`Sources/holdfn/UI/BrandMark.swift`, which needs AppKit):
the master, and the glyph's Idle, Listening, Transcribing and Needs attention
states. Change both together.

The app icon is the Mac's Icon Composer document, `Branding/HoldFn.icon`,
referenced rather than copied (`ASSETCATALOG_COMPILER_APPICON_NAME` `HoldFn`);
actool compiles it into `Assets.car`: the layered stack iOS 26 draws with
Liquid Glass and flattened 1024 px images for the App Store. To inspect what a
build ships:

```sh
xcrun assetutil --info <HoldFn.app>/Assets.car | jq -r '.[] | select(.Name == "HoldFn") | [.AssetType, .Appearance // "any", .PixelWidth // ""] | @tsv'
```

The `Brandmark` image set that onboarding (88 pt) and About show is a 264 px
copy of `Branding/AppIcon-iOS-1024.png`, the icon drawn full bleed and opaque,
which `make icon` writes:

```sh
make icon
sips -Z 264 Branding/AppIcon-iOS-1024.png --out iOS/App/Assets.xcassets/Brandmark.imageset/Brandmark.png
```

## Your Mac (HoldFn Link)

HoldFn or Meetfacts on the owner's Mac can do the heavy work: Settings ›
iPhone on the Mac turns on a server and shows a QR code; Settings › Your Mac
on the iPhone scans it (or the Camera app opens the `holdfn://pair` link, or
the code is pasted). The protocol is `Shared/MacLink.swift`, a byte-for-byte
copy of the Mac's `Sources/holdfn/Link/MacLink.swift` (`make lint` compares
them; Meetfacts carries a third copy).

- **Connection:** TCP with TLS 1.2 and a pre-shared key
  (TLS_PSK_WITH_AES_128_GCM_SHA256): the QR code carries a random 256-bit key
  and a pairing id, the Mac's addresses (Wi-Fi, Ethernet, Tailscale's
  100.64/10) and its `.local` name. Bonjour (`_holdfn-link._tcp`) finds the
  Mac when its address changed; the key is never in the TXT record. A phone
  without the key never finishes a handshake. Reset Pairing on the Mac shuts
  out every phone paired before.
- **Kept:** pairings in the Keychain (service `com.holdfn.HoldFn.maclink`,
  this device only); the Mac keeps its pairing in `iphone-link.json` (0600)
  beside its settings. The Mac deletes each upload once transcribed; nothing
  joins its library unless Sync is on.
- **Routing (`MacLinkStore`, `Engine`):** Off, When Available (default once
  paired) or Mac Only decides transcription; Settings › Summaries decides
  summaries (Automatic and Your Mac go to a paired Meetfacts first).
  When Available falls back to this iPhone's own route when no Mac answers;
  Mac Only leaves the recording "Waiting for your Mac" and tries again at the
  next foreground. Summaries go to a Meetfacts Mac that has a summary model
  when the engine is Automatic or Your Mac. Transcribe Again always runs on the iPhone.
- **Sync (`LibrarySync`, Meetfacts only):** with "Sync my meetings with my
  iPhone" on in Meetfacts and Sync on here (default), the iPhone runs
  `index`/`get`/`put` after each queue drain (at most every 30 s), on pull to
  refresh and on Sync Now. The Mac's meetings come down as text once
  transcribed (no audio); this iPhone's recordings go up with their audio once
  transcribed, meta.json last. Transcript, summary and name follow the newer
  change; meta.json is never overwritten across. Deletes don't travel: a set
  of meetings already seen on both sides (UserDefaults `macSyncKnown`) stops
  one deleted on one side from coming back; Recently Deleted is skipped.
- **Fixtures:** `macPaired` (Settings › Your Mac with a Meetfacts Mac named
  Studio), `macTranscribing` and `macSynced` (a meeting from the Mac); `-HoldFnScreen mac` and `pair` open those
  pages.

## TestFlight

```sh
scripts/ios-release.sh --dry-run        # unsigned Release archive + App Store checks, no Apple account
scripts/ios-release.sh --lab --dry-run  # the same with the Call Lab compiled in
ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_XXXXXXXXXX.p8 ASC_KEY_ID=XXXXXXXXXX ASC_ISSUER_ID=<issuer uuid> \
  scripts/ios-release.sh [--lab]        # archive, check, upload to App Store Connect
```

The script archives the `HoldFn` scheme (Release, generic iOS device) into
`dist/ios/`, checks the archive (the two bundle ids and no other extension,
matching versions and build numbers of the app and the widget extension, the
§8.1 Info.plist keys with the document types, the icon, both privacy
manifests) and exports it with
`iOS/ExportOptions.plist` (`app-store-connect`, `destination` `upload`), which
uploads it. It signs in with an App Store Connect API key from the environment
only; `-allowProvisioningUpdates` lets automatic signing create the profiles
for the two App IDs (a signed Release archive with both ids succeeds, 10 October
2026; distribution signing is first exercised by the export). The build number is a UTC timestamp (or `BUILD_NUMBER`);
`MARKETING_VERSION` is the version testers see. The upload needs the App Store
Connect app record for iOS first (D1), and the first one waits for
`design/holdfn-mark` to merge (D2).

**`--lab`** sets `CALL_LAB_CONDITION=CALL_LAB`, which the app target adds to
its compilation conditions, so the Call Lab (§3.4, Settings › About) is
compiled in; and it exports with `testFlightInternalTestingOnly`, so the build
can only reach internal testers. A build without `--lab` never contains it: the
script passes `CALL_LAB_CONDITION=` (an exported one would otherwise reach the
build) and fails the archive if its binary has the Call Lab's strings. To
see the Call Lab in the simulator, build with `CALL_LAB_CONDITION=CALL_LAB`.

`ITSAppUsesNonExemptEncryption` is `NO`: every encryption HoldFn uses is the
operating system's own, which is exempt: HTTPS for FluidAudio's model download
and the opt-in cloud summaries, and Network.framework's TLS for the link to
the owner's Mac. The script fails if
any file in `iOS/` names Foundation's URL-session class (which is why this README
doesn't) and if the widget extension's binary carries FluidAudio.
