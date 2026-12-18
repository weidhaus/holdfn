<p align="center">
  <img src="Branding/logo-1024.png" width="128" alt="HoldFn app icon: two pale blue lines of text on a dark navy tile, the lower one half as long, with an amber caret just after it">
</p>

<h1 align="center">HoldFn</h1>

<p align="center"><b>Hold a key. Speak. It's typed.</b><br>
Push-to-talk dictation for macOS. Transcribed on your Mac, typed where your cursor is.</p>

<p align="center">
  <a href="https://github.com/weidhaus/holdfn/releases/latest"><img src="https://img.shields.io/github/v/release/weidhaus/holdfn?label=release&color=1E2547" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B%20%C2%B7%20Apple%20silicon-1E2547?logo=apple&logoColor=white" alt="macOS 26 or later on Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-FSL--1.1--ALv2-1E2547" alt="Licence: FSL-1.1-ALv2"></a>
  <a href="https://holdfn.com"><img src="https://img.shields.io/badge/web-holdfn.com-FFB547" alt="holdfn.com"></a>
</p>

<p align="center">
  <a href="https://updates.holdfn.com/holdfn-latest.dmg"><b>Download for Mac</b></a> ·
  <a href="https://holdfn.com">Website</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="CHANGELOG.md">What's new</a>
</p>

<p align="center">
  <a href="docs/media/holdfn.mp4"><img src="docs/media/holdfn.gif" width="720" alt="HoldFn demo: hold fn and speak to type anywhere, Rephrase a ramble into an email, Command Mode, and the rest of the features"></a>
  <br>
  <sub><a href="docs/media/holdfn.mp4">Watch with sound (MP4, 32 s)</a></sub>
</p>

HoldFn transcribes what you say on your Mac and types it at the cursor, in
whatever app you were already using. You don't copy anything out of a window,
and there's no account to make.

## Why HoldFn

- **It types wherever a cursor blinks.** Messages, the address bar, a Slack
  thread: click into a text field, hold the key, speak, let go. The text lands
  at the cursor.
- **Your Mac does the transcribing.** NVIDIA's Parakeet or OpenAI's Whisper run
  on the Apple Neural Engine through Core ML. Parakeet turns a 30-second take
  into text in 0.14 s. After the one-time model download, dictation works with
  the Wi-Fi off.
- **No account, no subscription.** Dictation is free, forever, with any model
  and no limits.
- **Your words, spelled your way.** Vocabulary corrects your names, jargon and
  spellings in every take. Free.
- **Rephrase when you ask for it.** End a take with "rephrase", "as email" or
  "shorter" and a language model tidies it before it's typed: Apple's on-device
  model by default, so the text stays on your Mac, or a model you run in
  Ollama, LM Studio or oMLX. Give Rephrase a key of its own if you like. If the
  rewrite drops or adds a number, time, date or name, HoldFn types what you said
  instead. Free.
- **British spelling, if you like.** Colour, organise, centre and travelled
  instead of the American spellings the speech model writes. Free.
- **A misfire isn't a lost thought.** Your last take is kept for 24 hours, so
  **Copy Last Transcript** puts it back where it belonged.
- **Learn it by trying it.** After your first sentence, short lessons let you
  try Rephrase, Command Mode, Snippets, Vocabulary and Tones right in the
  window. Skip them in one click, or replay them from **Learn HoldFn…**.
- **`fn`, or the key you choose.** If macOS already uses `fn`, move HoldFn to
  right option, right command, right control, right shift or left option, or
  hold a combination of two or three modifiers, like ⌃⌥.

## HoldFn Pro

Pro tidies the text and frees your hands. All Pro features run free for 30 days
when you first open the app, with no account, email or card. After that, Pro is
one payment, not a subscription.

| Feature | What it does |
|---|---|
| **Command Mode** | Select text in any app, hold ⌃ with your key (or a Command key of its own) and say the change: "make this shorter", "bullet points", "translate to German", "reply that Thursday works". The result replaces the selection (⌘Z undoes it); with nothing selected it writes new text at the cursor. Before it replaces anything it checks that no "not", number or date was dropped or made up that you didn't ask to change; if one was, your text stays and the result goes to the clipboard. Save your own commands ("bullets" → your full instruction); hold ⌃ and say nothing to run the last one again. |
| **Translate** | Speak one language and HoldFn types it in another: German, English, French, Spanish, Italian, Portuguese, Dutch, Polish, Swedish, Danish, Czech, Turkish, Ukrainian, Japanese, Chinese (Simplified) or Korean. Every take, only in the apps you choose, or only while you hold a Translate key. It uses HoldFn's own model, downloaded once (2.5 GB) and run on your Mac, or a text model on your oMLX server. If the translation loses a number, a name from your Vocabulary or a "not", you get what you said. |
| **Tones per app** | Casual in WhatsApp, formal with Sie in Mail, "sign off with – C" in Slack: set a tone, du or Sie and your own rules per app, per kind of app or per website (window title, so Gmail in Chrome counts). Lowercase starts and no full stop at the end of chat messages apply instantly, with no model. |
| **Snippets** | Say "my email" or "my phone number" (or any phrase you set) and HoldFn types your own text in its place. Set them in Settings › Snippets; they stay on your Mac. |
| **Clean up fillers** | Um, uh, äh and ähm, dropped before the text lands. |
| **Hands-free** | Press a second key while you hold, let go, and keep talking with the mic open. |
| **Spoken stop phrase** | Say "over and out" (or your own phrase) to finish a take. |
| **Live preview** | See the words in the pill while you're still speaking. |

Prices and the HoldFn + Meetfacts bundle are on [holdfn.com](https://holdfn.com/#price).

## Install

1. [Download the latest HoldFn](https://updates.holdfn.com/holdfn-latest.dmg)
   (or pick a version from [GitHub Releases](https://github.com/weidhaus/holdfn/releases)).
   Every build is signed and notarised by Apple.
2. Open the disk image and drag HoldFn to Applications.
3. Open HoldFn. A short setup asks for the microphone, Accessibility and Input
   Monitoring permissions. The speech model (about 480 MB) downloads once, the
   first time you dictate.

HoldFn updates itself. **Requires macOS 26 or later on a Mac with Apple
silicon** (M1 or newer); there is no Intel build.

## Privacy

Speech recognition runs on your Mac, and there is no HoldFn server that could
receive your audio. The app goes online in four cases, and three of them carry
nothing from your recordings:

| Connection | When | What is sent |
|---|---|---|
| Speech or translation model download | Once per model | A request to Hugging Face |
| Update check | Once a day; can be switched off | A request to updates.holdfn.com |
| Licence check | Only if you bought a licence | The key, this Mac's name and the app version, to Polar |
| Your own oMLX server | Only if you set one up | The recording, or the text of a take you rephrase or a command and its selection |

Nothing is set up for the fourth out of the box: an [oMLX](https://github.com/jundot/omlx)
server is your choice, and the app says so whenever one is set.
The [transparency page](https://holdfn.com/transparenz/) lists all four in full.

## Meetfacts, the sister app

[**Meetfacts**](https://github.com/weidhaus/meetfacts) records both sides of a
call as separate tracks, transcribes it on your Mac, works out who said what,
and writes it up. Same approach, same privacy, and one licence can activate
both apps. [meetfacts.com](https://meetfacts.com)

## Build from source

Needs Swift 6.2 or later (Xcode 26).

```sh
git clone https://github.com/weidhaus/holdfn.git
cd holdfn
swift build -c release --arch arm64
.build/release/holdfn setup     # permissions
.build/release/holdfn           # run it; hold fn and speak
```

The [guide](docs/guide.md) covers every setting and the `holdfn` command line.
[docs/development.md](docs/development.md) covers tests, lint, app bundles and
releases.

## Contributing

Issues and pull requests are welcome, from people and from AI agents. Start with
[CONTRIBUTING.md](CONTRIBUTING.md); agents should read [AGENTS.md](AGENTS.md).

## Credits

Made by **Justus-Constantin Weidhaus**.

Transcription models are downloaded from Hugging Face on first use and are not
redistributed here. Parakeet TDT 0.6B (v2/v3) is by **NVIDIA**, used under
[CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/), converted to Core ML
by [FluidInference](https://github.com/FluidInference/FluidAudio). Whisper is by
**OpenAI** (MIT), converted to Core ML by [Argmax](https://github.com/argmaxinc/WhisperKit).
Third-party code licences are in [NOTICE](NOTICE); model weight terms are in
[MODELS.md](MODELS.md). Brand assets and rules are in [Branding/](Branding/brand.md).

## Licence

[Functional Source License 1.1, Apache 2.0 future licence](LICENSE)
(`FSL-1.1-ALv2`). Read it, build it, run it, personally or commercially,
inside your company, in client work. The one thing it forbids is shipping a
competing product built on it. Each release converts to the plain Apache
License 2.0 two years after it is published.

Commit `e161054` predates this change and was published under the MIT
Licence. It stays MIT: anyone may fork from that commit under those terms.
