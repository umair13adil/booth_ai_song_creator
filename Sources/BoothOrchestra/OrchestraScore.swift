import Foundation

// Realtime Orchestra: a band of small AI agents, one per instrument, led by a Maestro.
//
// The agents never make sound. Each writes its next phrase (a few bars of rhythm and scale degrees) a phrase or two
// ahead onto a shared score board; OrchestraBand turns the board into sound on the audio clock. So a slow model
// makes the band repeat itself, never stop. This file holds the score: instruments, the Maestro's brief and plan,
// and the phrase format the agents write. Same rules as windows/src/Booth.Core/Orchestra/OrchestraScore.cs.

/// A key: pitch class of the tonic (0 = C) and major or minor. Its own type, so this module needs nothing from the app.
public struct OrchestraKey: Hashable, Codable, Sendable {
    public var root: Int
    public var minor: Bool
    public init(root: Int, minor: Bool) { self.root = ((root % 12) + 12) % 12; self.minor = minor }

    public static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    public var name: String { Self.names[root] + (minor ? "m" : "") }
    public var longName: String { Self.names[root] + (minor ? " minor" : " major") }
    public static var all: [OrchestraKey] { (0..<12).flatMap { [OrchestraKey(root: $0, minor: true), OrchestraKey(root: $0, minor: false)] } }

    /// The key's scale, as semitones above the tonic.
    public var scale: [Int] { minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11] }
}

/// The players. The first five were the original band; the rest complete the orchestra. New players go at the end,
/// because saved numbers (meters, envelopes, MIDI channels) follow this order.
public enum Instrument: Int, CaseIterable, Hashable, Codable, Sendable {
    case strings, brass, percussion, synth, piano, lowStrings, horns, woodwinds, timpani, harp, choir

    /// The order the stage shows them in, roughly where they sit: winds and brass at the back, strings in front.
    public static let stage: [Instrument] = [.woodwinds, .horns, .brass, .timpani, .percussion, .choir, .strings, .lowStrings, .harp, .piano, .synth]

    public var title: String {
        switch self {
        case .strings: return "Strings"
        case .brass: return "Low brass"
        case .percussion: return "Percussion"
        case .synth: return "Hybrid synth"
        case .lowStrings: return "Cellos and basses"
        case .horns: return "French horns"
        case .woodwinds: return "Woodwinds"
        case .timpani: return "Timpani"
        case .harp: return "Harp"
        case .choir: return "Choir"
        case .piano: return "Piano"
        }
    }

    /// Drums read their degrees as strokes, not notes.
    public var isDrums: Bool { self == .percussion }

    /// Lower-case id, as the agents and the JSON schemas spell it.
    public var id: String {
        switch self {
        case .lowStrings: return "lowstrings"
        default: return String(describing: self).lowercased()
        }
    }

    public static func parse(_ id: String?) -> Instrument? {
        guard let t = id?.trimmingCharacters(in: .whitespaces).lowercased(), !t.isEmpty else { return nil }
        return allCases.first { $0.id == t }
    }

    /// What the instrument does in a cinematic hybrid score, for its agent and the stage.
    public var job: String {
        switch self {
        case .strings: return "the driving ostinato: repeated 8th or 16th notes on chord tones, low strings, short and tight"
        case .brass: return "the big low brass: states the main motif in long notes and swells into the climaxes"
        case .percussion: return "taiko-style drums, toms and cymbal swells: the rhythm spine, fills at the end of a section"
        case .synth: return "the hybrid synth: a pulsing bass under everything, and a huge low hit at the start of big sections"
        case .lowStrings: return "cellos and basses: the foundation, long bowed roots and fifths, and a driving low 8th-note pulse when the energy is high"
        case .horns: return "French horns: warm, noble held chords and counter-lines, and the motif in unison at the heroic moments"
        case .woodwinds: return "flutes and clarinets: light flowing figures and arpeggios high above the strings, short answers to the motif"
        case .timpani: return "timpani: rolls and hits on the root and the fifth, a roll into each big section, silent when the music is quiet"
        case .harp: return "the harp: rising arpeggios through the chord, a sweep into a new section, gentle colour when the band is soft"
        case .choir: return "the choir: long sung chords that swell in the big moments, and the motif in slow notes at the climax"
        case .piano: return "the exposed piano: quiet, simple statements of the motif when the band is soft"
        }
    }

    /// MIDI range the instrument plays in; the checker keeps every note inside it.
    public var range: (low: Int, high: Int) {
        switch self {
        case .strings: return (36, 72)
        case .brass: return (34, 67)
        case .synth: return (24, 52)
        case .piano: return (48, 88)
        case .lowStrings: return (28, 57)
        case .horns: return (41, 72)
        case .woodwinds: return (60, 93)
        case .timpani: return (38, 55)
        case .harp: return (36, 91)
        case .choir: return (48, 79)
        case .percussion: return (0, 127)
        }
    }

    /// The octave a phrase starts from when the agent doesn't say (C2 = octave 2 = MIDI 36).
    public var homeOctave: Int {
        switch self {
        case .strings: return 3
        case .brass: return 2
        case .synth: return 1
        case .piano: return 4
        case .horns: return 3
        case .woodwinds: return 5
        case .harp: return 3
        case .choir: return 4
        default: return 2
        }
    }

    /// Most hits a bar may hold at full energy (16 steps a bar).
    public var maxHits: Int {
        switch self {
        case .strings: return 16
        case .brass: return 6
        case .percussion: return 12
        case .synth: return 16
        case .lowStrings: return 8
        case .horns: return 6
        case .woodwinds: return 12
        case .timpani: return 16
        case .harp: return 16
        case .choir: return 4
        case .piano: return 8
        }
    }

    /// General MIDI program, for the MIDI export.
    public var program: Int {
        switch self {
        case .strings: return 48
        case .brass: return 57
        case .synth: return 38
        case .piano: return 0
        case .lowStrings: return 42
        case .horns: return 60
        case .woodwinds: return 73
        case .timpani: return 47
        case .harp: return 46
        case .choir: return 52
        case .percussion: return 116
        }
    }
}

/// Percussion reads a phrase's degrees as drums, not notes.
public enum Drums {
    public static let taikoLow = 1, taikoHigh = 2, toms = 3, hit = 4, swell = 5

    public static func midi(_ degree: Int, _ voice: DrumsVoice = .taiko) -> Int {
        switch (degree, voice) {
        case (hit, _): return 39
        case (swell, _): return 49
        case (taikoLow, .janggu): return 60
        case (taikoHigh, .janggu), (toms, .janggu): return 61
        case (taikoLow, .dhol): return 64
        case (taikoHigh, .dhol), (toms, .dhol): return 65
        case (taikoHigh, _): return 36
        case (toms, _): return 45
        default: return 35
        }
    }
}

public enum OrchestraStyle: Int, CaseIterable, Hashable, Codable, Sendable {
    case epicHybrid, tenseBuild, heroicRise, elegy, kDramaBallad, koreanThriller, gugakFusion, sufiEpic

    public var title: String {
        switch self {
        case .epicHybrid: return "Epic hybrid"
        case .tenseBuild: return "Tense build"
        case .heroicRise: return "Heroic rise"
        case .elegy: return "Elegy"
        case .kDramaBallad: return "K-drama ballad"
        case .koreanThriller: return "Korean thriller"
        case .gugakFusion: return "Gugak fusion"
        case .sufiEpic: return "Sufi epic"
        }
    }

    public var blurb: String {
        switch self {
        case .epicHybrid: return "Driving strings, a brass motif, taiko drums and a synth pulse."
        case .tenseBuild: return "One low held note, ticking drums and strings that keep rising."
        case .heroicRise: return "A major-key lift: brass leads and the drums arrive at the top."
        case .elegy: return "A lonely piano motif over long strings, with no drums."
        case .kDramaBallad: return "A piano melody and lush strings that swell slowly, like a drama's theme."
        case .koreanThriller: return "Nervous plucked strings, a creeping piano and sudden hits."
        case .gugakFusion: return "Gayageum and janggu on a five-note scale, over strings and a drone."
        case .sufiEpic: return "Harmonium, dhol and strings, from a slow prayer to an ecstatic dhamaal."
        }
    }

    /// How the style sounds, for the Maestro agent. A description of the style, never of anyone's pieces.
    public var sound: String {
        switch self {
        case .epicHybrid: return "modern hybrid film score: relentless 16th-note string ostinatos, huge low brass, taiko drums, synth pulse bass, slow minor chord changes, builds in big steps"
        case .tenseBuild: return "suspense underscore: a pedal bass note, ticking percussion, strings rising a step at a time, very slow harmony, tension without release until the end"
        case .heroicRise: return "heroic film score: major key with borrowed chords, brass fanfare motif, strings in 8ths, drums held back until the climax"
        case .elegy: return "elegy: slow minor, solo piano motif, long string chords, no drums, soft synth bed"
        case .kDramaBallad: return "Korean drama ballad theme: major key, I V vi IV, a singable piano melody, lush legato strings swelling into the chorus, soft drums only at the peak"
        case .koreanThriller: return "Korean thriller score: minor, nervous pizzicato strings, a creeping high piano figure, low pulses, silence broken by sudden full-band hits"
        case .gugakFusion: return "Korean gugak fusion: five-note scale, gayageum melody with bends, janggu dance rhythms, a drone, strings joining as it builds"
        case .sufiEpic: return "Sufi devotional epic: slow free opening, harmonium melody, steady dhol that grows into an ecstatic dhamaal, strings lifting the climax"
        }
    }

    public var bpm: Int {
        switch self {
        case .epicHybrid: return 100
        case .tenseBuild: return 72
        case .heroicRise: return 112
        case .elegy: return 64
        case .kDramaBallad: return 72
        case .koreanThriller: return 96
        case .gugakFusion: return 84
        case .sufiEpic: return 92
        }
    }

    public var minor: Bool { !(self == .heroicRise || self == .kDramaBallad) }
}

/// What the person, as the Maestro, decides before the band plays.
public struct OrchestraBrief: Hashable, Sendable {
    public var style: OrchestraStyle = .epicHybrid
    public var bpm: Int = OrchestraStyle.epicHybrid.bpm
    public var key = OrchestraKey(root: 2, minor: true)       // D minor
    /// Rough length; the plan rounds it to whole phrases.
    public var bars: Int = 64
    /// A few words on what the music is for ("a storm rolls in, then the hero stands").
    public var idea: String = ""
    /// The main motif as scale degrees of the key (1 = tonic), or empty for the style's own.
    public var motif: [Int] = []
    public var band: [Instrument] = Instrument.allCases

    public init(style: OrchestraStyle = .epicHybrid, bpm: Int? = nil, key: OrchestraKey = OrchestraKey(root: 2, minor: true), bars: Int = 64,
                idea: String = "", motif: [Int] = [], band: [Instrument] = Instrument.allCases) {
        self.style = style
        self.bpm = bpm ?? style.bpm
        self.key = key
        self.bars = bars
        self.idea = idea
        self.motif = motif
        self.band = band
    }

    public var barSeconds: Double { 240.0 / Double(max(bpm, 30)) }
    public var palette: OrchestraPalette { OrchestraPalette.for(style) }
}

/// What an instrument does in a section.
public enum PartRole: String, Sendable { case rest, support, lead }

/// One section of the Maestro's plan. Chords are one scale degree (1..7) per bar of the key's diatonic triads.
public struct PlanSection: Hashable, Sendable {
    public var name: String = ""
    public var bars: Int = 8
    public var energy: Int = 5           // 0..10
    public var chords: [Int] = []        // one per bar
    public var roles: [Instrument: PartRole] = [:]

    public init(name: String = "", bars: Int = 8, energy: Int = 5, chords: [Int] = [], roles: [Instrument: PartRole] = [:]) {
        self.name = name; self.bars = bars; self.energy = energy; self.chords = chords; self.roles = roles
    }

    public func roleOf(_ i: Instrument) -> PartRole { roles[i] ?? .support }
}

/// The Maestro's plan: the form of the whole piece.
public struct ScorePlan: Hashable, Sendable {
    public var brief = OrchestraBrief()
    public var sections: [PlanSection] = []
    /// The motif as scale degrees of the key.
    public var motif: [Int] = [1, 5, 4, 3]

    public init(brief: OrchestraBrief = OrchestraBrief(), sections: [PlanSection] = [], motif: [Int] = [1, 5, 4, 3]) {
        self.brief = brief; self.sections = sections; self.motif = motif
    }

    public var totalBars: Int { sections.reduce(0) { $0 + $1.bars } }

    /// The section that holds `bar` (1-based), and the bar's place in it.
    public func at(_ bar: Int) -> (section: PlanSection, index: Int, barInSection: Int) {
        let b = max(1, bar)
        var start = 1
        for (i, s) in sections.enumerated() {
            if b < start + s.bars { return (s, i, b - start) }
            start += s.bars
        }
        let last = sections.count - 1
        return (sections[last], last, sections[last].bars - 1)
    }

    public func startBar(_ sectionIndex: Int) -> Int { 1 + sections.prefix(sectionIndex).reduce(0) { $0 + $1.bars } }

    /// The chord (scale degree 1..7) under `bar`.
    public func chordAt(_ bar: Int) -> Int {
        let (s, _, i) = at(bar)
        return s.chords.isEmpty ? 1 : s.chords[min(max(i, 0), s.chords.count - 1)]
    }
}

/// How an agent speaks to the rest of the band.
public struct PhraseSignals: Hashable, Sendable {
    /// Hand the motif to this instrument after this phrase.
    public var offerMotif: String?
    /// Leave room: the partner named here may answer in the gaps.
    public var answerMe: String?
    /// -1, 0 or +1: this agent would like the energy to move.
    public var pushEnergy: Int = 0
    public init(offerMotif: String? = nil, answerMe: String? = nil, pushEnergy: Int = 0) {
        self.offerMotif = offerMotif; self.answerMe = answerMe; self.pushEnergy = pushEnergy
    }
}

/// What one agent writes: its next few bars.
/// `rhythm` has 16 steps a bar ('x' a note, 'X' an accent, '-' holds the note before, '.' rest; '|' between bars is ignored).
/// `degrees` give each note's pitch as a scale degree counted from the chord's root (1 = root, 3 = third, 5 = fifth,
/// 8 = the root an octave up), so a part always fits the harmony. Percussion reads them as drums (see Drums).
public struct Phrase: Hashable, Sendable {
    public var bars: Int = 4
    public var rhythm: String = ""
    public var degrees: [Int] = []
    public var octave: Int = 0
    public var articulation: String = "normal"
    public var dynamic: Double = 0.7
    public var signals = PhraseSignals()

    public init(bars: Int = 4, rhythm: String = "", degrees: [Int] = [], octave: Int = 0, articulation: String = "normal",
                dynamic: Double = 0.7, signals: PhraseSignals = PhraseSignals()) {
        self.bars = bars; self.rhythm = rhythm; self.degrees = degrees; self.octave = octave
        self.articulation = articulation; self.dynamic = dynamic; self.signals = signals
    }
}

/// Builds a plan from the brief without any AI: the form every style falls back on.
public enum RulePlanner {
    public static func plan(_ brief: OrchestraBrief) -> ScorePlan {
        let bars = min(max(Int((Double(brief.bars) / 8).rounded(.toNearestOrEven)) * 8, 24), 256)
        let shape = self.shape(brief.style)
        let weights = shape.reduce(0) { $0 + $1.weight }
        var lens = shape.map { max(4, Int((Double(bars) * $0.weight / weights / 4).rounded(.toNearestOrEven)) * 4) }
        // Whatever rounding left over goes to (or comes from) the longest sections, so the piece is exactly `bars` long.
        var diff = bars - lens.reduce(0, +)
        let order = shape.indices.sorted { shape[$0].weight > shape[$1].weight }
        var n = 0
        while diff != 0 && n < 64 * max(1, order.count) {
            let k = order[n % order.count]
            n += 1
            let step = (diff > 0 ? 1 : -1) * 4
            if lens[k] + step < 4 { if lens.allSatisfy({ $0 <= 4 }) { break }; continue }
            lens[k] += step
            diff -= step
        }
        var sections: [PlanSection] = []
        for (i, s) in shape.enumerated() {
            sections.append(PlanSection(name: s.name, bars: lens[i], energy: s.energy,
                                        chords: chords(brief.style, i, lens[i]),
                                        roles: rolesFor(brief.style, s.energy, brief.band)))
        }
        return ScorePlan(brief: brief, sections: sections, motif: brief.motif.isEmpty ? defaultMotif(brief.style) : brief.motif)
    }

    static func shape(_ s: OrchestraStyle) -> [(name: String, weight: Double, energy: Int)] {
        switch s {
        case .tenseBuild: return [("Intro", 1, 2), ("Build", 2, 4), ("Rise", 2, 6), ("Peak", 1.5, 8), ("Release", 1, 3)]
        case .heroicRise: return [("Intro", 1, 3), ("Theme", 2, 5), ("Rise", 1.5, 7), ("Triumph", 2, 9), ("Resolve", 1, 4)]
        case .elegy: return [("Opening", 1, 1), ("Theme", 2, 3), ("Swell", 1.5, 5), ("Fade", 1, 2)]
        case .kDramaBallad: return [("Intro", 1, 1), ("Verse", 2, 3), ("Build", 1.5, 5), ("Chorus", 2, 7), ("Outro", 1, 2)]
        case .koreanThriller: return [("Opening", 1, 2), ("Unease", 2, 4), ("Chase", 1.5, 8), ("Shock", 1, 10), ("Aftermath", 1, 3)]
        case .gugakFusion: return [("Dawn", 1, 2), ("Song", 2, 4), ("Dance", 2, 7), ("Peak", 1.5, 9), ("Return", 1, 3)]
        case .sufiEpic: return [("Alaap", 1.5, 1), ("Rise", 2, 4), ("Qawl", 2, 6), ("Dhamaal", 2, 9), ("Rest", 1, 3)]
        case .epicHybrid: return [("Intro", 1, 2), ("Build", 2, 5), ("Rise", 1.5, 7), ("Climax", 2, 10), ("Resolve", 1, 3)]
        }
    }

    static func chords(_ s: OrchestraStyle, _ section: Int, _ bars: Int) -> [Int] {
        let even = section % 2 == 0
        let loop: [Int]
        switch s {
        // minor: i - VI - III - VII, the classic slow cinematic turn
        case .epicHybrid: loop = even ? [1, 1, 6, 6, 3, 3, 7, 7] : [1, 6, 3, 7]
        case .tenseBuild: loop = [1, 1, 1, 1, 6, 6, 1, 1]
        case .heroicRise: loop = even ? [1, 5, 6, 4] : [1, 1, 4, 4, 6, 6, 5, 5]
        case .kDramaBallad: loop = even ? [1, 1, 5, 5, 6, 6, 4, 4] : [4, 5, 3, 6, 2, 5, 1, 1]
        case .koreanThriller: loop = even ? [1, 1, 1, 1, 6, 6, 5, 5] : [1, 2, 1, 5]
        case .gugakFusion: loop = even ? [1, 1, 1, 1, 4, 4, 1, 1] : [1, 1, 5, 5]
        case .sufiEpic: loop = [1, 1, 7, 7, 6, 6, 7, 7]
        case .elegy: loop = [1, 1, 6, 6, 4, 4, 5, 5]
        }
        return (0..<bars).map { loop[$0 % loop.count] }
    }

    /// Each player's usual part in a style at an energy: what a player does when the Maestro doesn't say.
    public static func rolesFor(_ s: OrchestraStyle, _ energy: Int, _ band: [Instrument]) -> [Instrument: PartRole] {
        var r: [Instrument: PartRole] = [:]
        for i in band { r[i] = role(s, i, energy) }
        return r
    }

    static func role(_ s: OrchestraStyle, _ i: Instrument, _ e: Int) -> PartRole {
        let gs = s == .gugakFusion || s == .sufiEpic
        switch (s, i) {
        // Ballad: the piano sings throughout, drums only at the top.
        case (.kDramaBallad, .piano): return .lead
        case (.kDramaBallad, .percussion): return e >= 6 ? .support : .rest
        case (.kDramaBallad, .brass): return e >= 7 ? .support : .rest
        default: break
        }
        if gs {
            // Gugak and Sufi: the traditional lead carries the melody, strings join as it builds.
            switch i {
            case .piano: return .lead
            case .strings: return e >= 4 ? .support : .rest
            case .brass: return e >= 7 ? .support : .rest
            case .synth: return .support
            case .woodwinds: return e >= 2 ? .support : .rest
            case .lowStrings: return e >= 4 ? .support : .rest
            case .horns: return e >= 7 ? .support : .rest
            case .timpani: return e >= 8 ? .support : .rest
            default: break
            }
        }
        switch (s, i) {
        case (.gugakFusion, .harp): return (3...6).contains(e) ? .support : .rest
        case (.sufiEpic, .harp): return .rest
        case (.sufiEpic, .choir): return e >= 5 ? .support : .rest
        case (.kDramaBallad, .harp): return .support
        case (.kDramaBallad, .horns): return e >= 5 ? .support : .rest
        case (.kDramaBallad, .timpani): return e >= 7 ? .support : .rest
        case (.kDramaBallad, .choir): return e >= 7 ? .support : .rest
        case (.heroicRise, .horns): return (3...5).contains(e) ? .lead : e >= 3 ? .support : .rest
        case (.koreanThriller, .woodwinds): return e <= 6 ? .support : .rest
        case (.koreanThriller, .harp): return e <= 5 ? .support : .rest
        case (.koreanThriller, .horns): return e >= 8 ? .support : .rest
        case (.elegy, .timpani): return .rest
        case (.elegy, .choir), (.elegy, .horns): return e >= 4 ? .support : .rest
        case (.tenseBuild, .timpani): return e >= 5 ? .support : .rest
        case (.tenseBuild, .choir): return e >= 7 ? .support : .rest
        case (.tenseBuild, .woodwinds): return e >= 4 ? .support : .rest
        default: return usual(s, i, e)
        }
    }

    static func usual(_ s: OrchestraStyle, _ i: Instrument, _ e: Int) -> PartRole {
        switch i {
        case .piano: return e <= 4 ? .lead : e >= 8 ? .rest : .support
        case .brass: return e >= 6 ? .lead : e >= 4 ? .support : .rest
        case .percussion: return s == .elegy || e <= 2 ? .rest : .support
        case .synth: return e <= 1 ? .rest : .support
        case .lowStrings: return .support
        case .horns: return e >= 4 ? .support : .rest
        case .woodwinds: return e >= 2 ? .support : .rest
        case .timpani: return e >= 6 ? .support : .rest
        case .harp: return e <= 7 ? .support : .rest
        case .choir: return e >= 8 ? .support : .rest
        case .strings: return .support
        }
    }

    public static func defaultMotif(_ s: OrchestraStyle) -> [Int] {
        switch s {
        case .heroicRise: return [1, 5, 6, 5, 8]
        case .elegy: return [5, 4, 3, 2, 1]
        case .tenseBuild: return [1, 2, 1, 7]
        case .kDramaBallad: return [3, 2, 1, 5, 6, 5]
        case .koreanThriller: return [1, 2, 3, 2, 1, 7]
        case .gugakFusion: return [1, 3, 4, 5, 3]
        case .sufiEpic: return [1, 2, 3, 5, 4, 3]
        case .epicHybrid: return [1, 5, 4, 3]
        }
    }
}
