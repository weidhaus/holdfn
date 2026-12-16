# HoldFn for iPhone: App Store review

What App Store Connect asks for, and what the review sees. The account steps
(the app record, the API key, the submission itself) are the owner's.

## Review notes (paste into App Review Information › Notes)

> HoldFn records voice notes and conversations and transcribes them on the
> iPhone. No account and no sign-in: every feature works on the device.
>
> To try it: tap Record, speak, tap Stop. The first transcript downloads the
> speech model once (about 480 MB, over Wi-Fi unless you tap Download Now in
> Settings › Speech Model).
>
> Optional, Settings › Your Mac: owners of our Mac apps HoldFn or Meetfacts
> can let the iPhone send recordings to their own Mac, which transcribes
> them and sends the text back. The Mac shows a QR code (Settings › iPhone
> on the Mac); the iPhone scans it with the camera. The connection is
> encrypted with a key only that QR code carries; nothing goes to a server
> of ours. Without a paired Mac the iPhone does everything itself, and
> nothing changes. With Meetfacts, the user can also turn on Sync on both
> devices: their meetings are copied between the iPhone and their own Mac
> over the same direct, encrypted connection, never through a server.
> A screen recording of pairing is attached.
>
> Summaries are optional: on-device (Apple Intelligence or a model the user
> downloads), or Claude or ChatGPT with the user's own API key, which they
> turn on after a confirmation that names the provider.

Attach a screen recording of the pairing (Mac page, scan, a recording
transcribed by the Mac). The review has no Mac paired, so without it the
reviewer can't see the feature and may ask (Guideline 2.1).

## Permissions the review will see

| Key | When it is asked | Text |
|---|---|---|
| Microphone | the first Record | `NSMicrophoneUsageDescription` |
| Camera | Scan Code on Pair Mac, only then | "HoldFn scans the pairing code on your Mac. Nothing is recorded or kept." |
| Local Network | the first look for a paired Mac, only after pairing | "HoldFn finds your paired Mac on this network, …" |

`NSBonjourServices` lists `_holdfn-link._tcp` only. `scripts/ios-release.sh`
fails an archive without these keys or the `holdfn` URL scheme.

## App Privacy (the nutrition label)

Suggested answer: **Data Not Collected.** Recordings, transcripts and
summaries stay on the iPhone; the link goes to the owner's own Mac, which
we can't reach; Claude or ChatGPT are reached with the user's own key, on
their own account, and only when they turn it on. No analytics, no
tracking, no account. `PrivacyInfo.xcprivacy` declares the required-reason
APIs only. This is the owner's call to confirm in App Store Connect.

## Privacy policy URL

App Store Connect needs one. The app's About page links
https://holdfn.com/datenschutz/, which today speaks of the Mac app only
("die App HoldFn auf Ihrem Mac"). Before submission it needs a section for
the iPhone app; the exact text is the owner's. Points it has to cover:
recordings and transcripts stay on the iPhone (and in its backups); the
speech model download from Hugging Face; the opt-in summaries through
Anthropic or OpenAI with the user's own key; and the optional link to the
user's own Mac (local network or their own VPN, encrypted, nothing to us).

## Export compliance

`ITSAppUsesNonExemptEncryption` is `NO`: only the operating system's
encryption (HTTPS, Network.framework's TLS).
