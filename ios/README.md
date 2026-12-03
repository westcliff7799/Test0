# Readout for iPhone

Native iPhone app: paste text, add a web link or open a file, and Readout reads it aloud. It keeps reading with the phone locked. Your Beats or AirPods taps control it.

## Earbud taps (all changeable in Settings)

| Taps | Action |
|---|---|
| 1 | Play / pause |
| 2 | Rewind 2 sentences (count adjustable) |
| 3 | Restart paragraph |
| 4 | Next paragraph |
| 5 | Play music (Apple Music or Spotify) |
| 6 | Skip forward 2 sentences (count adjustable) |

Beats Studio Buds only send the phone three signals: play/pause for 1 press, "next track" for 2 presses, and "previous track" for 3 presses. They count at most 3 presses in a row and ignore any more (6 quick presses arrive as a single "previous track"). For 4–6, press in groups with a short break between them, and Readout adds the groups up if they arrive within the counting window:

* 4 = 3, break, 1
* 5 = 3, break, 2
* 6 = 3, break, 3

Set **Settings → Tap counting window** longer than your break (about 1.5 s). **Settings → Earbud test** shows exactly what your buds send.

**Going back to reading after music:** once music is playing, your earbuds control the music app, not Readout. To return, say **"Hey Siri, resume reading in Readout"**, or open Readout and press play. It continues from the word where you stopped.

## Features

* **Library:** keeps all your texts, and each one remembers where you were
* **Add text:** paste it, fetch it from a web link (article text only), or open a `.txt` or `.html` file
* **Controls:** speed 0.5×–3× (the − / + buttons on the player), pitch, volume, voice (Enhanced/Premium voices supported), and the pause between paragraphs
* **Sleep timer:** 5–60 minutes, or stop at the end of the current paragraph
* **Reading view:** tap any sentence to jump there; the screen follows along with the highlighted sentence
* **Lock screen:** lock-screen controls work, and reading pauses if your earbuds disconnect or a call comes in
* **Siri:** "Resume reading in Readout" and "Pause Readout"

## Putting it on your iPhone (about 10 minutes the first time)

You need a Mac with **Xcode 16 or newer**, which is free from the Mac App Store, and a cable for your iPhone.

1. **Get the code.** On GitHub, open this repo, switch to the branch `claude/sleepy-volta-v040c1`, then click **Code → Download ZIP** and unzip it.
2. **Open the project.** Double-click `ios/Readout.xcodeproj`.
3. **Sign in.** In Xcode, open **Xcode → Settings → Accounts**, click **+**, and add your Apple ID. A free Apple ID is fine.
4. **Set up signing.** In the left sidebar, click the blue **Readout** project, then the **Readout** target, then the **Signing & Capabilities** tab.
   * **Team:** pick your name (Personal Team).
   * **Bundle Identifier:** it is set to `com.westcliff7799.readout`. If Xcode says that ID is taken, change it to something else unique, like `com.yourname.readout`.
5. **Connect your iPhone.** Plug it in and unlock it. If asked, tap **Trust**. Then turn on **Settings → Privacy & Security → Developer Mode**; the phone restarts.
6. **Run it.** At the top of Xcode, choose your iPhone as the run destination and press **▶ (Run)**.
7. **Trust yourself as a developer.** The first time, iPhone asks you to do this: go to **Settings → General → VPN & Device Management**, tap your Apple ID, then tap **Trust**. Open Readout.

With a free Apple ID, the app stops opening after 7 days. To fix that, plug in and press ▶ again; your library is kept. A paid Apple Developer account ($99/yr) removes the 7-day limit and lets you install through TestFlight.

**If Xcode shows errors:** this code was written without a Mac to build on, so a small fix-up may be needed. Copy the red error messages (or take a screenshot) and paste them to Claude.

## Tips

* **Better voices:** iPhone **Settings → Accessibility → Spoken Content → Voices**. Download an *Enhanced* or *Premium* voice, then pick it in Readout → Settings → Voice.
* **Apple Music playlist:** Readout → Settings → Music → Playlist. It asks for access to your music. Without a playlist, 5 taps resumes whatever Music played last.
* **Spotify:** iPhone doesn't let other apps start Spotify in the background. With the phone locked, 5 taps stops Readout, and Spotify usually picks up if it was playing before you started reading. With Readout open on screen, 5 taps also opens Spotify.

## Code map

| File | What it does |
|---|---|
| `Readout/Player.swift` | Speech, tap counting, lock-screen/earbud commands, sleep timer, music hand-off |
| `Readout/TextParser.swift` | Splits text into paragraphs and sentences |
| `Readout/WebImporter.swift` | Fetches a web page and extracts the article text |
| `Readout/LibraryStore.swift` | Saved texts and reading positions |
| `Readout/MusicHandoff.swift` | Apple Music / Spotify |
| `Readout/Intents.swift` | Siri shortcuts |
| `Readout/*View.swift` | Screens |

`project.yml` is a backup in case Xcode can't open the project file: run `brew install xcodegen && xcodegen` in this folder to regenerate it.
