# parrot

A minimal macOS dictation daemon. Push-to-talk, on-device transcription, text inserted at the cursor.

Sibling of [quill](https://github.com/El-Patronum/quill).

## Install

```sh
git clone git@github.com:El-Patronum/parrot.git
cd parrot
swift build -c release
sudo cp .build/release/parrot /usr/local/bin/parrot
parrot setup                       # grants mic + accessibility, downloads the model
parrot install --launch-at-login   # optional — runs in the background on login
```

**Requires:** macOS 14+ on Apple Silicon (M1 or newer). Transcription runs on the Apple Neural Engine via CoreML — so the installer refuses to run on Intel.

## How to use

1. **Run it.** Either `parrot install --launch-at-login` (daemonized, runs forever, lives in the menu bar), or `parrot` in any terminal tab.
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

> **Note:** on most modern Macs the `fn` key is the bottom-left key. If yours is set to "Change input source" or "Show emoji & symbols," `parrot setup` will tell you how to flip it back to plain `fn`.

## CLI

```sh
parrot                                 # run in the foreground (^C to quit)
parrot setup                           # one-time setup: permissions + model download
parrot install --launch-at-login       # register a LaunchAgent (background daemon)
parrot install --uninstall             # remove the LaunchAgent
parrot doctor                          # check permissions + fn key setting
parrot models list                     # list available models
parrot models download <id>            # pre-download a model
parrot --model whisper-large-v3-turbo  # bigger, multilingual, slower first-run
parrot --model parakeet-tdt-0.6b       # NVIDIA Parakeet TDT v3 via FluidAudio — fast on ANE, 25 languages
parrot --no-overlay                    # disable the bottom-of-screen pill
parrot --no-preview                    # keep the pill, but without live words
```

## Stack

- **Swift** — single SPM executable target
- **WhisperKit** — Whisper inference via CoreML, ANE-accelerated
- **FluidAudio** — NVIDIA Parakeet TDT inference via CoreML, ANE-accelerated
- **AVAudioEngine** — mic capture
- **CGEventTap** — global hotkey
- **CGEvent** — text injection at cursor
- **NSWindow** (borderless, click-through) — recording-indicator pill

## Build from source

```sh
swift build -c release
.build/release/parrot --help
```
