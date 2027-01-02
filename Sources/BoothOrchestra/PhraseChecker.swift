import Foundation

/// One note the band will play. Steps are 16th notes counted from bar 1, beat 1 (step 0).
public struct OrchestraNote: Hashable, Sendable {
    public var instrument: Instrument
    public var step: Int
    public var steps: Int
    public var midi: Int
    public var velocity: Int
    public var accent: Bool
    public init(_ instrument: Instrument, step: Int, steps: Int, midi: Int, velocity: Int, accent: Bool) {
        self.instrument = instrument; self.step = step; self.steps = steps; self.midi = midi; self.velocity = velocity; self.accent = accent
    }
}

/// A phrase that passed the checker, with what the checker had to change.
public struct CheckedPhrase: Hashable, Sendable {
    public var phrase: Phrase
    public var fixes: [String]
    public var hits: Int { phrase.rhythm.reduce(0) { $0 + ($1 == "x" || $1 == "X" ? 1 : 0) } }
}

/// Holds every phrase an agent writes to the music's rules: the right length, in the key, inside the instrument's
/// range, and no busier than the energy allows. A phrase it can't read at all comes back nil, and the band plays
/// the fallback instead. Small models get details wrong often; the checker fixes what it can so the music still works.
public enum PhraseChecker {
    public static let stepsPerBar = 16

    static func isHit(_ c: Character) -> Bool { c == "x" || c == "X" }

    public static func check(_ p: Phrase?, _ instrument: Instrument, bars: Int, energy: Int, role: PartRole) -> CheckedPhrase? {
        guard let p else { return nil }
        var fixes: [String] = []
        var raw = Array(p.rhythm.filter { $0 == "x" || $0 == "X" || $0 == "-" || $0 == "." })
        if raw.isEmpty || !raw.contains(where: isHit) { return role == .rest ? silent(bars, fixes) : nil }

        let want = bars * stepsPerBar
        if raw.count != want {
            fixes.append("rhythm was \(raw.count) steps, needed \(want)")
            // A whole number of bars too short is repeated, as a musician would loop a figure; otherwise pad with rests.
            var out = raw
            if raw.count < want && raw.count % stepsPerBar == 0 { while out.count < want { out += raw } }
            while out.count < want { out.append(".") }
            raw = Array(out.prefix(want))
        }
        // A hold at the very start has nothing to hold.
        if raw[0] == "-" { raw[0] = "." }

        if role == .rest { return silent(bars, fixes) }

        let cap = self.cap(instrument, energy, role)
        for bar in 0..<bars {
            let hits = (bar * stepsPerBar..<(bar + 1) * stepsPerBar).filter { isHit(raw[$0]) }
            if hits.count <= cap { continue }
            // Drop the weakest beats first, accents last.
            let drop = hits.sorted { a, b in
                let aa = raw[a] == "X" ? 1 : 0, bb = raw[b] == "X" ? 1 : 0
                if aa != bb { return aa < bb }
                return strength(a % stepsPerBar) < strength(b % stepsPerBar)
            }.prefix(hits.count - cap)
            for i in drop {
                raw[i] = "."
                var j = i + 1
                while j < raw.count && raw[j] == "-" { raw[j] = "."; j += 1 }
            }
            fixes.append("bar \(bar + 1) thinned to \(cap) notes for energy \(energy)")
        }
        let rhythm = String(raw)
        let count = raw.filter(isHit).count

        var degrees = p.degrees.map { instrument.isDrums ? min(max($0, 1), 5) : min(max($0, 1), 15) }
        if degrees.isEmpty { degrees = [1]; fixes.append("no pitches, played the root") }
        if degrees.count != count { let d = degrees; degrees = (0..<count).map { d[$0 % d.count] } }

        let (low, high) = instrument.range
        let octave = p.octave == 0 ? instrument.homeOctave : min(max(p.octave, low / 12 - 1), high / 12 - 1)
        let dynamic = p.dynamic.isFinite ? min(max(p.dynamic, 0.1), 1) : 0.7
        var out = p
        out.bars = bars; out.rhythm = rhythm; out.degrees = degrees; out.octave = octave; out.dynamic = dynamic
        return CheckedPhrase(phrase: out, fixes: fixes)
    }

    static func silent(_ bars: Int, _ fixes: [String]) -> CheckedPhrase {
        CheckedPhrase(phrase: Phrase(bars: bars, rhythm: String(repeating: ".", count: bars * stepsPerBar), degrees: [], dynamic: 0), fixes: fixes)
    }

    /// Most notes a bar may hold.
    public static func cap(_ i: Instrument, _ energy: Int, _ role: PartRole) -> Int {
        let e = Double(min(max(energy, 0), 10)) / 10
        let r = role == .lead ? 1.0 : 0.85
        return max(1, Int((Double(i.maxHits) * (0.25 + 0.75 * e) * r).rounded(.toNearestOrEven)))
    }

    /// How strong a step of the bar is: downbeats 4, beats 3, 8ths 2, 16ths 1.
    public static func strength(_ step: Int) -> Int { step == 0 ? 4 : step % 4 == 0 ? 3 : step % 2 == 0 ? 2 : 1 }

    /// The pitch of a degree counted from the chord's root (both 1-based), in `octave` (C4 = octave 4 = MIDI 60).
    public static func pitch(_ key: OrchestraKey, chord: Int, degree: Int, octave: Int) -> Int {
        let scale = key.scale
        let index = (min(max(chord, 1), 7) - 1) + (max(1, degree) - 1)
        return 12 * (octave + 1) + key.root + scale[index % 7] + 12 * (index / 7)
    }

    /// The notes of a checked phrase that starts on `startBar`, under the plan's chords.
    public static func notes(_ c: CheckedPhrase, _ instrument: Instrument, startBar: Int, plan: ScorePlan, dynamicScale: Double = 1) -> [OrchestraNote] {
        let p = c.phrase
        var notes: [OrchestraNote] = []
        let (low, high) = instrument.range
        let baseStep = (startBar - 1) * stepsPerBar
        var d = 0
        let palette = plan.brief.palette
        let pentatonic = plan.brief.style == .gugakFusion && !instrument.isDrums
        let r = Array(p.rhythm)
        var i = 0
        while i < r.count {
            let ch = r[i]
            guard isHit(ch) else { i += 1; continue }
            var len = 1
            while i + len < r.count && r[i + len] == "-" { len += 1 }
            let degree = p.degrees.isEmpty ? 1 : p.degrees[d % p.degrees.count]
            d += 1
            var midi: Int
            if instrument.isDrums { midi = Drums.midi(degree, palette.drums) } else {
                let bar = startBar + i / stepsPerBar
                midi = pitch(plan.brief.key, chord: plan.chordAt(bar), degree: degree, octave: p.octave)
                if pentatonic { midi = OrchestraPreset.pentatonic(midi, plan.brief.key) }
                while midi < low { midi += 12 }
                while midi > high { midi -= 12 }
            }
            let accent = ch == "X"
            let vel = Int((127 * min(max(p.dynamic * dynamicScale * (accent ? 1.15 : 0.9), 0.05), 1)).rounded(.toNearestOrEven))
            notes.append(OrchestraNote(instrument, step: baseStep + i, steps: len, midi: midi, velocity: min(max(vel, 1), 127), accent: accent))
            i += 1
        }
        return notes
    }
}
