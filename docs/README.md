# Readout: read-aloud phone app with earbud tap controls

Paste words or paragraphs and Readout reads them aloud with your phone's built-in voices. Earbud taps control it.

It is a web app you install to your home screen (a PWA). No app store is needed, and everything stays on your phone.

## Earbud taps (default, can be changed in Settings)

| Taps | Reading | While music is playing |
|---|---|---|
| 1 | Play / pause | Play / pause music |
| 2 | Rewind 2 sentences (count adjustable) | Next song |
| 3 | Restart paragraph | Previous song |
| 4 | Next paragraph | Back to reading |
| 5 | Play music | Back to reading (resumes where you left off) |

Each of the 1–5 tap actions can be remapped. The other options are previous paragraph, faster, slower, or do nothing.

### How 4 and 5 taps work on Beats Studio Buds / AirPods

The buds handle multi-taps themselves and only send the phone **play/pause** (1 tap), **next track** (2 taps) and **previous track** (3 taps). Readout counts *next* as 2 and *previous* as 3, then adds up every event that arrives within a short window (default 0.9 s):

* 4 taps arrives as `previous + play` or `next + next`, which adds up to 4
* 5 taps arrives as `previous + next`, which adds up to 5

Your buds may group fast taps differently. To check, open **Settings → Earbud taps**, start reading, and watch the live event log while you tap. If 4 and 5 taps come out wrong, change the *tap counting window* or the *how your earbuds send taps* setting.

Your phone's lock screen next/previous buttons also count as 2 and 3 taps.

## Other features

* Speed 0.5×–3× (the − / + buttons on the player, or a slider), plus pitch, volume and voice choice
* Pause length between paragraphs
* Tap any sentence to jump there
* Remembers your text and your place, and resumes mid-sentence after a pause
* Open a `.txt` file or paste from the clipboard
* Music: add songs from your phone and they are stored inside the app. 5 taps switches to them.
* Optional spoken confirmation after each tap, keep-screen-on, light and dark theme
* Works offline once loaded
* Keyboard for testing on a computer: `1`–`5` simulate taps, `Space` plays/pauses

## Install on your phone

1. Host the `docs/` folder over HTTPS. The easiest way is GitHub Pages: repo **Settings → Pages → Deploy from a branch → `docs/` folder**.
2. Open the URL on your phone.
   * **iPhone:** in Safari, tap Share → **Add to Home Screen**.
   * **Android:** in Chrome, tap ⋮ → **Install app**.
3. Open Readout, paste text, tap **Read this aloud**. The first play has to be a tap on the screen, because phones require that. After that the earbuds work.

## Known limits (web app vs. native app)

* **Android (Chrome):** best support. Earbud buttons and the lock-screen controls work while Readout is playing.
* **iPhone (Safari):** iOS stops web-page speech once the screen locks or you switch apps. Turn on *Keep screen on* in Settings and leave Readout open. Earbud taps work while it's on screen.
* "Play music" plays songs you added to Readout. A web app can't take over Spotify or Apple Music in the background.
* Voice quality depends on the voices installed on the phone. Better ones can be downloaded in iOS Settings → Accessibility → Spoken Content → Voices, or in Android's Text-to-speech settings.

A native app (React Native / Swift / Kotlin) would remove the iPhone screen-lock limit and could control Spotify. The tap-counting and reading logic in `index.html` would carry over directly.
