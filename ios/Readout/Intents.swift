import AppIntents

/// "Hey Siri, resume reading in Readout": the way back to reading after
/// 5 taps handed your earbuds over to the music app.
struct ResumeReadingIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Resume reading"
    static var description = IntentDescription("Continue reading aloud where you left off.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Player.shared.play()
        return .result()
    }
}

struct PauseReadingIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Pause reading"
    static var description = IntentDescription("Pause Readout.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Player.shared.pause()
        return .result()
    }
}

struct ReadoutShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeReadingIntent(),
            phrases: [
                "Resume reading in \(.applicationName)",
                "Continue reading in \(.applicationName)",
                "Resume \(.applicationName)",
            ],
            shortTitle: "Resume reading",
            systemImageName: "play.fill")
        AppShortcut(
            intent: PauseReadingIntent(),
            phrases: ["Pause \(.applicationName)"],
            shortTitle: "Pause reading",
            systemImageName: "pause.fill")
    }
}
