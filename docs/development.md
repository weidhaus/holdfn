# Developing HoldFn

How to build, test and release HoldFn from this repository. For contributing
in general, see [CONTRIBUTING.md](../CONTRIBUTING.md); for using the app, the
[guide](guide.md).

## Install from source

```sh
git clone https://github.com/weidhaus/holdfn.git parrot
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

## Build from source

Needs Swift 6.2 (Xcode 26+). Both targets build in the Swift 6 language mode with
strict concurrency on — a wrong-actor bug is a compile error here, not a crash
at launch.

```sh
swift build -c release --arch arm64
.build/release/holdfn --help
```

`make icon` redraws `Branding/` from the mark's one geometry
([Branding/brand.md](../Branding/brand.md)). A bundle made by the binary in this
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

## Stack

- **Swift** — single SPM executable target
- **WhisperKit** — Whisper inference via CoreML, ANE-accelerated
- **FluidAudio** — NVIDIA Parakeet TDT inference via CoreML, ANE-accelerated
- **AVAudioEngine** — mic capture
- **CGEventTap** — global hotkey (needs Input Monitoring, separate from Accessibility)
- **CGEvent** — text injection at cursor
- **NSWindow** (borderless, click-through) — recording-indicator pill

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
