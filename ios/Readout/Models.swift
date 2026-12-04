import Foundation

/// Where the reader is inside a document. `charOffset` is a UTF-16 offset into the
/// current sentence, used to resume mid-sentence after a pause.
struct ReadingPosition: Codable, Equatable {
    var paragraph = 0
    var sentence = 0
    var charOffset = 0
}

struct ReadoutDocument: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var text: String
    var sourceURL: URL?
    var position = ReadingPosition()
    var progress: Double = 0
    var finished = false
    var created = Date()
    var lastOpened = Date()

    static func makeTitle(from text: String) -> String {
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? "Untitled"
        return firstLine.count > 60 ? String(firstLine.prefix(57)) + "…" : firstLine
    }
}

enum TapAction: String, Codable, CaseIterable, Identifiable {
    case toggle, rewind, skipForward, restartParagraph, nextParagraph, previousParagraph, music, faster, slower, none
    case nextSentence, restartSentence, previousSentence
    var id: String { rawValue }
}

enum TapMode: String, Codable, CaseIterable, Identifiable {
    /// Beats / AirPods: the buds turn 2 taps into "next track" and 3 taps into "previous track".
    case firmware
    /// Every button event counts as a single tap.
    case each
    var id: String { rawValue }
    var label: String {
        switch self {
        case .firmware: return "Beats / AirPods style"
        case .each: return "One event per tap"
        }
    }
}

enum ParagraphSplit: String, Codable, CaseIterable, Identifiable {
    case blankLines, everyLine
    var id: String { rawValue }
    var label: String { self == .blankLines ? "Blank lines" : "Every new line" }
}

enum MusicSource: String, Codable, CaseIterable, Identifiable {
    case appleMusic, spotify
    var id: String { rawValue }
    var label: String { self == .appleMusic ? "Apple Music" : "Spotify" }
}

struct AppSettings: Codable, Equatable {
    var speed = 1.0
    var pitch = 1.0
    var volume = 1.0
    var voiceID = ""
    var paragraphPause = 0.6
    var dictation = false
    var dictationWords = 5
    var secondsPerWord = 1.0
    var waitForTap = false
    var dictationTapMap: [Int: TapAction] = [
        1: .toggle, 2: .nextSentence, 3: .restartSentence, 4: .previousSentence, 5: .restartParagraph, 6: .music,
    ]
    var speakPunctuation = false
    var textSize = 19.0

    var rewindCount = 2
    var skipCount = 2
    var tapWindow = 0.9
    var tapMode = TapMode.firmware
    var spokenFeedback = false
    var navStartsPlayback = true
    var tapMap: [Int: TapAction] = [
        1: .toggle, 2: .rewind, 3: .restartParagraph, 4: .nextParagraph, 5: .music, 6: .skipForward,
    ]

    var split = ParagraphSplit.blankLines
    var followAlong = true

    var musicSource = MusicSource.spotify
    var appleMusicPlaylistID: String?
    var appleMusicPlaylistName: String?
    var shuffleMusic = false

    private static let key = "readout.settings"

    /// Loads saved settings on top of the defaults, so settings added in later
    /// versions get their default value instead of wiping the saved ones.
    static func load() -> AppSettings {
        guard
            let saved = UserDefaults.standard.data(forKey: key),
            let savedDict = try? JSONSerialization.jsonObject(with: saved) as? [String: Any],
            let defaults = try? JSONEncoder().encode(AppSettings()),
            var merged = try? JSONSerialization.jsonObject(with: defaults) as? [String: Any]
        else { return AppSettings() }
        for (k, v) in savedDict { merged[k] = v }
        guard
            let data = try? JSONSerialization.data(withJSONObject: merged),
            let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

enum SleepOption: Equatable {
    case off
    case minutes(Int)
    case endOfParagraph
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
}
