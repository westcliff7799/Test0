import SwiftUI

struct ListenView: View {
    @EnvironmentObject private var player: Player
    var openLibrary: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if player.paragraphs.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing to read yet", systemImage: "text.book.closed")
                    } description: {
                        Text("Paste text, add a web link or open a file in your library.")
                    } actions: {
                        Button("Add something to read", action: openLibrary)
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    reader
                }
            }
            .navigationTitle(player.currentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) { PlayerBar() }
        }
    }

    private var reader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(player.paragraphs.indices, id: \.self) { p in
                        ParagraphText(
                            index: p,
                            sentences: player.paragraphs[p],
                            current: player.position.paragraph == p && !player.finished ? player.position.sentence : nil,
                            size: player.settings.textSize)
                            .id(p)
                    }
                }
                .padding()
            }
            .environment(\.openURL, OpenURLAction { url in
                // Each sentence is a link like readout://jump?p=2&s=1
                guard url.scheme == "readout",
                      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                      let p = items.first(where: { $0.name == "p" })?.value.flatMap({ Int($0) }),
                      let s = items.first(where: { $0.name == "s" })?.value.flatMap({ Int($0) })
                else { return .systemAction }
                player.jump(paragraph: p, sentence: s)
                return .handled
            })
            .onChange(of: player.position.paragraph) { _, p in
                guard player.settings.followAlong else { return }
                withAnimation { proxy.scrollTo(p, anchor: .top) }
            }
            .onAppear { proxy.scrollTo(player.position.paragraph, anchor: .top) }
        }
    }
}

/// One paragraph; every sentence is tappable and the current one is highlighted.
struct ParagraphText: View {
    let index: Int
    let sentences: [String]
    let current: Int?
    let size: Double

    var body: some View {
        Text(attributed)
            .font(.system(size: size))
            .lineSpacing(size * 0.3)
            .tint(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        for (i, sentence) in sentences.enumerated() {
            var part = AttributedString(sentence)
            part.link = URL(string: "readout://jump?p=\(index)&s=\(i)")
            if i == current {
                part.backgroundColor = Color.yellow.opacity(0.4)
            }
            result += part
            if i < sentences.count - 1 { result += AttributedString(" ") }
        }
        return result
    }
}

struct PlayerBar: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(player.statusLine)
                Spacer()
                if let end = player.sleepEndsAt {
                    Label { Text(timerInterval: Date.now...max(end, Date.now), countsDown: true) } icon: { Image(systemName: "moon.zzz.fill") }
                } else if player.sleepAtParagraphEnd {
                    Label("End of paragraph", systemImage: "moon.zzz.fill")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .monospacedDigit()

            ProgressView(value: player.progress)

            HStack {
                barButton("backward.end.fill", "Restart paragraph") { player.restartParagraph() }
                Spacer()
                barButton("gobackward", "Rewind \(player.settings.rewindCount) sentences") { player.rewind() }
                Spacer()
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28))
                        .frame(width: 64, height: 64)
                        .background(Color.accentColor, in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Spacer()
                barButton("goforward", "Skip forward \(player.settings.skipCount) sentences") { player.skipForward() }
                Spacer()
                barButton("forward.end.fill", "Next paragraph") { player.nextParagraph() }
            }

            HStack(spacing: 12) {
                Button { player.setSpeed(player.settings.speed - 0.1) } label: { Image(systemName: "minus") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Slower")
                Text(String(format: "%.2f×", player.settings.speed))
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 60)
                Button { player.setSpeed(player.settings.speed + 0.1) } label: { Image(systemName: "plus") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Faster")
                Spacer()
                SleepMenu()
                Button {
                    if player.inMusicMode { player.play() } else { player.startMusic() }
                } label: {
                    Image(systemName: player.inMusicMode ? "music.note.list" : "music.note")
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)
                .tint(player.inMusicMode ? Color.accentColor : Color.primary)
                .accessibilityLabel(player.inMusicMode ? "Back to reading" : "Play music")
            }
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private func barButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .frame(width: 44, height: 44)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
    }
}

struct SleepMenu: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        Menu {
            Button("Off") { player.setSleep(.off) }
            ForEach([5, 10, 15, 30, 45, 60], id: \.self) { m in
                Button("\(m) minutes") { player.setSleep(.minutes(m)) }
            }
            Button("End of this paragraph") { player.setSleep(.endOfParagraph) }
        } label: {
            Image(systemName: player.sleepEndsAt != nil || player.sleepAtParagraphEnd ? "moon.zzz.fill" : "moon.zzz")
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .accessibilityLabel("Sleep timer")
    }
}
