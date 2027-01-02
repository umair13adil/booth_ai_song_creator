import Foundation

/// Writes the guide tune: a simple, singable melody over the chords, in the singer's range, so someone who has never
/// written a tune has one to hum, change and put their own words to. It is a starting point, not the song's melody.
///
/// The rules a topline writer uses, kept small: chord notes on the strong beats and scale steps between them, verses low
/// and talky with a breath every two bars, the chorus higher with longer notes and the same hook every time it comes
/// round, a pre-chorus that climbs, and every phrase coming home on a note of its chord. The same composition always
/// gets the same tune; `variant` gives another one. A port of the Windows app's GuideMelody.cs.
enum GuideMelody {
    private enum Role: Int { case verse = 0, pre, chorus, bridge }
    private typealias Rhythm = [(beat: Double, length: Double)]

    // (beat, length) in one bar of 4/4. "End" bars finish a phrase with a held note and room to breathe.
    private static let verseBars: [Rhythm] = [
        [(1, 0.5), (1.5, 0.5), (2, 0.5), (2.5, 0.5), (3, 1)],
        [(1.5, 0.5), (2, 0.5), (2.5, 0.5), (3, 0.5), (3.5, 1)],
        [(1, 0.75), (1.75, 0.25), (2, 0.5), (2.5, 0.5), (3, 0.5), (3.5, 0.5), (4, 0.5)],
        [(1, 0.5), (1.5, 0.5), (2, 0.5), (2.5, 1), (3.5, 0.5), (4, 0.5)],
    ]
    private static let verseEnds: [Rhythm] = [[(1, 0.5), (1.5, 0.5), (2, 2)], [(1, 1), (2, 0.5), (2.5, 1.5)]]
    private static let preBars: [Rhythm] = [[(1, 0.5), (1.5, 0.5), (2, 0.5), (2.5, 0.5), (3, 0.5), (3.5, 0.5), (4, 0.5)], [(1, 1), (2, 1), (3, 1), (4, 0.5)]]
    private static let preEnds: [Rhythm] = [[(1, 1), (2, 1.5)], [(1, 0.5), (1.5, 0.5), (2, 1.5)]]
    private static let chorusBars: [Rhythm] = [
        [(1, 1), (2, 0.5), (2.5, 1.5)],
        [(1, 0.5), (1.5, 0.5), (2, 1), (3, 0.5), (3.5, 0.5), (4, 0.5)],
        [(1.5, 0.5), (2, 0.5), (2.5, 0.5), (3, 1.5)],
        [(1, 1.5), (2.5, 0.5), (3, 1), (4, 0.5)],
    ]
    private static let chorusEnds: [Rhythm] = [[(1, 1.5), (2.5, 0.5), (3, 1.75)], [(1, 0.5), (1.5, 0.5), (2, 2.75)]]
    private static let bridgeBars: [Rhythm] = [[(1, 1.5), (2.5, 0.5), (3, 1)], [(2, 0.5), (2.5, 0.5), (3, 0.5), (3.5, 1)]]
    private static let bridgeEnds: [Rhythm] = [[(1, 3)], [(1, 1), (2, 2)]]

    static func write(_ a: Arrangement, low: Int, high: Int, variant: Int = 0) -> [NoteEvent] {
        let high = high - low < 7 ? low + 7 : high
        let chords = a.chordPerBar
        let scale = self.scale(a.key)
        var out: [NoteEvent] = []
        let tonic: Set<Int> = [a.key.root]
        for sec in a.sections where sec.kind != .intro && sec.kind != .outro {
            let role: Role = sec.kind == .chorus ? .chorus : sec.kind == .bridge ? .bridge : ComposerForms.isPreChorus(sec) ? .pre : .verse
            var prev = Int((Double(low) + Double(high - low) * contour(role, 0)).rounded())
            var start = 0
            while start < sec.bars {
                let length = min(4, sec.bars - start)
                let phrase = start / 4
                // Phrases alternate A and B, so a long section repeats its first phrase, and every chorus has the same hook.
                let seed = role.rawValue * 1000 + (phrase % 2) * 97 + variant * 7919
                let lastPhrase = start + length >= sec.bars
                for b in 0..<length {
                    let bar = sec.startBar + start + b
                    if bar - 1 >= chords.count { break }
                    let chord = chords[bar - 1]
                    let tones = Set(chord.quality.intervals.map { (chord.root(in: a.key) + $0) % 12 })
                    let ending = role == .verse ? b % 2 == 1 || b == length - 1 : b == length - 1
                    let r = rhythm(role, ending, seed + b * 13)
                    for (k, step) in r.enumerated() {
                        let (beat, len) = step
                        let x = (Double(b) + (beat - 1) / 4) / Double(max(1, length))
                        let target = Double(low) + Double(high - low) * contour(role, x) + Arranger.jitter(seed + b * 31 + k * 7, 1.5)
                        let strong = beat == beat.rounded(.down) && (beat == 1 || beat == 3 || len >= 1)
                        let last = ending && k == r.count - 1
                        let classes = last && lastPhrase && role == .chorus ? tonic : strong || last ? tones : scale
                        let note = pick(target, prev, low, high, classes, seed + b * 5 + k)
                        let vel = (role == .chorus ? 100 : role == .verse ? 86 : 92) + (strong ? 6 : 0)
                        let sounding = min(len * 0.92, 4.98 - beat)
                        out.append(NoteEvent(bar: bar, beat: beat, note: note, velocity: vel, length: max(0.12, sounding)))
                        prev = note
                    }
                }
                start += 4
            }
        }
        return out
    }

    private static func rhythm(_ role: Role, _ ending: Bool, _ seed: Int) -> Rhythm {
        let (bars, ends): ([Rhythm], [Rhythm])
        switch role {
        case .chorus: (bars, ends) = (chorusBars, chorusEnds)
        case .pre: (bars, ends) = (preBars, preEnds)
        case .bridge: (bars, ends) = (bridgeBars, bridgeEnds)
        case .verse: (bars, ends) = (verseBars, verseEnds)
        }
        let from = ending ? ends : bars
        let i = Int(((Arranger.jitter(seed, 1) + 1) / 2 * Double(from.count)).rounded(.down))
        return from[max(0, min(from.count - 1, i))]
    }

    /// Where in the singer's range the tune sits (0 = lowest, 1 = highest) at a point of the phrase (0...1).
    private static func contour(_ role: Role, _ x: Double) -> Double {
        switch role {
        case .verse: return 0.28 + 0.14 * sin(.pi * x)
        case .pre: return 0.38 + 0.3 * x
        case .chorus: return 0.58 + 0.3 * sin(.pi * min(1, x * 1.3))
        case .bridge: return 0.5 + 0.18 * sin(2 * .pi * x)
        }
    }

    /// The note nearest the target among the allowed pitch classes, without big leaps from the last one or the same note
    /// over and over.
    private static func pick(_ target: Double, _ prev: Int, _ low: Int, _ high: Int, _ classes: Set<Int>, _ seed: Int) -> Int {
        var best = -1
        var bestScore = Double.greatestFiniteMagnitude
        for n in low...high where classes.contains(((n % 12) + 12) % 12) {
            let leap = abs(n - prev)
            let score = abs(Double(n) - target) + 0.55 * Double(leap) + (leap > 7 ? 6 : 0) + (n == prev ? 1.2 : 0) + Arranger.jitter(seed * 3 + n, 0.4)
            if score < bestScore { bestScore = score; best = n }
        }
        return best < 0 ? max(low, min(high, Int(target.rounded()))) : best
    }

    /// The seven notes of the key (major, or natural minor), as pitch classes.
    static func scale(_ key: MusicalKey) -> Set<Int> {
        let steps = key.minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
        return Set(steps.map { (key.root + $0) % 12 })
    }
}
