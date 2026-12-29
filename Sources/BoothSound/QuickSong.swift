import Foundation

/// One take of a quick song. `recording` is the file as the mic heard it, which Booth never changes. The take that goes into
/// the mix is a copy lined up with the beat: `lag` seconds earlier (measured while recording), then moved later by `nudge`
/// (the singer's own correction).
public struct QuickTake: Codable, Equatable, Sendable, Identifiable {
    public var number: Int
    public var recording: String
    public var seconds: Double
    public var lag: Double
    public var nudge: Double
    public var id: Int { number }

    public init(number: Int, recording: String, seconds: Double, lag: Double, nudge: Double) {
        self.number = number; self.recording = recording; self.seconds = seconds; self.lag = lag; self.nudge = nudge
    }
}

/// Quick Vocal: a beat, takes sung over it, one vocal sound and a mastered song. No band and no music program.
public struct QuickSong: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var title: String
    /// The song's folder, inside the library.
    public var folderName: String
    public var created = Date()
    /// The beat as the singer picked it, for the screen.
    public var beatName: String
    public var beatSeconds: Double
    /// The tempo the echoes follow.
    public var bpm: Double = 100
    /// "A minor" when the beat has a clear key.
    public var beatKey: String?
    public var takes: [QuickTake] = []
    public var chosenTake: Int?
    public var sound: QuickSound = QuickSound.quickPresets[0]
    /// Turn down the room's noise under the voice.
    public var cleanRoom = false
    /// The voice against the beat, in dB: more than 0 is more voice.
    public var balanceDb = 0.0
    public var masterStyle = "gentle"

    public init(title: String, folderName: String, beatName: String, beatSeconds: Double) {
        self.title = title; self.folderName = folderName; self.beatName = beatName; self.beatSeconds = beatSeconds
    }

    public var currentTake: QuickTake? {
        if let n = chosenTake, let t = takes.first(where: { $0.number == n }) { return t }
        return takes.last
    }

    /// How loud the beat sits under a new vocal. Finished beats come at full level, so they go down to leave room for the voice.
    public static let beatDb = -6.0
    /// The most the singer can move the voice up or down against the beat, in dB.
    public static let balanceRange = 12.0
    var beatLevelDb: Double { Self.beatDb - max(-Self.balanceRange, min(Self.balanceRange, balanceDb)) }

    /// "Night Drive (type beat).mp3" says what the file is, not what the song is called.
    public static func title(fromFile name: String) -> String {
        var t = name.replacingOccurrences(of: #"\.[A-Za-z0-9]{1,5}$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[\s_-]*\(?type[\s_-]*beat\)?"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-()[]")))
        return t.isEmpty ? "Quick song" : t
    }
}
