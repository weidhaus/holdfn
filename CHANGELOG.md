# Changelog

## 1.2.18 — 2026-11-07

### New

- **Uninstall HoldFn…** in Settings › General removes the app, its login agent, the speech models it downloaded, caches, settings, vocabulary and logs, and shows how much space each frees. Speech models in shared folders, which other apps may use, stay unless you tick them. Your licence and trial stay, so a reinstall picks up where you left off.
- Updates never stop: a licence of any age gets every update, and the "Updates until" date is gone.
- Check for Updates is always in the menu, and About › Updates has the automatic check and download switches.
- If an update downloads but doesn't install, HoldFn says so and links the download.

### Licence and Pro

- When Pro is off, the menu and the Licence pane say why (refunded, deactivated, offline too long, or a key for another app) and how to get it back.
- Activating a key turns Pro on straight away, with no restart.
- Removing a licence frees its activation, so you can use the key on another Mac.
- The key field picks the key out of a pasted email, and Return activates it.
- After the trial ends, Pro stays on until HoldFn restarts, and the app says so; one notice tells you when Pro has ended.

### First run

- Setup remembers where you left off, and the menu offers Finish Setting Up HoldFn… until it's done.
- "Open HoldFn when you log in" is ticked on the last screen.
- A refused microphone or Input Monitoring permission tells you where to turn it on.
- The model download shows its size, checks for free space first, explains failures in plain words, and retries when you're back online.
- Running HoldFn straight from the disk image is caught, with a reminder to move it to Applications first.
- Opening HoldFn again while it's running opens Settings instead of starting a second copy.
- "Filler removal" is now called "Clean up fillers" everywhere.

## 1.2.1 — 2026-10-13

### Fixed

- App updates now use the public Cloudflare feed and signed R2 downloads.
- Production Polar licence benefits are configured for HoldFn and the two-app bundle.
