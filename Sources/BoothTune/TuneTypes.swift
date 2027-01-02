import Foundation

/// A key for tuning: the home note (0 = C) and major or minor.
public struct TuneKey: Codable, Hashable, Sendable {
    public var root: Int
    public var minor: Bool
    public init(root: Int, minor: Bool) { self.root = ((root % 12) + 12) % 12; self.minor = minor }
    public static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    public var longName: String { Self.names[root] + (minor ? " minor" : " major") }
}

/// The notes a voice may land on, as steps up from the home note. Thaats are named beside the scale they match.
public struct VoiceScale: Hashable, Sendable {
    public var name: String
    public var steps: [Int]

    public static let all: [VoiceScale] = [
        VoiceScale(name: "Major", steps: [0, 2, 4, 5, 7, 9, 11]),
        VoiceScale(name: "Minor", steps: [0, 2, 3, 5, 7, 8, 10]),
        VoiceScale(name: "Harmonic minor", steps: [0, 2, 3, 5, 7, 8, 11]),
        VoiceScale(name: "Major pentatonic", steps: [0, 2, 4, 7, 9]),
        VoiceScale(name: "Minor pentatonic", steps: [0, 3, 5, 7, 10]),
        VoiceScale(name: "Blues", steps: [0, 3, 5, 6, 7, 10]),
        VoiceScale(name: "Dorian (Kafi)", steps: [0, 2, 3, 5, 7, 9, 10]),
        VoiceScale(name: "Mixolydian (Khamaj)", steps: [0, 2, 4, 5, 7, 9, 10]),
        VoiceScale(name: "Phrygian (Bhairavi)", steps: [0, 1, 3, 5, 7, 8, 10]),
        VoiceScale(name: "Lydian (Kalyan)", steps: [0, 2, 4, 6, 7, 9, 11]),
        VoiceScale(name: "Bhairav", steps: [0, 1, 4, 5, 7, 8, 11]),
        VoiceScale(name: "Every note", steps: Array(0..<12)),
    ]

    /// The twelve notes from C, on or off, with this scale starting at `root`.
    public func from(_ root: Int) -> [Bool] { (0..<12).map { steps.contains((($0 - root) % 12 + 12) % 12) } }
    /// For harmonies, which need to know if the third is a minor one.
    public var isMinor: Bool { steps.contains(3) && !steps.contains(4) }
    public static func of(_ key: TuneKey) -> VoiceScale { all[key.minor ? 1 : 0] }
    /// The scale these notes make on `root`. Nil for a choice of the singer's own.
    public static func find(_ root: Int, _ notes: [Bool]) -> VoiceScale? { all.first { $0.from(root) == notes } }
}

/// The backing voices Booth makes from the singer's own take.
public enum HarmonyStyle: String, Codable, CaseIterable, Sendable {
    case none, double, high, low, both
    public var title: String {
        switch self {
        case .none: return "None"
        case .double: return "Double me"
        case .high: return "Above"
        case .low: return "Below"
        case .both: return "Above + below"
        }
    }
}

/// What the singer decided about one note: another note to put it on, or to leave it as it was sung.
public struct NoteFix: Codable, Hashable, Sendable {
    public var note: Int?
    public var asSung = false
    public init(note: Int? = nil, asSung: Bool = false) { self.note = note; self.asSung = asSung }
}

/// How "Tune a vocal" corrects a recording. The three looks set the first four; the singer can move each one.
public struct TuneSettings: Codable, Hashable, Sendable {
    public var key = TuneKey(root: 0, minor: false)
    /// The notes the voice may land on, twelve from C. Nil is the key's own scale.
    public var notes: [Bool]?
    /// How long the voice takes to reach the right note, in ms: 0 snaps (robotic), 100 and more moves whole notes only.
    public var speedMs = 100.0
    /// How much of the way to the right note, 0 to 1.
    public var amount = 0.85
    /// How much of the singer's vibrato stays, 0 to 1. Only a fast speed takes any away.
    public var vibrato = 1.0
    /// Every note goes to one of the chosen notes. Off, a note held clearly outside them is taken as meant.
    public var strict = false
    /// What A is, in Hz.
    public var a4 = 440.0
    /// Turn down room noise first.
    public var clean = false
    public var harmony: HarmonyStyle = .none
    public var harmonyLevel = 0.5
    /// The name of one of QuickSound.quickPresets to put on afterwards. Nil leaves the voice dry.
    public var finish: String?
    /// Notes changed by hand, by the frame they start at.
    public var fixes: [Int: NoteFix] = [:]

    public static let maxSpeedMs = 200.0, minA4 = 415.0, maxA4 = 466.0

    public init(key: TuneKey = TuneKey(root: 0, minor: false), notes: [Bool]? = nil) { self.key = key; self.notes = notes }

    /// The twelve notes the voice may land on.
    public var allowed: [Bool] { notes?.count == 12 && notes!.contains(true) ? notes! : VoiceScale.of(key).from(key.root) }

    /// How far the harmonies sit below the lead, in dB.
    public var harmonyDb: Double { -18 + 14 * min(max(harmonyLevel, 0), 1) }

    /// Everything that decides how the result sounds, to name a finished file with.
    public var soundKey: String {
        let n = notes.map { $0.map { $0 ? "1" : "0" }.joined() } ?? ""
        let f = fixes.keys.sorted().map { "\($0):\(fixes[$0]!.note.map(String.init) ?? ""):\(fixes[$0]!.asSung)" }.joined(separator: ",")
        return [String(key.root), String(key.minor), n, String(format: "%.0f|%.2f|%.2f|%.1f|%.2f", speedMs, amount, vibrato, a4, harmonyLevel),
                String(strict), String(clean), harmony.rawValue, finish ?? "", f].joined(separator: "|")
    }
}

/// A starting point for the sliders.
public struct TuneLook: Hashable, Sendable, Identifiable {
    public var name: String
    public var about: String
    public var speedMs: Double
    public var amount: Double
    public var vibrato: Double
    public var strict: Bool
    public var id: String { name }

    public static let all: [TuneLook] = [
        TuneLook(name: "Natural", about: "Fixes the notes that drifted. Your slides and vibrato stay.", speedMs: 100, amount: 0.85, vibrato: 1, strict: false),
        TuneLook(name: "Modern pop", about: "Every note lands, tight and polished, with your vibrato kept.", speedMs: 30, amount: 1, vibrato: 0.7, strict: true),
        TuneLook(name: "Robot", about: "Notes snap like steps. The famous hard-tuned effect.", speedMs: 0, amount: 1, vibrato: 0, strict: true),
    ]

    public func on(_ s: TuneSettings) -> TuneSettings {
        var t = s
        t.speedMs = speedMs; t.amount = amount; t.vibrato = vibrato; t.strict = strict
        return t
    }
    public func matches(_ s: TuneSettings) -> Bool {
        abs(s.speedMs - speedMs) < 0.5 && abs(s.amount - amount) < 0.005 && abs(s.vibrato - vibrato) < 0.005 && s.strict == strict
    }
}

/// One sung note: where it is (frames), the pitch it sits at, and the note Booth takes it to be.
public struct SungNote: Hashable, Sendable {
    public var from: Int
    public var to: Int
    public var centre: Double
    public var target: Int
    public var steady: Double
    public var start: Double { Double(from) * PitchTrack.frameSeconds }
    public var end: Double { Double(to) * PitchTrack.frameSeconds }
    public var seconds: Double { end - start }

    public static func name(_ midi: Int) -> String { TuneKey.names[((midi % 12) + 12) % 12] + String(Int((Double(midi) / 12).rounded(.down)) - 1) }
}

/// What the notes may be: a key's scale, or twelve notes picked by hand. With `strict`, every note goes to one of them.
public struct TuneContext: Sendable {
    public var key: TuneKey
    public var allowed: [Bool]?
    public var strict: Bool
    public init(key: TuneKey, allowed: [Bool]? = nil, strict: Bool = false) { self.key = key; self.allowed = allowed; self.strict = strict }

    static let major = [0, 2, 4, 5, 7, 9, 11], minorSteps = [0, 2, 3, 5, 7, 8, 10]
    static func pc(_ n: Int) -> Int { ((n % 12) + 12) % 12 }
    public func inScale(_ note: Int) -> Bool {
        if let a = allowed { return a[Self.pc(note)] }
        return (key.minor ? Self.minorSteps : Self.major).contains(Self.pc(note - key.root))
    }
}

/// A backing voice: the singer's own take, moved. Pan is -1 (left) to 1 (right).
public struct HarmonyVoice: Sendable {
    public var samples: [Float]
    public var pan: Double
}
