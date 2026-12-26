# HoldFn guide

The [README](../README.md) says what HoldFn is. This is the reference: how a
take works, every setting, and the `holdfn` command line. Everything here is
also reachable from the menu bar and Settings in the app; the config file and
the command line are for when you want more.

## How to use

1. **Open HoldFn.** It lives in the menu bar. From a source build, either `holdfn install --launch-at-login` (daemonized, runs forever, lives in the menu bar), or `holdfn` in any terminal tab.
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
A list at `~/.config/holdfn/vocabulary.txt` (Settings › Vocabulary, free)
rewrites those to your spelling:
one term per line, optionally `Term: alias1, alias2`. Longer terms also
match a one-letter misspelling. Short or unrelated-looking misses need an
alias.

Rephrase (free, Settings › Dictation › Rephrase) tidies a take before it is
typed: pause, then say "rephrase", "as email" or "shorter" to end it, or hold
the modifier you pick there while you dictate. Apple's on-device model does it
by default; an oMLX model is the other choice. If the rewrite drops or adds a
number, time, date or name, or the model is slow, the take is typed as you
said it.

Snippets (Pro, Settings › Snippets) type your own text when you say a
phrase: "my email" becomes your address, "my phone number" your number.
A trigger matches anywhere in a take, ignoring case and punctuation, so pick
a phrase you wouldn't say for anything else. They are kept in
`~/Library/Application Support/HoldFn/snippets.json`, readable by you alone.

Command Mode (Pro, Settings › Dictation) edits text you select. Select it,
hold ⌃ together with your push-to-talk key, say the change ("make this
shorter", "bullet points", "translate to German") and let go. The result
replaces the selection; ⌘Z in the app undoes it. With nothing selected, say
what to write and it is typed at the cursor. The result is checked first: if
it drops or adds a "not", a number or a date the instruction did not
mention, the selection stays and the result goes to the clipboard. Saved
commands turn a short phrase into a full instruction; hold ⌃ and say nothing
to run the last command again. It uses Rephrase's model, so Rephrase must be
on. Saved commands live in `~/Library/Application Support/HoldFn/commands.json`.

Tones (Pro, Settings › Tones) set how takes read per app, per kind of app
(personal chats, work chats, email, AI chats, code) or per window title
(a website such as Gmail). A title rule beats an app, an app beats its kind.
"Start with a lowercase letter" and "No full stop at the end" apply to every
take there with no model. Tone, du/Sie and your own rules go into Rephrase:
on a take you ask to rephrase, or on every take where you tick it. Kept in
`~/Library/Application Support/HoldFn/tones.json`.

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
the state at a glance ([Branding/brand.md](../Branding/brand.md)), its menu names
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

If oMLX fails on a take, HoldFn transcribes the same recording with Parakeet
Multilingual on this Mac and the pill says so. It needs that model already
downloaded, and it does not wait while another Parakeet model downloads;
otherwise the take fails as before. While oMLX works on a take, HoldFn checks
its status. If the check cannot reach the server, or times out twice in a row
at 5 seconds each, Parakeet starts beside oMLX, and HoldFn uses whichever
answers first. A server that answers the check gets the time it needs to load its
model. If Parakeet fails or hears nothing, oMLX's answer or error stands. After
two timed-out checks, oMLX then gets 15 more seconds before the take fails, so
later takes are not held back.

Parakeet Multilingual covers 25 European languages. HoldFn does not know which
language you speak before it transcribes, so it falls back in any other
language too, and that text will be wrong. If you dictate in Japanese, say,
remove Parakeet Multilingual in HoldFn → Models to switch the fallback off.

Your chosen model does not change: the
next take tries oMLX again, and Parakeet leaves memory once oMLX works. The
live preview never uses Parakeet this way. Recordings sent from the iPhone
fall back in the same way, with the same status check.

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
