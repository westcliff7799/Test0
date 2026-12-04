import AVFoundation
import MediaPlayer
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: Player
    @State private var voices: [VoiceOption] = []

    var body: some View {
        NavigationStack {
            Form {
                voiceSection
                tapSection
                dictationSection
                musicSection
                textSection
                Section {
                    Button("Reset all settings", role: .destructive) { player.settings = AppSettings() }
                }
            }
            .navigationTitle("Settings")
            .onAppear { if voices.isEmpty { voices = VoiceOption.all() } }
        }
    }

    // MARK: Voice

    private var voiceSection: some View {
        Section {
            Picker("Voice", selection: $player.settings.voiceID) {
                Text("System default").tag("")
                ForEach(voices) { v in Text(v.label).tag(v.id) }
            }
            .pickerStyle(.navigationLink)
            SliderRow(title: "Speed", value: $player.settings.speed, range: 0.1...3, step: 0.05) { String(format: "%.2f×", $0) }
            SliderRow(title: "Pitch", value: $player.settings.pitch, range: 0.5...2, step: 0.05) { String(format: "%.2f", $0) }
            SliderRow(title: "Volume", value: $player.settings.volume, range: 0.1...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            Toggle("Read brackets, quotes and dashes", isOn: $player.settings.speakPunctuation)
            SliderRow(title: "Pause between paragraphs", value: $player.settings.paragraphPause, range: 0...3, step: 0.1) { String(format: "%.1f s", $0) }
            Button("Test voice") { player.testVoice() }
        } header: {
            Text("Voice")
        } footer: {
            Text("For a much better voice: iPhone Settings → Accessibility → Spoken Content → Voices, download an “Enhanced” or “Premium” voice, then pick it here.")
        }
    }

    // MARK: Taps

    private var tapSection: some View {
        Section {
            ForEach(1...6, id: \.self) { n in
                Picker("\(n) tap\(n == 1 ? "" : "s")", selection: tapBinding(n)) {
                    ForEach(TapAction.allCases) { a in Text(player.label(for: a)).tag(a) }
                }
            }
            Stepper("Rewind \(player.settings.rewindCount) sentence\(player.settings.rewindCount == 1 ? "" : "s")",
                    value: $player.settings.rewindCount, in: 1...10)
            Stepper("Skip forward \(player.settings.skipCount) sentence\(player.settings.skipCount == 1 ? "" : "s")",
                    value: $player.settings.skipCount, in: 1...10)
            SliderRow(title: "Tap counting window", value: $player.settings.tapWindow, range: 0.3...5, step: 0.05) {
                String(format: "%.2f s", $0)
            }
            Picker("Earbuds send", selection: $player.settings.tapMode) {
                ForEach(TapMode.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Say the action after a tap", isOn: $player.settings.spokenFeedback)
            Toggle("Rewind / skip starts playing", isOn: $player.settings.navStartsPlayback)
            NavigationLink("Earbud test") { TapTestView() }
        } header: {
            Text("Earbud taps")
        } footer: {
            Text("Beats Studio Buds and AirPods count at most 3 presses in a row (2 = “next track”, 3 = “previous track”) and ignore any more. For 4–6, press in groups with a short break between them: 4 = 3, break, 1 · 5 = 3, break, 2 · 6 = 3, break, 3. Readout adds up groups that arrive within the counting window, so set it longer than your break (about 1.5 s). Use Earbud test to see exactly what your buds send.")
        }
    }

    private func tapBinding(_ n: Int, _ map: WritableKeyPath<AppSettings, [Int: TapAction]> = \.tapMap) -> Binding<TapAction> {
        Binding(
            get: { player.settings[keyPath: map][n] ?? TapAction.none },
            set: { player.settings[keyPath: map][n] = $0 })
    }

    // MARK: Dictation

    private var dictationSection: some View {
        Section {
            Toggle("Dictation mode", isOn: $player.settings.dictation)
            if player.settings.dictation {
                Stepper("About \(player.settings.dictationWords) words at a time",
                        value: $player.settings.dictationWords, in: 2...12)
                Toggle("Wait for a tap before the next phrase", isOn: $player.settings.waitForTap)
                if !player.settings.waitForTap {
                    SliderRow(title: "Writing time per word", value: $player.settings.secondsPerWord, range: 0.25...6, step: 0.25) {
                        String(format: "%.2f s", $0)
                    }
                }
                ForEach(1...6, id: \.self) { n in
                    Picker("\(n) tap\(n == 1 ? "" : "s")", selection: tapBinding(n, \.dictationTapMap)) {
                        ForEach(TapAction.allCases) { a in Text(player.label(for: a)).tag(a) }
                    }
                }
            }
        } header: {
            Text("Writing it down")
        } footer: {
            Text("Reads a few words at a time, breaking at commas where it can, then waits while you write: words × writing time, or until you tap. While you write, “Repeat sentence” replays the phrase you just heard. These taps are used only in dictation mode.")
        }
    }

    // MARK: Music

    private var musicSection: some View {
        Section {
            Picker("Music app", selection: $player.settings.musicSource) {
                ForEach(MusicSource.allCases) { Text($0.label).tag($0) }
            }
            if player.settings.musicSource == .appleMusic {
                NavigationLink {
                    PlaylistPicker()
                } label: {
                    LabeledContent("Playlist", value: player.settings.appleMusicPlaylistName ?? "Whatever played last")
                }
                Toggle("Shuffle", isOn: $player.settings.shuffleMusic)
            }
        } header: {
            Text("Music (5 taps)")
        } footer: {
            Text(player.settings.musicSource == .appleMusic
                 ? "5 taps starts Apple Music, even with your phone locked. After that your earbuds control the music. To go back, say “Hey Siri, resume reading in Readout”, or open Readout and press play. It picks up where you left off."
                 : "iPhone doesn't let apps start Spotify in the background. With your phone locked, 5 taps stops Readout and Spotify usually resumes if it was playing before. With Readout open, it also opens Spotify. To go back, say “Hey Siri, resume reading in Readout”.")
        }
    }

    // MARK: Text

    private var textSection: some View {
        Section("Text") {
            Picker("Paragraphs split at", selection: $player.settings.split) {
                ForEach(ParagraphSplit.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Follow along while reading", isOn: $player.settings.followAlong)
            SliderRow(title: "Text size", value: $player.settings.textSize, range: 14...32, step: 1) { "\(Int($0)) pt" }
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}

struct VoiceOption: Identifiable, Hashable {
    let id: String
    let label: String

    static func all() -> [VoiceOption] {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { a, b in
                let am = a.language.hasPrefix(lang), bm = b.language.hasPrefix(lang)
                if am != bm { return am }
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                if a.language != b.language { return a.language < b.language }
                return a.name < b.name
            }
            .map { v in
                let quality: String
                switch v.quality {
                case .premium: quality = " · Premium"
                case .enhanced: quality = " · Enhanced"
                default: quality = ""
                }
                return VoiceOption(id: v.identifier, label: "\(v.name) (\(v.language))\(quality)")
            }
    }
}

struct TapTestView: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        List {
            Section {
                Text("1. Start reading something.\n2. Lock your phone or leave this screen open.\n3. Tap your earbud 1–6 times and watch what arrives here.")
                    .font(.callout)
            }
            Section("Try without earbuds") {
                HStack {
                    ForEach(1...6, id: \.self) { n in
                        Button("\(n)") { player.dispatch(taps: n) }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            Section {
                if player.tapLog.isEmpty {
                    Text("No button events yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(player.tapLog.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.footnote, design: .monospaced))
                }
            } header: {
                HStack {
                    Text("Events (newest first)")
                    Spacer()
                    Button("Clear") { player.clearTapLog() }.font(.footnote)
                }
            }
        }
        .navigationTitle("Earbud test")
    }
}

struct PlaylistPicker: View {
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var status = MPMediaLibrary.authorizationStatus()
    @State private var playlists: [MusicHandoff.Playlist] = []

    var body: some View {
        List {
            Button {
                choose(nil)
            } label: {
                row("Whatever played last", selected: player.settings.appleMusicPlaylistID == nil)
            }
            if status == .authorized {
                ForEach(playlists) { p in
                    Button { choose(p) } label: {
                        row("\(p.name) (\(p.count))", selected: player.settings.appleMusicPlaylistID == p.id)
                    }
                }
            } else if status == .denied || status == .restricted {
                Text("Readout isn't allowed to see your music. Turn on Media & Apple Music for Readout in iPhone Settings to choose a playlist.")
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .navigationTitle("Playlist")
        .task {
            status = await MusicHandoff.requestAccess()
            if status == .authorized { playlists = MusicHandoff.playlists() }
        }
    }

    private func row(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
        }
    }

    private func choose(_ p: MusicHandoff.Playlist?) {
        player.settings.appleMusicPlaylistID = p?.id
        player.settings.appleMusicPlaylistName = p?.name
        dismiss()
    }
}
