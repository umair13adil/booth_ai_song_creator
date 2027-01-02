import Foundation

/// A short tune that stands for the story or one of its characters, the way film composers tie a theme to a hero.
/// It is written as scale steps from the home note, so it can be played in any key and still be the same tune.
/// Two bars long; `beats` are from 0 (the first beat of bar one) and `lengths` in beats. A port of Leitmotif.cs.
struct Motif: Codable, Hashable {
    var name: String
    var steps: [Int]
    var beats: [Double]
    var lengths: [Double]
    var count: Int { steps.count }
}

/// What the theme part of a cue plays: the motif of the story or of the character the scene is about, and, for a
/// second motif, the one the chorus-like parts answer with.
struct CueTheme: Codable, Hashable {
    var lead: Motif
    /// Played in the lifted parts (the "chorus" of a cue) when set: the main theme comes back over a character's scene.
    var answer: Motif?
    /// The theme stays out of the first section, so a cue can open on the band alone.
    var waitForIntro = true
    /// Only the first phrase of every section: an underscore that hints at the theme rather than singing it.
    var sparse = false
}

/// Writes motifs and plays them through a cue. Pure functions, tested.
enum Leitmotif {
    // Rhythms for two bars of 4/4: (start beat from 0, length).
    private static let rhythms: [[(Double, Double)]] = [
        [(0, 1.5), (1.5, 0.5), (2, 1), (3, 1), (4, 3)],                              // long, short, two steps, a held note
        [(0, 1), (1, 1), (2, 2), (4, 1.5), (5.5, 0.5), (6, 2)],                       // a march
        [(0, 0.5), (0.5, 0.5), (1, 2), (3, 1), (4, 1), (5, 3)],                       // a pickup into a long note
        [(0, 2), (2, 1), (3, 1), (4, 4)],                                             // a slow call
        [(0, 1), (1, 0.5), (1.5, 0.5), (2, 1), (3, 1), (4, 1), (5, 1), (6, 2)],       // a dance
        [(0, 3), (3, 1), (4, 2), (6, 2)],                                             // a hymn
    ]

    // Contours as scale steps from where the motif starts. Each goes somewhere and comes to rest.
    private static let shapes: [[Int]] = [
        [0, 1, 2, 4, 2], [0, 4, 3, 2, 1, 0], [0, -1, 0, 4, 3, 2], [0, 2, 1, 3, 2, 4, 3, 2], [4, 2, 3, 1, 0], [0, 3, 2, 1],
        [0, 1, 4, 3], [2, 1, 0, -3, 0], [0, 5, 4, 2, 3], [0, 2, 4, 5, 4],
    ]

    /// FNV-1a over the lower-case UTF-16 of the name, as the Windows app does, so a name gets the same tune on both.
    static func hash(_ s: String) -> Int {
        var h: Int32 = Int32(bitPattern: 2166136261)
        for ch in s.lowercased().utf16 { h = (h ^ Int32(ch)) &* 16777619 }
        return Int(h & Int32.max)
    }

    /// The motif for a name: always the same for the same name, different for different names. `slow` picks the
    /// rhythms with long notes, for a sad or calm story.
    static func forName(_ name: String, variant: Int = 0, slow: Bool = false) -> Motif {
        let h = hash(name) + variant * 7919
        let pool = slow ? [rhythms[0], rhythms[3], rhythms[5]] : rhythms
        let rhythm = pool[h % pool.count]
        let shape = shapes[(h / 7) % shapes.count]
        let start = [0, 2, 4][(h / 61) % 3]   // starts on the home note, the third or the fifth
        var steps: [Int] = []
        for i in rhythm.indices {
            // A longer rhythm than shape repeats the shape's end; the last note always comes home to a chord note.
            var s = shape[min(i, shape.count - 1)] + start
            if i == rhythm.count - 1 { s = [0, 2, 4, 7, -3].min { abs($0 - s) < abs($1 - s) }! }
            steps.append(s)
        }
        return Motif(name: name, steps: steps, beats: rhythm.map(\.0), lengths: rhythm.map(\.1))
    }

    static func scale(_ key: MusicalKey) -> [Int] { key.minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11] }

    /// The pitch (MIDI) of a scale step above `tonic` (a MIDI note on the home note).
    static func pitch(_ tonic: Int, _ scale: [Int], _ step: Int) -> Int {
        let octave = Int((Double(step) / 7).rounded(.down))
        let degree = ((step % 7) + 7) % 7
        return tonic + octave * 12 + scale[degree]
    }

    /// The motif's notes in a key with its home note at `tonic`, starting at `startBeats` from the top of the song.
    static func notes(_ m: Motif, _ key: MusicalKey, tonic: Int, startBeats: Double, velocity: Int, transpose: Int = 0) -> [NoteEvent] {
        let sc = scale(key)
        return m.steps.indices.map { i in
            let at = startBeats + m.beats[i]
            let bar = Int((at / 4).rounded(.down)) + 1
            let beat = at - Double(bar - 1) * 4 + 1
            let accent = i == 0 || m.lengths[i] >= 2 ? 10 : 0
            return NoteEvent(bar: bar, beat: beat, note: pitch(tonic, sc, m.steps[i] + transpose), velocity: velocity + accent, length: m.lengths[i] * 0.95)
        }
    }

    /// The home note to play a motif from, so that all of it sits in `low`..`high` (MIDI), as near the middle as it goes.
    static func tonic(_ m: Motif, _ key: MusicalKey, low: Int, high: Int) -> Int {
        let sc = scale(key)
        var best = 60 + key.root
        var bestCost = Double.greatestFiniteMagnitude
        var t = 24 + key.root
        while t <= 96 {
            let pitches = m.steps.map { pitch(t, sc, $0) }
            let outside = pitches.reduce(0) { $0 + ($1 < low ? low - $1 : $1 > high ? $1 - high : 0) }
            let centre = abs(Double(pitches.reduce(0, +)) / Double(max(1, pitches.count)) - Double(low + high) / 2)
            let cost = Double(outside) * 10 + centre
            if cost < bestCost { bestCost = cost; best = t }
            t += 12
        }
        return best
    }

    /// The theme part of a cue: the motif at the start of every four-bar phrase of each section, with an answer (the
    /// same motif a step higher, or the answering motif in a lifted part) in the third bar. Intros, outros and very short
    /// sections stay quiet unless the cue is only that. The motif is placed in the key of the cue.
    static func write(_ a: Arrangement, _ theme: CueTheme, low: Int, high: Int) -> [NoteEvent] {
        var playable = a.sections.filter { !($0.kind == .intro || $0.kind == .outro) || a.sections.count <= 2 }
        if playable.isEmpty { playable = a.sections }
        // A sting is too short for phrases: the motif plays once from its first bar and rings into the next.
        if a.totalBars <= 4 {
            let m = theme.lead
            return notes(m, a.key, tonic: tonic(m, a.key, low: low, high: high), startBeats: 0, velocity: 96)
                .filter { $0.startBeats < Double(a.totalBars) * 4 }
        }
        var output: [NoteEvent] = []
        var first = true
        for sec in playable {
            if first && theme.waitForIntro && sec.startBar == 1 && playable.count > 1 && sec.kind != .chorus { first = false; continue }
            first = false
            let motif = sec.isBig ? (theme.answer ?? theme.lead) : theme.lead
            let t = tonic(motif, a.key, low: low, high: high)
            let velocity = sec.isBig ? 92 : 78
            var start = 0
            while start + 2 <= sec.bars {
                let beats = Double(sec.startBar - 1 + start) * 4
                output += notes(motif, a.key, tonic: t, startBeats: beats, velocity: velocity)
                if theme.sparse { break }
                if start + 4 <= sec.bars {
                    // The answer: up a step in the first half of a section, home in the second, so it sounds like a phrase.
                    let lift = sec.isBig ? 2 : start / 4 % 2 == 0 ? 1 : -1
                    output += notes(motif, a.key, tonic: t, startBeats: beats + 8, velocity: velocity - 6, transpose: lift)
                }
                start += 4
            }
        }
        // Never above or below what the part may play.
        return output.map { n in
            var n = n
            n.note = min(high + 12, max(low - 12, n.note))
            return n
        }
    }
}
