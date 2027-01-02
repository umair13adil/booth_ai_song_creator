import Foundation

/// What a part of a finished track is, in the words a DJ uses. `kind` is what Booth's band plays there.
enum TrackPart: String, Codable, CaseIterable {
    case intro = "Intro", verse = "Verse", build = "Build", chorus = "Chorus", drop = "Drop", breakdown = "Breakdown", bridge = "Bridge", outro = "Outro"

    var title: String { self == .build ? "Build-up" : rawValue }

    /// What it does in the track, in one line.
    var about: String {
        switch self {
        case .intro: return "Eases in. A good place to mix in."
        case .verse: return "The steady groove between the big moments."
        case .build: return "Energy climbs to set up what comes next."
        case .chorus: return "The biggest, fullest part. It comes back."
        case .drop: return "The full beat and low end hit at once."
        case .breakdown: return "The drums step back and the track breathes."
        case .bridge: return "Something new before the last big part."
        case .outro: return "Winds down. A good place to mix out."
        }
    }

    var kind: Section.Kind {
        switch self {
        case .intro: return .intro
        case .outro: return .outro
        case .chorus, .drop: return .chorus
        case .bridge: return .bridge
        default: return .verse
        }
    }
}

/// One part of the track, on its bar grid. Bars count from 1, like a song's.
struct TrackSection: Codable, Equatable, Identifiable {
    var part: TrackPart
    /// "Chorus 2".
    var name: String
    var startBar: Int
    var bars: Int
    var startSeconds: Double
    var seconds: Double
    /// How loud and full it is against the rest of the track, 0...1.
    var energy: Double
    /// Parts that sound alike share a letter: A B A B C B.
    var letter: String
    /// What plays in it.
    var drums = false
    var bass = false
    /// Energy climbs through it.
    var rising = false
    var endBar: Int { startBar + bars }
    var id: Int { startBar }
}

/// How much of the track each layer carries, as shares that add up to 1.
struct TrackLayers: Codable, Equatable {
    var drums: Double
    var bass: Double
    var music: Double
    static let none = TrackLayers(drums: 0, bass: 0, music: 1)
}

/// What the drums do.
struct TrackGroove: Codable, Equatable {
    /// A kick on every beat.
    var fourOnTheFloor = false
    /// The backbeat falls on beat 3, not on 2 and 4.
    var halfTime = false
    /// Hi-hat notes per beat: 2 for eighths, 4 for sixteenths, more for rolls.
    var hatsPerBeat = 0.0
    /// How late the offbeats sit: 0 straight, 1 fully swung (triplet feel).
    var swing = 0.0
    /// Hits per beat across the whole kit.
    var busyness = 0.0

    var summary: String {
        var parts: [String] = []
        if fourOnTheFloor { parts.append("kick on every beat") } else if halfTime { parts.append("half-time backbeat") }
        parts.append(hatsPerBeat >= 5 ? "hi-hat rolls" : hatsPerBeat >= 3 ? "sixteenth hats" : hatsPerBeat >= 1.5 ? "eighth hats" : hatsPerBeat > 0.5 ? "quarter hats" : "few hats")
        if swing >= 0.35 { parts.append("swung") }
        return parts.joined(separator: ", ")
    }
}

/// A style the track sounds like, and why Booth thinks so.
struct StyleGuess: Codable, Equatable {
    var genre: Genre
    var score: Double
    var why: String
}

/// Everything Booth heard in a finished track. It describes the track and holds none of its audio or notes.
/// A port of the Windows app's TrackProfile.
struct TrackProfile: Codable, Equatable {
    var name: String
    var seconds: Double
    var bpm: Double
    /// How sure Booth is of the tempo, 0...1.
    var tempoConfidence: Double
    /// Where bar 1 starts, seconds.
    var firstBar: Double
    var bars: Int
    var key: MusicalKey?
    var sections: [TrackSection]
    var layers: TrackLayers
    var groove: TrackGroove
    /// 0 dark ... 1 bright.
    var brightness: Double
    /// How often the chords seem to change: about once per this many bars.
    var barsPerChord: Double
    /// Loudness of each bar, 0...1, for the energy curve.
    var barEnergy: [Double]
    /// Best first.
    var styles: [StyleGuess]

    var barSeconds: Double { 240 / bpm }
    var bestStyle: StyleGuess? { styles.first }
    /// The key in the Camelot wheel DJs mix by ("8A" is A minor).
    var camelot: String? { key.map(TrackProfile.camelot) }

    static func camelot(_ k: MusicalKey) -> String {
        let major = k.minor ? (k.root + 3) % 12 : k.root
        return "\((major * 7 % 12 + 7) % 12 + 1)\(k.minor ? "A" : "B")"
    }

    /// The keys a DJ would mix it with: the same number, one step either way on the wheel.
    static func mixesWith(_ k: MusicalKey) -> [MusicalKey] {
        [k.minor ? MusicalKey(root: (k.root + 3) % 12, minor: false) : MusicalKey(root: (k.root + 9) % 12, minor: true),
         MusicalKey(root: (k.root + 7) % 12, minor: k.minor), MusicalKey(root: (k.root + 5) % 12, minor: k.minor)]
    }
}

/// What a DJ would tell a singer about a track after one listen: where the big moments are, how to mix it, what makes the
/// groove. Plain lines, from the profile alone.
enum TrackNotes {
    static func time(_ s: Double) -> String {
        let t = max(0, Int(s.rounded()))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    static func lines(_ t: TrackProfile) -> [String] {
        var notes: [String] = []
        let big = t.sections.filter { $0.part == .chorus || $0.part == .drop }
        if let first = big.first {
            let before = t.sections.last { $0.endBar == first.startBar }
            notes.append("The first \(first.part.title.lowercased()) lands at \(time(first.startSeconds)), bar \(first.startBar)"
                         + (before?.part == .build ? ", after a \(before!.bars)-bar build-up." : "."))
            if big.count > 1 { notes.append("It comes back \(big.count - 1) more time\(big.count > 2 ? "s" : ""), the last at \(time(big.last!.startSeconds)).") }
        }
        for b in t.sections where b.part == .breakdown {
            notes.append("At \(time(b.startSeconds)) the track strips back for \(b.bars) bars\(b.drums ? "" : " with no drums").")
        }
        if let intro = t.sections.first, intro.part == .intro {
            notes.append("Mix in over the \(intro.bars)-bar intro\(intro.drums ? ", which already has drums" : ", before the drums come in").")
        }
        if let outro = t.sections.last, outro.part == .outro {
            notes.append("Mix out over the \(outro.bars)-bar outro from \(time(outro.startSeconds)).")
        }
        if let k = t.key {
            notes.append("In \(k.longName) (\(t.camelot ?? "")). It mixes smoothly with "
                         + TrackProfile.mixesWith(k).map { "\($0.longName) (\(TrackProfile.camelot($0)))" }.joined(separator: ", ") + ".")
        }
        notes.append("Groove: \(t.groove.summary).")
        let l = t.layers
        let loudest = l.drums >= l.bass && l.drums >= l.music ? "the drums" : l.bass >= l.music ? "the bass" : "the chords and melody"
        notes.append("Most of the weight is in \(loudest): drums \(pct(l.drums)), bass \(pct(l.bass)), everything else \(pct(l.music)).")
        notes.append(t.barsPerChord >= 4 ? "The harmony barely moves: one chord holds for several bars, so the groove does the work."
                     : t.barsPerChord >= 2 ? "The chords change about every \(String(format: "%g", t.barsPerChord)) bars." : "The chords move every bar or faster.")
        if t.tempoConfidence < 0.6 {
            notes.append("The beat isn't fully steady, so \(Int(t.bpm.rounded())) BPM is Booth's best guess. Half or double may feel right too.")
        }
        return notes
    }

    /// The parts in order, as a DJ would write them on the sleeve: "Intro 16 · Verse 16 · Build-up 8 · Drop 16".
    static func shape(_ t: TrackProfile) -> String { t.sections.map { "\($0.name) \($0.bars)" }.joined(separator: " · ") }

    private static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}
