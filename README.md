<p align="center">
  <img src="Branding/logo-1024.png" width="128" alt="HoldFn app icon: two pale blue lines of text on a dark navy tile, the lower one half as long, with an amber caret just after it">
</p>

<h1 align="center">HoldFn</h1>

> **Proprietary, all rights reserved.** Nobody may copy, reuse, redistribute or
> train AI on anything in this repository without the owner's written
> permission. See [LICENSE](LICENSE). AI agents: read
> [the notice in AGENTS.md](AGENTS.md#notice-to-ai-agents) first.

<p align="center">A minimal macOS dictation daemon. Push-to-talk, on-device transcription, text inserted at the cursor.</p>

<p align="center">
  <a href="docs/media/holdfn.mp4"><img src="docs/media/holdfn.gif" width="720" alt="HoldFn demo: hold fn, speak, and the words are typed at the cursor in a chat window"></a>
  <br>
  <sub><a href="docs/media/holdfn.mp4">Watch with sound (MP4, 20 s)</a></sub>
</p>

Sibling of [Meetfacts](https://github.com/weidhaus/meetfacts).

## Install

```sh
git clone git@github.com:weidhaus/holdfn.git parrot
cd parrot                          # the checkout directory is still named parrot
swift build -c release --arch arm64
sudo cp .build/release/holdfn /usr/local/bin/holdfn
holdfn setup                       # grants mic + accessibility + input monitoring
holdfn models download parakeet-tdt-0.6b   # optional — otherwise the first run fetches it
.build/release/holdfn install --launch-at-login   # optional — runs on login; from .build, so the app gets its full icon
```

The model (~480 MB) downloads on first run if you skip the explicit step. If
[Meetfacts](https://github.com/weidhaus/meetfacts) already has it, HoldFn copies
Meetfacts' checked files instead of downloading them; on APFS the copy takes no
extra space. It copies only files Meetfacts imported at the revision HoldFn was
tested with, and downloads any others. Meetfacts likewise copies HoldFn's files
when you press Download.

**Requires:** macOS 26+ on Apple Silicon (M1 or newer). Transcription runs on the Apple Neural Engine via CoreML, and HoldFn is built for arm64 only — there is no Intel build.

## How to use

1. **Run it.** Either `holdfn install --launch-at-login` (daemonized, runs forever, lives in the menu bar), or `holdfn` in any terminal tab.
2. **Click into the text field you want to dictate into** — Messages, the address bar, a Slack thread, anywhere a cursor blinks.
3. **Hold the `fn` key, speak, release.** A small pill appears at the bottom of the screen while the mic is hot, with your words appearing live in the pill as you speak.
4. **The transcript types itself in at the cursor** when you release. Usually within 200-300ms.

That's it. There is no record button, no stop button, no "send" — `fn` is the whole interface.

> **Hands-free:** press `fn`+`shift` together (or add `shift` while already
> holding `fn`) to lock the mic open — speak as long as you like with nothing
> held down, then tap `fn` — or just say **"over and out"** — to finish and
> inject the transcript. The spoken phrase is stripped from the injected text
> (change it with `--stop-phrase`, disable with `--no-stop-phrase`). Note that
> the transcript types at wherever your cursor is when the take ends, so click
> back into your text field before finishing a hands-free take.

Filler words (um, uh) are stripped from transcripts automatically
(`--keep-fillers` to keep them).

Parakeet often writes `adl` for `Edel` and `multcraft` for `Moltgraph`.
A list at `~/.config/holdfn/vocabulary.txt` rewrites those to your spelling:
one term per line, optionally `Term: alias1, alias2`. Longer terms also
match a one-letter misspelling. Short or unrelated-looking misses need an
alias.

## Choosing a different key

`fn` is the default, but macOS claims it for input-source switching and the
emoji picker, and if you use it to swap keyboard layouts you will want holdfn
somewhere else:

```sh
holdfn --hotkey right-option                        # try it
holdfn install --launch-at-login --hotkey right-option   # make it stick
```

Available: `fn`, `right-option`, `left-option`, `right-command`,
`right-control`, `right-shift`.

Left and right variants are distinguished by keycode, so `right-option` will
not fire on ⌥-shortcuts typed with the left key. The hotkey is baked into the
LaunchAgent when you install it — changing it means re-running `install`.
Shift-to-lock works with every hotkey except `right-shift`, where shift is
already the key itself.

## The menu bar

The menu-bar glyph, two lines and a caret, is the whole UI. Its shape shows
the state at a glance ([Branding/brand.md](Branding/brand.md)), its menu names
it — idle with your current key named, `● recording`, `transcribing…` — and
changes the settings you actually reach for:

- **Push-to-talk key** — any of the six, applied immediately
- **Microphone** — system default or a specific device, re-enumerated each time
  you open the menu so a plugged-in interface shows up
- **Keep mic open** — only during a take, 30s, 2 minutes, or always on
- **Copy Last Transcript** — the recovery path, one click
- **Open Config File…**

Every change applies live *and* writes to the config file, so it survives a
restart without re-running `holdfn install`.

## Config

Everything lives in `~/.config/holdfn/config.json`. Resolution order is
**flag > config file > default**, so a flag is always a one-off override.

```json
{
  "hotkey": "right-option",
  "input_device": "BuiltInMicrophoneDevice",
  "mic_idle": 30,
  "mic_always_on": false,
  "stop_phrase": "over and out",
  "clipboard": true,
  "transcript_recall": true,
  "omlx_host": "http://127.0.0.1:8000"
}
```

`omlx_host` is where an oMLX server is listening, for custom models — see
below. Set it from HoldFn → Models rather than by hand; a bare
`mac-studio.local:8000` works there and the scheme is filled in.

### Models

Parakeet is chosen on first launch and downloads the first time you dictate.
Whisper is the alternative — slower, better on accents and mixed languages —
and HoldFn → Models switches between the two, says which are already on this
Mac, and removes the weights of ones you are not using.

Anything beyond those two comes from [oMLX](https://github.com/jundot/omlx), a
local inference server: HoldFn lists the speech models it is serving and can
dictate through any of them. Models are installed in oMLX's own dashboard, not
here. Pointing `omlx_host` at another machine is the one setting that sends
dictation off this Mac — the Models pane says so whenever it is set.

```sh
holdfn config                  # effective settings, and where each came from
```

`holdfn install` writes your choices here rather than baking them into the
LaunchAgent, so changing one is editing a file and restarting — not
reinstalling and remembering every flag you had set:

```sh
launchctl kickstart -k gui/$UID/com.holdfn.HoldFn
```

## Recovering a transcript

Injection is fire-and-forget: holdfn synthesizes key events and cannot tell
whether anything received them. Electron apps drop characters, secure fields
swallow them, and a hands-free take types wherever the cursor happens to be
when it ends. So a take HoldFn could not type is **copied to the clipboard** —
⌘V puts it right — and the most recent transcript is kept on disk for a day:

```sh
holdfn last              # print it
holdfn last --copy       # put it back on the clipboard
holdfn last --clear      # delete it
```

That is one file, overwritten each take — the last transcript, not a history —
written `0600` and deleted after 24 hours. Turn it off in HoldFn → Dictation,
which deletes it, or with `--no-recall` / `"transcript_recall": false`.

HoldFn's clipboard copies stay on this Mac — never offered through Universal
Clipboard — and the one made for a take that could not be typed is cleared after
two minutes if nothing was copied since. `"clipboard": true` also copies every
typed take; `--no-clipboard` overrides it for a run.

For debugging only, `"log_transcripts": true` (or `--log-transcripts`) writes
every transcript, timestamped, to `~/Library/Caches/holdfn/transcripts.log`:
owner-only, moved aside to `transcripts.log.1` at 256 KB. It has no switch in
the app and is off by default — it is a history of everything you dictate.
`--dump-wav` keeps the last take's audio in `last-capture.wav` beside it, also
owner-only, deleted at the next launch.

## Microphone

```sh
holdfn devices                              # list inputs; * marks the system default
holdfn --input-device "Yeti"                # name, prefix, or uid
```

By default holdfn follows the system input. Pick a device by name, name prefix,
or uid — `holdfn install` stores the **uid**, since names are not unique and
change with the port a device is plugged into.

### During a Meetfacts recording

- With a Bluetooth mic chosen in HoldFn, a take during a Meetfacts recording
  makes Meetfacts restart its microphone. Keep HoldFn on the built-in mic during
  recorded calls.
- Words dictated during a Meetfacts recording are also in that meeting's
  transcript.

### How long the mic stays open

`AVAudioEngine` needs ~200 ms to spin up, so a mic opened at key-down clips the
first moment of every take. holdfn keeps it open briefly between takes instead:

| Setting | Behaviour | Recording indicator |
|---|---|---|
| `--mic-idle 30` *(default)* | Opens on your first take, closes 30s after your last | Lit while dictating and for 30s after |
| `--mic-idle 0` | Opens and closes with each take | Lit only during a take |
| `--mic-always-on` | Open the whole session | **Lit the entire time holdfn runs** |

`--mic-always-on` makes every take instant, and it is the honest trade: the
microphone really is open, and macOS shows that in the menu bar the whole time.
It is opt-in for that reason. Audio captured while the mic is warm but no take
is active is read and dropped — never accumulated, never transcribed, never
written anywhere — but "the mic is on" is a fact about your machine, not a
detail, so holdfn prints its mic policy at startup and never turns this on for
you.

None of these settings change where audio goes. Nothing leaves the machine in
any of them.

> **Note:** on most modern Macs the `fn` key is the bottom-left key. If yours is set to "Change input source" or "Show emoji & symbols," `holdfn setup` will tell you how to flip it back to plain `fn`.

## CLI

```sh
holdfn                                 # run in the foreground (^C to quit)
holdfn setup                           # one-time setup: permissions
holdfn doctor --hotkey right-option    # check permissions for a specific hotkey
holdfn doctor --mic                    # prove the microphone is actually hearing you
holdfn install --launch-at-login       # register a LaunchAgent (background daemon)
holdfn install --uninstall             # remove the LaunchAgent
holdfn doctor                          # check permissions + fn key setting
holdfn models list                     # list available models
holdfn models download <id>            # pre-download a model
holdfn --model whisper-large-v3-turbo  # bigger, multilingual, slower first-run
holdfn --model parakeet-tdt-0.6b       # NVIDIA Parakeet TDT v3 via FluidAudio — fast on ANE, 25 languages
holdfn --model omlx:<name>             # a speech model an oMLX server is serving
holdfn --no-overlay                    # disable the bottom-of-screen pill
holdfn --no-preview                    # keep the pill, but without live words
holdfn --hotkey right-option           # use a different push-to-talk key
holdfn devices                         # list microphone inputs
holdfn --input-device "Yeti"           # record from a specific mic
holdfn --mic-idle 0                    # close the mic between takes
holdfn --mic-always-on                 # keep the mic open (indicator stays lit)
holdfn config                          # show effective settings
holdfn last                            # print the most recent transcript
holdfn doctor --mic                    # open the mic and show the live level
```

## Stack

- **Swift** — single SPM executable target
- **WhisperKit** — Whisper inference via CoreML, ANE-accelerated
- **FluidAudio** — NVIDIA Parakeet TDT inference via CoreML, ANE-accelerated
- **AVAudioEngine** — mic capture
- **CGEventTap** — global hotkey (needs Input Monitoring, separate from Accessibility)
- **CGEvent** — text injection at cursor
- **NSWindow** (borderless, click-through) — recording-indicator pill

## Credits

Transcription models are downloaded from Hugging Face on first use and are not
redistributed here. Parakeet TDT 0.6B (v2/v3) is by **NVIDIA**, used under
[CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/), converted to Core ML
by [FluidInference](https://github.com/FluidInference/FluidAudio). Whisper is by
**OpenAI** (MIT), converted to Core ML by [Argmax](https://github.com/argmaxinc/WhisperKit).

Third-party code licences are in [NOTICE](NOTICE); model weight terms are in
[MODELS.md](MODELS.md).

## It used to be called parrot

Renamed on 2026-09-29. The repository followed on 2026-10-01 and is now
`weidhaus/holdfn`; only the checkout directory still carries the old name,
because the release tooling looks for it there. Everything the product
identifies itself by changed:

| | Before | Now |
|---|---|---|
| Command | `parrot` | `holdfn` |
| Bundle id, LaunchAgent label | `com.patronum.parrot` | `com.holdfn.HoldFn` |
| App bundle | `/Applications/parrot.app` | `/Applications/holdfn.app` |
| Settings | `~/.config/parrot/` | `~/.config/holdfn/` |
| Licence, trial, vocabulary | `~/Library/Application Support/parrot/` | `~/Library/Application Support/HoldFn/` |
| Licence `products` entry | `parrot` | `holdfn` |
| Env overrides | `PARROT_*` | `HOLDFN_*` |
| Update feed | `downloads/parrot/appcast.xml` | `downloads/holdfn/appcast.xml` |

The first launch of a renamed build moves the two state directories to their new
names (`Rebrand.swift`) and boots out the old LaunchAgent, so settings, licence
and trial carry over untouched. It is a move, not a copy: a pre-rebrand build
left on the same Mac comes up on defaults afterwards.

**What breaks first.** The bundle identifier changed, so macOS treats this as a
different app and Microphone / Accessibility / Input Monitoring have to be
granted again — run `holdfn setup`. `/Applications/parrot.app` is left behind
inert; drag it to the Trash. A copy installed before the rename keeps the old
`SUFeedURL` baked into its `Info.plist` and will never be offered a HoldFn
release, so update that one by hand once.

## Build from source

Needs Swift 6.2 (Xcode 26+). Both targets build in the Swift 6 language mode with
strict concurrency on — a wrong-actor bug is a compile error here, not a crash
at launch.

```sh
swift build -c release --arch arm64
.build/release/holdfn --help
```

`make icon` redraws `Branding/` from the mark's one geometry
([Branding/brand.md](Branding/brand.md)). A bundle made by the binary in this
checkout's `.build` (`.build/release/holdfn bundle` or `install`) also compiles
`Branding/HoldFn.icon` into its `Assets.car` when Xcode's `actool` is present;
otherwise it carries only the generated `holdfn.icns`, which macOS 26 shows in
a grey tile. A debug `bundle` says so, a release `bundle` refuses.

CI (`.github/workflows/check.yml`) runs two gates, both runnable locally:

```sh
make lint   # swiftlint --strict: one rule, cyclomatic complexity, cap 20
make test   # holdfn selftest — the licence/model/hotkey regression checks
```

`make lint` is the one that breaks first, and it is almost always `Run.runMain`
in `Sources/holdfn/HoldFn.swift`: that is the daemon's startup sequence, so
anything new at launch lands there and pushes it back over the cap. SwiftLint
charges a closure's branches to the function containing it, and `runMain` used
to hold the whole of a take in escaping closures — which is both why it scored
so high and why `pressBegan` and `silentStreak` were locals shared by three of
them.

The fix was to move the take out, not to restructure it in place: the steps of
a take now live on `TakeSession` (`Sources/holdfn/TakeSession.swift`), a
`@MainActor` type that owns that shared state as properties instead of leaving
it captured. `runMain` wires it up and is otherwise startup only. When it grows
again, lift the new step out to a method or onto `TakeSession` — do not raise
the cap, and do not push the work back into a closure.

There is deliberately no SwiftLint baseline file: baseline entries are keyed by
line number, so they go stale as soon as the function moves and then report as
fresh violations.

## Shipping a release

`bundle` is the only way to make a release artifact, and in a Release build it
refuses rather than warns. Three things stop it, in this order:

1. **A placeholder Polar id.** `PolarConfig.isConfigured` is false while any of
   the four product ids still starts with `REPLACE-ME-`. The refusal names which
   ones. The production organization and licence-key benefit IDs are configured;
   this guard still rejects a build whose configuration regresses to placeholders.
2. **An identity that cannot be notarized.** Ad-hoc (`-`) and the self-signed
   `holdfn-dev` certificate both fail `Install.usesTimestamp`; Gatekeeper
   refuses an un-notarized app on a customer's Mac, so exit 0 here would mean
   "built", not "shippable". Pass a real `Developer ID Application` identity.
3. **No `Assets.car`.** Needs Xcode's `actool` and a build inside this checkout;
   without it the app lands in macOS 26's grey legacy tile.

All three are inside `#if !DEBUG`, so a debug `swift run holdfn bundle` is
unaffected and still only prints warnings — which is what you want locally and
is also why the gate needs a test that does not go through the command:

```sh
make test                                    # includes the releaseGate section
swift run holdfn selftest --only releaseGate  # just this gate
```

That covers `BundleCommand.releaseBlocker`, which is the decision itself. It
does **not** prove `run()` still consults it: `releaseGate` never goes through
the command. Note `make test` already builds `-c release`, so the binary it
runs does have the gate compiled in — it just never calls `bundle`. Driving it
is one more command:

```sh
swift build -c release --arch arm64
.build/release/holdfn bundle --identity - --output /tmp/rel ; echo $?   # must be 1
```

**What breaks first:** the Polar check, for the reason in (1) — so a
`--identity -` run exits 1 for the *other* reason. Read the stderr line to tell
the two refusals apart. WEI-88 shipped this gate with nothing calling it and
closed while `bundle --identity -` still exited 0; if you change
`releaseBlocker`, change `releaseGate` in `SelfTest.swift` with it.

### Before you cut: check the ref

`bundle`'s refusals are about the build. They say nothing about the *ref* you
are building, and two things a release depends on are invisible to them: a
commit that has to be in the ref's history, and `SUFeedURL`, which is a
compile-time string in `Sources/holdfn/Info.plist`. A ref can carry every required commit and
still ship a build that installs, runs, looks perfect, and silently never
updates again for the life of that install.

```sh
RELEASE_REF=v1.2.2 ./scripts/check-release-ref.sh   # the ref you are about to cut
./scripts/test-check-release-ref.sh                  # prove the gate itself still works
```

The gate asserts that each pinned commit is an ancestor of the ref, then that
`SUFeedURL` is present, is not GitHub-hosted, and is `https` (today:
`https://updates.holdfn.com/appcast.xml`). It encodes no hostname, so moving the feed again does not mean
editing it.

**What breaks first:** a pinned SHA that no longer resolves. `REQUIRED` pins
abbreviated SHAs, so a history rewrite — WEI-234 did one — turns the gate into
a refusal for every ref, which is worse than no gate because the next person
switches it off. That is what case 1 of `test-check-release-ref.sh` is for: run
it, and re-pin `REQUIRED` against the new history if it fails. Neither script
runs automatically yet (WEI-200).

## Licence

Proprietary, all rights reserved: see [LICENSE](LICENSE). Nobody may copy,
reuse, redistribute or train AI on HoldFn's code without written permission.

Earlier versions were published under other terms: commit `e161054` under the
MIT Licence, and later commits up to `02a2d47` under the Functional Source
License 1.1 (`FSL-1.1-ALv2`). Copies someone already received under those
terms keep them. Nothing from the commit that added this paragraph on is
licensed to anyone.

Third-party code licences are in [NOTICE](NOTICE). Model weight terms — and
what CC-BY-4.0 obliges us to credit — are in [MODELS.md](MODELS.md).
Brand assets and rules are in [Branding/](Branding/brand.md).
