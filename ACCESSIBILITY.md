# Accessibility

HoldFn is itself an accessibility tool: for people who can't type, or find it
hard, dictation is the way into the Mac. That is why dictation is free and
stays free.

This page lists what the app supports today, as far as the code in this
repository shows. If something here doesn't hold on your Mac, that's a bug:
please [open an issue](https://github.com/weidhaus/holdfn/issues/new?template=bug.yml).

## What works

- **One key, no pointer.** Hold your key, speak, let go. You choose the key
  in Settings, so it can be one you can reach comfortably.
- **No holding needed** (Pro). With Hands-free, tap a second key while you
  hold, let go and keep talking. A spoken stop phrase (Pro) ends the take
  without touching the keyboard.
- **VoiceOver.** HoldFn announces what happens to a take, such as "Typed" or
  "Replaced", whichever app is in front. While VoiceOver is on and you wear
  headphones, a quiet tick tells you the microphone is listening. Controls in
  Settings and onboarding have VoiceOver labels; decorative images are hidden
  from VoiceOver.
- **Increase Contrast.** The recording pill, onboarding and the app window
  draw stronger edges when Increase Contrast is on in System
  Settings › Accessibility › Display.
- **Reduce Motion.** The recording pill and onboarding drop their animations
  when Reduce Motion is on.
- **Keyboard in dialogs.** Return confirms and Escape cancels in onboarding
  and the confirmation sheets.
- **Nothing lost.** A take HoldFn couldn't type is copied to the clipboard,
  and `holdfn last` prints the most recent one.

## Known limits

- **You need to speak.** HoldFn turns speech into text; without speech it
  can't help.
- **Recognition isn't equal for every voice.** Accents, dialects, speech
  differences and very quiet speech are recognised less well. The speech
  models are other people's work; you can switch between several in
  Settings.
- **You need one key.** HoldFn can't yet be started without a key.
- **No full audit yet.** The app is built from standard macOS controls and
  labelled for VoiceOver, but it hasn't had an end-to-end VoiceOver audit.
- **The iPhone app** in [iOS/](iOS/) isn't released yet and isn't covered here.

## Report a barrier

[Open an issue](https://github.com/weidhaus/holdfn/issues/new?template=bug.yml)
and say which screen or feature, what you use (VoiceOver, Switch Control, a
keyboard only, a display setting) and what got in the way. If you'd rather not
post in public, write to contact@holdfn.com. Pull requests that fix a barrier
are very welcome.
