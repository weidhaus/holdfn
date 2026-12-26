# Changelog

## Unreleased

### Added

- When your oMLX speech model fails (server unreachable, too slow to answer, out of memory or a bad reply), HoldFn transcribes the take with Parakeet Multilingual instead, if you have it downloaded, and the pill says so. A silent server no longer holds a take for up to five minutes: when it can't be reached or is slow to respond, Parakeet starts beside it and the first answer is used. The next take tries oMLX again. Recordings from the iPhone are covered too, once oMLX itself has failed. Parakeet covers 25 European languages, so its text is wrong in any other.

### Fixed

- When a take is copied instead of typed and Rephrase or Translate failed on it too, the pill gives both reasons. The second used to replace the first.
- A command that finishes under a newer take says when its result was not typed, and why.

## 1.2.46 — 2026-12-23

### Changed

- On macOS 27.3 and later, the welcome window warns before Apple's red “System & App Protection Override” sheet: it shows the same rows for every app that gets this permission, HoldFn never opens your photos or browsing history, and each row needs OK before Allow works.

## 1.2.45 — 2026-12-17

### Fixed

- Rephrase with text selected now does what you say to that text, as Command does: select a message, hold Rephrase and say "make it a friendly Slack message, fix the spelling". It used to type what you said over the selection.
- Command and Rephrase do every part of a long instruction, and keep Slack or Markdown formatting when you ask for it.
- A saved command no longer takes over a longer instruction that starts with its word: "fix spelling and make it friendly" is followed as said. Say the saved word alone, or with a pause or "and" before more.
- When the model hands the text back unchanged, HoldFn says so instead of "Replaced". Apple's on-device model does this with long text; an oMLX, Ollama or LM Studio model under Rephrase › Model follows instructions far better.
- A numbered list in a result no longer counts as made-up numbers.

## 1.2.44 — 2026-12-17

### Added

- Key combinations: hold two or three modifiers together, like ⌃⌥, fn⇧ or ⌘⌥, as your push-to-talk key or as a Rephrase, Command or Translate key. Press Record a Key and hold them together, then let go. HoldFn still only listens to your keyboard and never holds back what you type. A combination that would clash with another key, your hands-free key, or a modifier you hold with the push-to-talk key to rephrase, give a command or translate is refused, and HoldFn says why.

## 1.2.43 — 2026-12-17

### Fixed

- Translate and Rephrase now offer oMLX's vision-language models too (such as Qwen VL), which chat like text models. An oMLX serving only those used to offer nothing to pick. OCR models are left out.

## 1.2.42 — 2026-12-17

### Added

- British spelling (free): colour, organise, centre and travelled instead of the American spellings the speech model writes. Switch it on under Dictation › After a take. It also applies after Rephrase, Translate into English and Command Mode, and leaves your Vocabulary, your Snippets, names and code alone. On by default on Macs set to British, Irish, Australian or New Zealand English.

## 1.2.41 — 2026-12-17

### Fixed

- Recording a Rephrase, Command or Translate key no longer changes your dictation key.
- A Rephrase, Command or Translate key that clashed with your dictation key works again as soon as you change the dictation key, without a restart.
- The Translate page is readable in dark mode: Write in and Give up after are no longer greyed out with Translate every take off, since the Translate key uses them too.

## 1.2.40 — 2026-12-17

### Added

- A Translate key of its own (Pro): hold it alone and that take is typed in your Write in language, even with Translate every take off. Record it under Rephrase & Commands › Keys or on the Translate page. Or hold a free modifier with your push-to-talk key, picked on the Translate page.

## 1.2.39 — 2026-12-17

### Added

- Translate (Pro): speak one language, and HoldFn types it in another: German, English, French, Spanish, Italian, Portuguese, Dutch, Polish, Swedish, Danish, Czech, Turkish, Ukrainian, Japanese, Chinese (Simplified) or Korean. Use HoldFn's own model, downloaded once (2.5 GB) and run on this Mac, or a text model from your oMLX. Numbers, names from your vocabulary, addresses and every "not" are checked; if the translation loses one, you get what you said. A take already in that language is typed as it is.
- Tones can choose the language too: write in French in Mail, as spoken in your code editor.
- Write In in the menu bar: pick a language, or As Spoken, for the next take.

## 1.2.38 — 2026-12-16

### Added

- Short lessons after your first sentence: Rephrase, Command Mode, Snippets, Vocabulary and Tones, each tried right in the window. Skip them in one click, or replay them any time from Learn HoldFn… in the menu or on Home.
- Keys of their own for Rephrase and Command Mode (Settings › Rephrase & Commands › Keys): hold one key alone to rephrase or to give a command. Holding your push-to-talk key with a modifier still works.
- A Tailscale row in Settings › iPhone: Get Tailscale or Open Tailscale, and Check Again once it is set up.
- One pairing code connects HoldFn and Meetfacts on this Mac together, so the iPhone shows this Mac once.

### Changed

- HoldFn on your iPhone: choose Your Mac for summaries, all its settings on one Your Mac page, the on-device models listed in Storage with Delete, and a connection status that stays steady.

### Fixed

- Turning on iPhone mode no longer freezes the Mac for several seconds before the pairing code appears.

## 1.2.37 — 2026-12-16

### Added

- HoldFn on your iPhone can use this Mac to transcribe (Settings › iPhone). Pair by scanning the code shown there; the iPhone sends its recording straight to this Mac and gets the text back, nothing in between.
- The pairing code carries this Mac's Tailscale name too, so the iPhone reaches it away from home when both are on your tailnet.

## 1.2.36 — 2026-12-15

### Changed

- Much less text in HoldFn's window. Every page shows its controls with short labels; the longer explanations sit behind an ⓘ beside them.
- Vocabulary keeps a one-line example above your list, so the format is still there once you have added terms.
- When Rephrase can only offer Apple Intelligence, the reason is shown as a warning, with Look Again beside it.

### Fixed

- Tab moves between fields on every page (Snippets, Commands, Licence) instead of re-selecting the field you were in.

## 1.2.35 — 2026-12-15

### Changed

- HoldFn has a proper window: a sidebar of pages beside the page, wide and resizable for a laptop's screen, instead of eight tabs over one long column. Home shows how to dictate, your microphone, speech model and plan, the last transcript with Copy, and a tile for every page.
- Dictation and General lay out in two columns when the window is wide. Rephrase and Command Mode have their own page.

### Added

- Rephrase and Command Mode can use models from Ollama or LM Studio running on this Mac, beside Apple Intelligence and oMLX. When only Apple's model shows, the page says why and offers Look Again.

## 1.2.34 — 2026-12-15

### Fixed

- No more “HoldFn wants to use your confidential information” keychain prompts. The licence, trial and other saved keys move to the newer macOS keychain, which trusts every signed HoldFn release, on the first launch after this update. Nothing to do; your licence and trial carry over.

## 1.2.33 — 2026-12-15

### Added

- Command Mode (Pro): select text in any app, hold ⌃ with your push-to-talk key and say the change ("make this shorter", "bullet points", "translate to German"). The result replaces the selection; with nothing selected it writes new text at the cursor. If the result drops or adds a "not", a number or a date you didn't ask to change, your text stays and the result goes to the clipboard. Save your own commands in Settings › Dictation; hold ⌃ and say nothing to run the last one again.
- Tones (Pro, Settings › Tones): per app, kind of app or window title (Gmail in a browser). Lowercase start and no full stop at the end apply instantly; casual or formal, du or Sie and your own rules shape the rewrite.

### Changed

- Rephrase types a take as spoken when the rewrite loses every "not".
- Vocabulary and Rephrase are free (from 1.2.32).

### Also new since 1.2.30

- Snippets (Pro, from 1.2.31): say "my email" or "my phone number" and HoldFn types your own text.

### Fixed

- Settings panes fit the screen their window is on, refit when displays change, and show that they scroll.

## 1.2.32 — 2026-12-15

### Changed

- Vocabulary and Rephrase are free. Your names and jargon are corrected, and "rephrase", "as email" and "shorter" tidy a take, without Pro. Pro keeps Snippets, hands-free, the spoken stop phrase, clean up fillers and live preview.

## 1.2.31 — 2026-12-15

### Added

- Snippets (Pro): say a phrase like "my email" or "my phone number" and HoldFn types your own text in its place. Set them in Settings › Snippets; they stay on your Mac.

## 1.2.30 — 2026-12-10

### Fixed

- A model whose download stopped part way shows as "download incomplete", with Download & Use and Remove, instead of as downloaded.
- After HoldFn repairs its login item, the new definition takes effect right away instead of at the next login.
- Reinstalling HoldFn, or downloading it again after Uninstall, no longer offers or switches on Open at login.
- On quit, HoldFn waits for its own update installer, not Meetfacts'.

## 1.2.29 — 2026-12-10

### Fixed

- "Clear…" in Settings › Model no longer offers the model that is downloading or loading right now, the model your settings name after a failed first load, or Parakeet weights that another app downloaded.
- Copy Last Transcript is your own copy: pasting a take over it no longer puts it back as this-Mac-only and clears it two minutes later.
- When you pick models quickly, the latest pick wins: a slower, earlier load no longer replaces it, and a failure names the model that failed.
- Closing Settings or the welcome window keeps HoldFn in the Dock while the other one is still open.
- Uninstall also removes the oMLX API key you typed in.

## 1.2.28 — 2026-12-10

### Fixed

- HoldFn follows Meetfacts' oMLX address only when that server runs on this Mac. An address on another machine no longer sends your dictation there without HoldFn asking, and "Use This Mac" stays chosen instead of snapping back.

## 1.2.27 — 2026-12-09

### Added

- HoldFn follows Meetfacts' oMLX address when it has none of its own — the two apps point at the same server, typed once.
- When dictation runs through oMLX, the menu says so beside the model's name, and Settings › Model opens with a line naming the host your audio goes to — on this Mac or elsewhere.
- "Clear…" in the Model settings reclaims every downloaded model but the one in use: with dictation running through oMLX, HoldFn's own downloads can all sit unused, and the sizes add up.

## 1.2.26 — 2026-11-10

### Changed

- Settings is a Mac settings window, the same as Meetfacts': the panes are in a toolbar, the window is named after the pane and fits it, and it opens on the pane you used last. The sidebar and the Done button are gone. Close the window with ⌘W or its close button.
- About now names the oMLX server that receives your audio when it is on another Mac, as the line at the bottom of the window used to.
- Words you add in Settings › Vocabulary are saved when you switch to another pane or close the window.
- A tall pane no longer pushes the Settings window below the Dock.

## 1.2.25 — 2026-11-10

### Fixed

- A speech model name HoldFn doesn't know is no longer replaced when the Mac comes back online, and the menu row about it can be cleared with Use in Settings › Model.
- A model you chose while offline is downloaded and kept once the Mac is back online.
- HoldFn copies Meetfacts' speech model only when it is the exact version HoldFn was tested with, and every file has the recorded size. Otherwise it downloads its own.
- An interrupted copy from Meetfacts no longer leaves a 480 MB folder behind.
- Low disk space no longer blocks the copy from Meetfacts, which takes no extra space. A download that won't fit says the disk is full before it starts.
- A broken settings file can no longer make HoldFn count another app's speech model as its own.
- About › Updates says when an update installs: once the Mac is idle and no HoldFn window is open, or when HoldFn quits.

### Notes

- With a Bluetooth microphone chosen in HoldFn, a take during a Meetfacts recording makes Meetfacts restart its microphone. Keep HoldFn on the built-in microphone during recorded calls. Words you dictate during a Meetfacts recording are also in that meeting's transcript.

## 1.2.24 — 2026-11-10

### Changed

- Fewer notifications. A problem alerts at most once every six hours, even across restarts, and its banner disappears once the problem clears. There are no "working again" banners any more.
- Secure input held by another app (for example Terminal's Secure Keyboard Entry) shows only in the menu. A banner appears when it actually blocks a take, at most once a day per app.
- A chosen microphone that is simply off, such as AirPods in their case, shows a quiet row in the menu without a badge, and stays your choice.
- "Update available" appears once per version. With automatic installs on, a downloaded update installs while the Mac is idle and no HoldFn window is open. If this Mac blocks the install, you hear about it once.
- "HoldFn stopped unexpectedly" no longer appears after a power cut or a restart of the Mac.
- HoldFn's log files are trimmed once they pass 2 MB.
- Vocabulary words left behind under HoldFn's old name are added to your vocabulary.

### Fixed

- A speech model name HoldFn doesn't know no longer makes it restart every few seconds without a menu bar icon. It uses the recommended model and says so in the menu.
- Open at login keeps working after you move HoldFn, and opening a second copy no longer takes it over.
- A speech model downloaded before 1.2.18 is now counted as HoldFn's, so Uninstall and the model folder move find it. A model another app downloaded is never counted.
- Setting the Mac's clock back no longer extends the trial, and a clock that jumps forward for a moment no longer ends it.
- A keychain that can't be read for a moment no longer says your licence or trial has ended.
- People who have used HoldFn since before 1.2.5 no longer see the welcome window again after a macOS update.
- If HoldFn stopped while it had borrowed a Bluetooth headset's microphone, the Mac's usual microphone is set back at the next start.
- The live preview waits longer between tries while oMLX is down.

## 1.2.23 — 2026-11-10

### Changed

- The recording overlay's live text swaps cleanly instead of showing two lines at once, and stays inside the overlay.
- The waveform follows your voice and settles smoothly, without the flicker.
- Under a text cursor the overlay keeps its left edge as you talk, and it stays on screen at the edge of a display.
- A warning or a hint in the overlay grows into place instead of jumping.
- When Rephrase types a take as you said it, the overlay says that first, then why.
- Settings has no repeated title bar, notes line up under the option they belong to, and the Rephrase choices sit in one column.
- Checkboxes and radio buttons use your theme's colour. Focus rings, text selection and the selected row in the sidebar use Ocean blue.
- A main button stays readable when its window isn't in front, for example during setup while you're in System Settings.
- The menu bar icon is centred, and its badges are sharp on non-Retina displays.
- Percentages read "42%" everywhere.

### Fixed

- A dictation with a very large number, or a long run of "hundred", no longer makes Rephrase crash HoldFn.
- A long oMLX model name no longer widens Settings › Rephrase past the window.
- Rephrase types the take as you said it when the rewrite turns "tomorrow" into a weekday or "a few" into a number, drops one of two numbers that are the same, or swaps groups of digits, as in a phone number or an IBAN.
- Two more ways a model declines, in English and German, are caught instead of being typed.
- oMLX waits as long as the timeout you set, up to 120 seconds, instead of giving up at 60. Settings no longer offers the oMLX dashboard for a server that never answered.
- Settings left over from the removed ntfy alerts, including the server's token, are taken out of the settings file.

## 1.2.22 — 2026-11-08

### Changed

- If Meetfacts already has the speech model, HoldFn copies it instead of downloading 480 MB again. On most Macs the copy takes no extra disk space.

## 1.2.21 — 2026-11-07

### Changed

- Clearer wording in the menu, Settings, setup, licence messages and notifications.
- A new blue for buttons, switches, selections and the recording overlay, and a navy app icon with an amber caret.
- In dark mode, blue buttons have dark text, which is easier to read.

## 1.2.20 — 2026-11-07

### New

- **Rephrase** (Pro): pause, then say "rephrase", "as email" or "shorter" (or "umformulieren", "als E-Mail", "kürzer") to end a take, and a language model tidies it, lays it out as an email, or condenses it before it is typed. Said without a pause, as in "send me the invoice as an email", they are typed as words. Or hold a modifier with your key to rephrase a take without saying any of them: ⌥ by default, ⇧ when Fn is your key without hands-free, ⌃ when your key is ⌥. In a hands-free take, hold it as you tap the key to finish. Text you already typed is never touched.
- An email from "as email" keeps its lines. Where HoldFn can't restore your clipboard, the email replaces what was on it.
- Apple's on-device model does the rewriting by default, so nothing leaves your Mac. A text model on your oMLX server can do it instead, which sends the take's text to that server.
- If a rewrite leaves out a number, time, date or name you said, or adds one you didn't, the take is typed as you said it.
- If the model is slow, can't run or declines, the take is typed as you said it and the overlay says why. Esc while it says "Rephrasing…" does that at once, and Copy Last Transcript always has what you said.
- Choose the words, the key, the model and how long to wait in Settings › Dictation › Rephrase.

### Changed

- Removed: pushing alerts to an ntfy server. Alerts stay on the Mac.

## 1.2.19 — 2026-11-07

### Privacy

- Dictated text that goes through the clipboard stays on this Mac: it is never offered to your iPhone or iPad through Universal Clipboard, clipboard managers are told not to keep it, and HoldFn clears its own fallback copy after two minutes, not counting time the Mac is locked or asleep.
- The last transcript is kept for 24 hours, then deleted. Turning it off under Dictation › After a take deletes it straight away.
- HoldFn never follows a redirect to another server with your audio or keys (oMLX, Polar, ntfy).
- Alerts sent to your ntfy server carry generic text and go only over HTTPS or to this Mac, your local network or Tailscale.
- Input Monitoring: HoldFn now passes on, unread, every key press made without your hotkey's modifier. Of the rest it reads only which key it was, and keeps nothing; with Fn as the hotkey, those include the arrow keys, function keys, Home and End, which macOS always marks as Fn keys. The permission texts say exactly what HoldFn sees.
- An emptied licence label no longer falls back to your Mac's name.

### Your files

- Whisper models are kept in HoldFn's own folder, excluded from backup, instead of your iCloud-synced Documents folder. Models HoldFn downloaded are moved there at launch when they're fully on disk; others are downloaded again when first used.
- A settings file that can't be read is set aside and reported in the menu instead of being overwritten by the next change.
- The vocabulary reads as UTF-8, UTF-16 or Latin-1, and a file in another encoding is left as it is rather than rewritten. Saving the vocabulary no longer overwrites terms added elsewhere in the meantime.

### Fixed

- After a shutdown or logout with an update waiting, HoldFn no longer claims the update failed.
- Uninstall waits for a take in progress before removing anything.
- "Pro has ended" is no longer lost when HoldFn quits before it can be shown.
- A model download that only timed out says it couldn't reach Hugging Face, with Try Again, instead of calling the Mac offline.
- After an update that didn't install, HoldFn is back within seconds instead of a minute.

## 1.2.18 — 2026-11-07

### New

- **Uninstall HoldFn…** in Settings › General removes the app, its login agent, the speech models it downloaded, caches, settings, vocabulary and logs, and shows how much space each frees. Speech models in shared folders, which other apps may use, stay unless you tick them. Your licence and trial stay, so a reinstall picks up where you left off.
- A licence of any age gets every update, and the "Updates until" date is gone.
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
