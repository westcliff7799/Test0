import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// Reads the current document aloud one sentence at a time, and turns earbud
/// button presses into 1–6 tap gestures.
final class Player: NSObject, ObservableObject {
    static let shared = Player()

    // MARK: Published state

    @Published private(set) var paragraphs: [[String]] = []
    @Published private(set) var position = ReadingPosition()
    @Published private(set) var isPlaying = false
    @Published private(set) var inMusicMode = false
    @Published private(set) var finished = false
    @Published private(set) var currentDocID: UUID?
    @Published private(set) var currentTitle = "Readout"
    @Published private(set) var tapLog: [String] = []
    @Published private(set) var sleepEndsAt: Date?
    @Published private(set) var sleepAtParagraphEnd = false
    @Published var toast: Toast?
    @Published var settings: AppSettings {
        didSet {
            settings.save()
            settingsChanged(from: oldValue)
        }
    }

    // MARK: Private state

    private let library = LibraryStore.shared
    private let synth = AVSpeechSynthesizer()
    private var currentUtterance: AVSpeechUtterance?
    private var utteranceBase = 0
    private var wordOffset = 0
    /// Spoken-text offset → sentence offset, when punctuation is spelled out.
    private var spokenMap: [Int]?
    private var resumeAt: ReadingPosition?
    private var feedbackUtterance: AVSpeechUtterance?
    private var feedbackCompletion: (() -> Void)?
    private var gapWork: DispatchWorkItem?
    private var respeakWork: DispatchWorkItem?
    private var keepAlive: AVAudioPlayer?
    private var idleStop: DispatchWorkItem?
    /// Dictation: the phrase just read is done; the next one starts on the next play.
    private var awaitingNext = false
    private var resumeAfterInterruption = false

    private var tapCount = 0
    private var tapTimer: Timer?
    private var lastTapTime: Date?
    private var tapTask: UIBackgroundTaskIdentifier = .invalid

    private var sleepTimer: Timer?

    private static let currentDocKey = "readout.currentDoc"

    // MARK: Setup

    override init() {
        settings = AppSettings.load()
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
        setUpRemoteCommands()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleInterruption(_:)),
                       name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleRouteChange(_:)),
                       name: AVAudioSession.routeChangeNotification, object: nil)

        // Reopen whatever was being read last time.
        if let idString = UserDefaults.standard.string(forKey: Self.currentDocKey),
           let id = UUID(uuidString: idString),
           let doc = library.document(id) {
            open(doc)
        } else if let doc = library.sorted.first {
            open(doc)
        }
    }

    // MARK: Documents

    func open(_ doc: ReadoutDocument, autoplay: Bool = false) {
        if currentDocID != doc.id {
            if isPlaying { pause() }
            if inMusicMode { leaveMusic(pauseMusic: false) }
            currentDocID = doc.id
            awaitingNext = false
            currentTitle = doc.title
            paragraphs = parse(doc.text)
            position = clamped(doc.position)
            resumeAt = position
            finished = doc.finished
            UserDefaults.standard.set(doc.id.uuidString, forKey: Self.currentDocKey)
        }
        library.touch(doc.id)
        updateNowPlaying()
        if autoplay { play() }
    }

    /// Re-parse the current document (after editing it or changing how paragraphs split).
    func reloadCurrent() {
        guard let id = currentDocID, let doc = library.document(id) else { return }
        let wasPlaying = isPlaying
        if wasPlaying { pause() }
        awaitingNext = false
        currentTitle = doc.title
        let old = paragraphs
        paragraphs = parse(doc.text)
        // Same paragraphs, different pieces (dictation on/off): keep the place by character count.
        if old.count == paragraphs.count, old.indices.contains(position.paragraph) {
            let before = old[position.paragraph].prefix(position.sentence).reduce(0) { $0 + $1.count }
            var seen = 0
            position.sentence = paragraphs[position.paragraph].firstIndex { s in
                seen += s.count
                return seen > before
            } ?? 0
        }
        position = clamped(position)
        position.charOffset = 0
        resumeAt = nil
        if wasPlaying { play() } else { updateNowPlaying() }
    }

    private func parse(_ text: String) -> [[String]] {
        // In dictation mode, read about N words at a time (≈6 characters a word).
        TextParser.paragraphs(from: text, split: settings.split,
                              maxChunk: settings.dictation ? settings.dictationWords * 6 : TextParser.maxChunk)
    }

    func restartDocument(_ id: UUID) {
        if id == currentDocID {
            goTo(ReadingPosition(), announce: nil)
        } else if var doc = library.document(id) {
            doc.position = ReadingPosition()
            doc.progress = 0
            doc.finished = false
            library.update(doc)
        }
    }

    func deleteDocument(_ id: UUID) {
        if id == currentDocID {
            pause()
            currentDocID = nil
            paragraphs = []
            position = ReadingPosition()
            currentTitle = "Readout"
            UserDefaults.standard.removeObject(forKey: Self.currentDocKey)
            updateNowPlaying()
        }
        library.delete(id)
    }

    private func clamped(_ p: ReadingPosition) -> ReadingPosition {
        guard !paragraphs.isEmpty else { return ReadingPosition() }
        var r = p
        r.paragraph = min(max(0, r.paragraph), paragraphs.count - 1)
        r.sentence = min(max(0, r.sentence), paragraphs[r.paragraph].count - 1)
        return r
    }

    // MARK: Derived values

    var totalSentences: Int { paragraphs.reduce(0) { $0 + $1.count } }

    var flatIndex: Int {
        guard !paragraphs.isEmpty else { return 0 }
        return paragraphs.prefix(position.paragraph).reduce(0) { $0 + $1.count } + position.sentence
    }

    var progress: Double {
        let total = totalSentences
        guard total > 0 else { return 0 }
        return finished ? 1 : Double(flatIndex) / Double(total)
    }

    var statusLine: String {
        if inMusicMode { return "♫ " + settings.musicSource.label }
        guard !paragraphs.isEmpty else { return "Nothing loaded" }
        if finished { return "Finished" }
        return "Paragraph \(position.paragraph + 1)/\(paragraphs.count) · Sentence \(position.sentence + 1)/\(paragraphs[position.paragraph].count)"
    }

    private func positionAt(flat index: Int) -> ReadingPosition {
        var i = max(0, index)
        for (p, sentences) in paragraphs.enumerated() {
            if i < sentences.count { return ReadingPosition(paragraph: p, sentence: i) }
            i -= sentences.count
        }
        let last = paragraphs.count - 1
        return ReadingPosition(paragraph: last, sentence: paragraphs[last].count - 1)
    }

    private func sentence(at p: ReadingPosition) -> String? {
        guard p.paragraph < paragraphs.count, p.sentence < paragraphs[p.paragraph].count else { return nil }
        return paragraphs[p.paragraph][p.sentence]
    }

    // MARK: Playback

    func play() {
        guard !paragraphs.isEmpty else {
            flash("Add something to read first")
            return
        }
        if inMusicMode { leaveMusic(pauseMusic: true) }
        if awaitingNext {
            awaitingNext = false
            resumeAt = nil
            startSession()
            isPlaying = true
            return moveToNext()
        }
        if finished {
            position = ReadingPosition()
            finished = false
            resumeAt = nil
        }
        var from = 0
        if let r = resumeAt, r.paragraph == position.paragraph, r.sentence == position.sentence {
            from = r.charOffset
        }
        resumeAt = nil
        startSession()
        isPlaying = true
        speakCurrent(from: from)
    }

    func pause() {
        if isPlaying, currentUtterance != nil {
            position.charOffset = wordOffset
            resumeAt = position
        }
        stopSpeech()
        isPlaying = false
        // Keep the silent track going so the earbud buttons still reach Readout while paused; let go after 15 min.
        idleStop?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isPlaying else { return }
            self.keepAlive?.pause()
        }
        idleStop = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15 * 60, execute: work)
        persistPosition()
        updateNowPlaying()
    }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    private func speakCurrent(from offset: Int = 0) {
        gapWork?.cancel()
        gapWork = nil
        guard let current = sentence(at: position) else {
            finish()
            return
        }
        let ns = current as NSString
        let start = (offset > 0 && offset < ns.length - 1) ? offset : 0
        let text = ns.substring(from: start)
        let spoken = settings.speakPunctuation ? Punctuation.spokenForm(text) : nil
        let utterance = makeUtterance(spoken?.text ?? text)
        spokenMap = spoken?.map
        currentUtterance = utterance
        feedbackUtterance = nil
        feedbackCompletion = nil
        utteranceBase = start
        wordOffset = start
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        synth.speak(utterance)
        persistPosition()
        updateNowPlaying()
    }

    private func advance() {
        guard !paragraphs.isEmpty else { return }
        guard settings.dictation else { return moveToNext() }
        // Dictation: stay on the phrase just read while it's written down, so "restart" repeats it.
        position.charOffset = 0
        awaitingNext = true
        if settings.waitForTap { return pause() }
        let words = (sentence(at: position) ?? "").split(whereSeparator: \.isWhitespace).count
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isPlaying, !self.inMusicMode, self.awaitingNext else { return }
            self.awaitingNext = false
            self.moveToNext()
        }
        gapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(words) * settings.secondsPerWord, execute: work)
    }

    private func moveToNext() {
        position.charOffset = 0
        if position.sentence + 1 < paragraphs[position.paragraph].count {
            position.sentence += 1
            speakCurrent()
        } else if position.paragraph + 1 < paragraphs.count {
            position.paragraph += 1
            position.sentence = 0
            if sleepAtParagraphEnd {
                sleepAtParagraphEnd = false
                pause()
                flash("Sleep timer: paused")
                return
            }
            speakAfter(settings.paragraphPause)
        } else {
            finish()
        }
    }

    /// Speaks the current sentence after a silent gap (cancelled by pause/navigation via gapWork).
    private func speakAfter(_ delay: Double) {
        guard delay > 0 else { return speakCurrent() }
        persistPosition()
        updateNowPlaying()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isPlaying, !self.inMusicMode else { return }
            self.speakCurrent()
        }
        gapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func finish() {
        stopSpeech()
        isPlaying = false
        finished = true
        keepAlive?.pause()
        persistPosition()
        updateNowPlaying()
        flash("Finished")
    }

    private func stopSpeech() {
        gapWork?.cancel()
        gapWork = nil
        respeakWork?.cancel()
        currentUtterance = nil
        feedbackUtterance = nil
        feedbackCompletion = nil
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
    }

    /// Short spoken confirmation, then continue with `then`.
    private func say(_ text: String, then: (() -> Void)? = nil) {
        stopSpeech()
        let u = makeUtterance(text)
        u.rate = max(u.rate, AVSpeechUtteranceDefaultSpeechRate * 1.1)
        feedbackUtterance = u
        feedbackCompletion = then
        synth.speak(u)
    }

    func testVoice() {
        if isPlaying { pause() }
        startSession()
        say("This is how I sound. Tap your earbud to try the controls.")
    }

    private func makeUtterance(_ text: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        if !settings.voiceID.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: settings.voiceID) {
            u.voice = voice
        } else {
            u.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        }
        u.rate = Self.avRate(for: settings.speed)
        u.pitchMultiplier = Float(settings.pitch)
        u.volume = Float(settings.volume)
        return u
    }

    /// Maps a friendly speed (0.1×–3×) onto AVSpeechUtterance's 0…1 scale.
    /// 1× is 0.30, slower than iOS's default 0.5, which felt too fast for listening.
    static func avRate(for speed: Double) -> Float {
        let oneX = 0.30
        let minRate = Double(AVSpeechUtteranceMinimumSpeechRate)
        let maxRate = Double(AVSpeechUtteranceMaximumSpeechRate)
        let r: Double
        if speed <= 1 {
            r = oneX * speed                                  // 0.1× → 0.03, 0.5× → 0.15, 1× → 0.30
        } else {
            r = oneX + (maxRate - oneX) * (speed - 1) / 2     // 2× → 0.65, 3× → 1.0
        }
        return Float(min(maxRate, max(minRate, r)))
    }

    func setSpeed(_ value: Double) {
        settings.speed = (min(3, max(0.1, value)) * 20).rounded() / 20
    }

    // MARK: Navigation

    func goTo(_ target: ReadingPosition, announce: String?) {
        guard !paragraphs.isEmpty else { return }
        awaitingNext = false
        if inMusicMode { leaveMusic(pauseMusic: true) }
        position = clamped(target)
        position.charOffset = 0
        finished = false
        resumeAt = nil
        persistPosition()
        if isPlaying || settings.navStartsPlayback {
            if !isPlaying {
                startSession()
                isPlaying = true
            }
            if let announce, settings.spokenFeedback {
                say(announce) { [weak self] in self?.speakCurrent() }
            } else {
                speakCurrent()
            }
        } else {
            updateNowPlaying()
        }
    }

    /// Tapped a sentence on screen: always start reading there.
    func jump(paragraph: Int, sentence: Int) {
        guard !paragraphs.isEmpty else { return }
        awaitingNext = false
        if inMusicMode { leaveMusic(pauseMusic: true) }
        position = clamped(ReadingPosition(paragraph: paragraph, sentence: sentence))
        finished = false
        resumeAt = nil
        startSession()
        isPlaying = true
        speakCurrent()
    }

    func rewind() {
        goTo(positionAt(flat: flatIndex - settings.rewindCount), announce: "Back \(settings.rewindCount)")
    }

    func skipForward() {
        guard !paragraphs.isEmpty else { return }
        if flatIndex + 1 >= totalSentences {
            flash("Already at the end")
            return
        }
        goTo(positionAt(flat: flatIndex + settings.skipCount), announce: "Forward \(settings.skipCount)")
    }

    func restartParagraph() {
        goTo(ReadingPosition(paragraph: position.paragraph, sentence: 0), announce: "Restart paragraph")
    }

    func nextParagraph() {
        guard position.paragraph + 1 < paragraphs.count else {
            flash("Already on the last paragraph")
            if settings.spokenFeedback { say("Last paragraph") { [weak self] in self?.resumeIfPlaying() } }
            return
        }
        goTo(ReadingPosition(paragraph: position.paragraph + 1, sentence: 0), announce: "Next paragraph")
    }

    func previousParagraph() {
        let p = position.sentence == 0 ? max(0, position.paragraph - 1) : position.paragraph
        goTo(ReadingPosition(paragraph: p, sentence: 0), announce: "Previous paragraph")
    }

    private func resumeIfPlaying() {
        if isPlaying { speakCurrent(from: wordOffset) }
    }

    // MARK: Music hand-off

    func startMusic() {
        if isPlaying, currentUtterance != nil {
            position.charOffset = wordOffset
            resumeAt = position
        }
        stopSpeech()
        isPlaying = false
        keepAlive?.stop()
        persistPosition()
        inMusicMode = true
        updateNowPlaying()
        // Release the audio session so the music app can take over.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        switch settings.musicSource {
        case .appleMusic:
            MusicHandoff.playAppleMusic(playlistID: settings.appleMusicPlaylistID, shuffle: settings.shuffleMusic)
            flash("♫ Apple Music")
        case .spotify:
            MusicHandoff.resumeSpotify()
            flash("♫ Spotify")
        }
    }

    private func leaveMusic(pauseMusic: Bool) {
        inMusicMode = false
        if pauseMusic, settings.musicSource == .appleMusic {
            MPMusicPlayerController.systemMusicPlayer.pause()
        }
        updateNowPlaying()
    }

    // MARK: Sleep timer

    func setSleep(_ option: SleepOption) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepEndsAt = nil
        sleepAtParagraphEnd = false
        switch option {
        case .off:
            flash("Sleep timer off")
        case .endOfParagraph:
            sleepAtParagraphEnd = true
            flash("Stopping at the end of this paragraph")
        case .minutes(let m):
            let seconds = Double(m) * 60
            sleepEndsAt = Date().addingTimeInterval(seconds)
            sleepTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                self?.sleepFired()
            }
            flash("Sleep in \(m) min")
        }
    }

    private func sleepFired() {
        sleepEndsAt = nil
        sleepTimer = nil
        if inMusicMode, settings.musicSource == .appleMusic {
            MPMusicPlayerController.systemMusicPlayer.pause()
        }
        if isPlaying { pause() }
    }

    // MARK: Earbud taps

    enum ButtonKind: String {
        case toggle, play, pause, next, previous
    }

    func label(for action: TapAction) -> String {
        switch action {
        case .toggle: return "Play / pause"
        case .rewind: return "Rewind \(settings.rewindCount) sentence\(settings.rewindCount == 1 ? "" : "s")"
        case .skipForward: return "Skip forward \(settings.skipCount) sentence\(settings.skipCount == 1 ? "" : "s")"
        case .restartParagraph: return "Restart paragraph"
        case .nextParagraph: return "Next paragraph"
        case .previousParagraph: return "Previous paragraph"
        case .music: return "Play music"
        case .faster: return "Faster"
        case .slower: return "Slower"
        case .nextSentence: return "Next sentence"
        case .restartSentence: return "Repeat sentence"
        case .previousSentence: return "Previous sentence"
        case .none: return "Do nothing"
        }
    }

    func button(_ kind: ButtonKind) {
        let weight: Int
        switch (settings.tapMode, kind) {
        case (.firmware, .next): weight = 2
        case (.firmware, .previous): weight = 3
        default: weight = 1
        }
        let now = Date()
        var line = "\(kind.rawValue) +\(weight)"
        if let last = lastTapTime { line += "  (\(Int(now.timeIntervalSince(last) * 1000)) ms after previous)" }
        log(line)
        lastTapTime = now
        tapCount += weight
        // Dictation: hold the writing gap while taps are counted, so "repeat" means the phrase just heard.
        if awaitingNext && isPlaying {
            gapWork?.cancel()
            gapWork = nil
        }

        // Stay awake for the counting window even if we're paused in the background.
        if tapTask == .invalid {
            var task = UIBackgroundTaskIdentifier.invalid
            MainActor.assumeIsolated {
                task = UIApplication.shared.beginBackgroundTask(withName: "Readout taps") { [weak self] in
                    DispatchQueue.main.async { self?.endTapTask() }
                }
            }
            tapTask = task
        }
        tapTimer?.invalidate()
        tapTimer = Timer.scheduledTimer(withTimeInterval: tapWait(), repeats: false) { [weak self] _ in
            guard let self else { return }
            let n = self.tapCount
            self.tapCount = 0
            self.lastTapTime = nil
            self.dispatch(taps: n)
            // The taps didn't navigate or pause (e.g. "faster"): carry on to the next phrase.
            if self.isPlaying, self.awaitingNext, self.currentUtterance == nil, self.gapWork == nil {
                self.awaitingNext = false
                self.moveToNext()
            }
            self.endTapTask()
        }
    }

    /// How long to wait for more taps: no longer than could change the result.
    private func tapWait() -> Double {
        let canGrow = stride(from: tapCount + 1, through: 6, by: 1).contains { (activeTapMap[$0] ?? .none) != .none }
        guard canGrow else { return 0 }
        // Beats/AirPods send at most 3 presses per group, so 4–6 always start with a group of 3:
        // after 1 or 2, only a slow press split by the buds (2 + 1) can still follow.
        if settings.tapMode == .firmware && tapCount < 3 { return min(settings.tapWindow, 0.6) }
        return settings.tapWindow
    }

    private func endTapTask() {
        if tapTask != .invalid {
            let task = tapTask
            tapTask = .invalid
            MainActor.assumeIsolated { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    private var activeTapMap: [Int: TapAction] { settings.dictation ? settings.dictationTapMap : settings.tapMap }

    func dispatch(taps raw: Int) {
        let n = max(1, min(6, raw))
        let action = activeTapMap[n] ?? TapAction.none
        log("→ \(n) tap\(n == 1 ? "" : "s"): \(label(for: action))")
        flash(String(repeating: "●", count: n) + "  " + label(for: action))
        run(action)
    }

    func run(_ action: TapAction) {
        switch action {
        case .toggle: toggle()
        case .rewind: rewind()
        case .skipForward: skipForward()
        case .restartParagraph: restartParagraph()
        case .nextParagraph: nextParagraph()
        case .previousParagraph: previousParagraph()
        case .music: startMusic()
        case .faster: setSpeed(settings.speed + 0.25)
        case .slower: setSpeed(settings.speed - 0.25)
        case .nextSentence:
            if flatIndex + 1 >= totalSentences { flash("Already at the end") }
            else { goTo(positionAt(flat: flatIndex + 1), announce: "Next") }
        case .restartSentence: goTo(position, announce: "Again")
        case .previousSentence: goTo(positionAt(flat: flatIndex - 1), announce: "Back")
        case .none: break
        }
    }

    func clearTapLog() { tapLog = [] }

    private func log(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        tapLog.insert("\(f.string(from: Date()))  \(line)", at: 0)
        if tapLog.count > 60 { tapLog.removeLast(tapLog.count - 60) }
    }

    func flash(_ text: String) { toast = Toast(text: text) }

    // MARK: Audio session & lock screen

    private func startSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
        } catch {
            log("audio session error: \(error.localizedDescription)")
        }
        startKeepAlive()
    }

    /// A practically silent looping track. It keeps Readout running in the
    /// background between sentences and keeps it as the app the earbud buttons talk to.
    private func startKeepAlive() {
        if keepAlive == nil {
            keepAlive = try? AVAudioPlayer(data: Self.quietWAV())
            keepAlive?.numberOfLoops = -1
            keepAlive?.volume = 0.01
            keepAlive?.prepareToPlay()
        }
        keepAlive?.play()
    }

    private static func quietWAV(seconds: Int = 4, sampleRate: Int = 8000) -> Data {
        let n = seconds * sampleRate
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2))
        d.append(contentsOf: Array("WAVE".utf8)); d.append(contentsOf: Array("fmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2))
        for _ in 0..<n { u16(UInt16(bitPattern: Int16.random(in: -1...1))) }
        return d
    }

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        let map: [(MPRemoteCommand, ButtonKind)] = [
            (c.togglePlayPauseCommand, .toggle),
            (c.playCommand, .play),
            (c.pauseCommand, .pause),
            (c.nextTrackCommand, .next),
            (c.previousTrackCommand, .previous),
        ]
        for (command, kind) in map {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                DispatchQueue.main.async { self?.button(kind) }
                return .success
            }
        }
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
        c.changePlaybackPositionCommand.isEnabled = false
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = paragraphs.isEmpty
            ? "Readout"
            : "Paragraph \(position.paragraph + 1) of \(paragraphs.count)"
        info[MPMediaItemPropertyArtist] = currentTitle
        info[MPMediaItemPropertyAlbumTitle] = "Readout"
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func persistPosition() {
        guard let id = currentDocID else { return }
        library.updatePosition(id, position: position, progress: progress, finished: finished)
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        DispatchQueue.main.async {
            switch type {
            case .began:
                if self.isPlaying {
                    self.resumeAfterInterruption = true
                    self.pause()
                }
            case .ended:
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                if self.resumeAfterInterruption, options.contains(.shouldResume), !self.inMusicMode {
                    self.play()
                }
                self.resumeAfterInterruption = false
            @unknown default:
                break
            }
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        // Earbuds taken out / disconnected: pause like a music app would.
        DispatchQueue.main.async {
            if self.isPlaying { self.pause() }
        }
    }

    // MARK: Settings changes

    private func settingsChanged(from old: AppSettings) {
        if old.split != settings.split || old.dictation != settings.dictation
            || old.dictationWords != settings.dictationWords { reloadCurrent() }
        if old.speed != settings.speed || old.pitch != settings.pitch
            || old.volume != settings.volume || old.voiceID != settings.voiceID
            || old.speakPunctuation != settings.speakPunctuation {
            // Re-speak the current sentence from the current word so the change is heard right away.
            respeakWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isPlaying, self.currentUtterance != nil else { return }
                self.speakCurrent(from: self.wordOffset)
            }
            respeakWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }
}

// MARK: - AVSpeechSynthesizerDelegate

extension Player: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           willSpeakRangeOfSpeechString characterRange: NSRange,
                           utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            if utterance === self.currentUtterance {
                let loc = self.spokenMap.map { $0[min(characterRange.location, $0.count - 1)] } ?? characterRange.location
                self.wordOffset = self.utteranceBase + loc
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            if utterance === self.feedbackUtterance {
                let next = self.feedbackCompletion
                self.feedbackUtterance = nil
                self.feedbackCompletion = nil
                next?()
            } else if utterance === self.currentUtterance {
                self.currentUtterance = nil
                if self.isPlaying, !self.inMusicMode { self.advance() }
            }
        }
    }
}
