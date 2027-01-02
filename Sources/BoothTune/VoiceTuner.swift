import Foundation

/// Corrects a voice towards the chosen notes and sings backing harmonies with the same voice. "Tune a vocal" on the
/// Mac: the same notes, correction and harmonies as the Windows app's VoiceTuner, for a recording with no song behind it.
public enum VoiceTuner {
    /// Raise when the sound changes, so previews already made are made again.
    public static let revision = 2
    /// Faster than this, a slide between two notes turns into steps.
    static let stepsBelowMs = 15.0
    /// Each side of the average that looks past vibrato: 75 ms.
    static let pastVibrato = 15

    // MARK: - The notes

    /// Splits the pitch into notes and decides which note each one is meant to be.
    public static func notes(_ pitch: PitchTrack, _ ctx: TuneContext) -> [SungNote] {
        var raw: [(from: Int, to: Int, centre: Double, steady: Double)] = []
        for v in pitch.voiced() {
            let p = Array(pitch.midi[v.from..<v.to])
            let level = smooth(p, 20)   // about one swing of vibrato, so it averages out
            for s in split(p) { raw.append((v.from + s.from, v.from + s.to, centre(p, s.from, s.to), steadiness(level, s.from, s.to))) }
        }
        if raw.isEmpty { return [] }
        // Someone singing without a band can be evenly flat or sharp. Allow for it when deciding which note was meant.
        var re = 0.0, im = 0.0, total = 0.0
        for n in raw {
            let w = Double(n.to - n.from) * n.steady
            re += w * cos(2 * .pi * n.centre)
            im += w * sin(2 * .pi * n.centre)
            total += w
        }
        let lean = total > 0 && (re * re + im * im).squareRoot() / total > 0.6 ? atan2(im, re) / (2 * .pi) : 0
        return raw.map { n in
            SungNote(from: n.from, to: n.to, centre: n.centre,
                     target: target(n.centre - lean, Double(n.to - n.from) * PitchTrack.frameSeconds, ctx), steady: n.steady)
        }
    }

    /// Cuts a stretch of singing into notes: the line of held pitches that stays closest to the voice, where every change of
    /// note has to earn its place. Vibrato swings around one note and never does, even when it's wide; a real note does.
    static func split(_ p: [Float]) -> [(from: Int, to: Int)] {
        let step = 0.25, change = 18.0   // a change costs as much as being a semitone off for 90 ms
        let least = 12                   // 60 ms
        guard let mn = p.min(), let mx = p.max() else { return [] }
        let low = Double(mn) - step
        let states = Int(((Double(mx) - low) / step).rounded(.up)) + 1
        var score = [Double](repeating: 0, count: states)
        var came = [Int16](repeating: 0, count: p.count * states)
        for i in 0..<p.count {
            var cheapest = 0
            for s in 1..<max(1, states) where score[s] < score[cheapest] { cheapest = s }
            let jump = score[cheapest] + change
            for s in 0..<states {
                came[i * states + s] = Int16(s)
                if i > 0 && jump < score[s] { score[s] = jump; came[i * states + s] = Int16(cheapest) }
                score[s] += min(3, abs(Double(p[i]) - low - Double(s) * step))
            }
        }
        var cuts = [p.count]
        var at = score.indices.min { score[$0] < score[$1] } ?? 0
        if p.count > 1 {
            for i in stride(from: p.count - 1, to: 0, by: -1) {
                let prev = Int(came[i * states + at])
                if prev == at { continue }
                at = prev
                cuts.append(i)
            }
        }
        cuts.append(0)
        cuts.reverse()
        var notes: [(from: Int, to: Int)] = []
        for k in 1..<cuts.count {
            let n = (from: cuts[k - 1], to: cuts[k])
            if let last = notes.last, n.to - n.from < least || last.to - last.from < least
                || abs(centre(p, n.from, n.to) - centre(p, last.from, last.to)) < 0.55 {
                notes[notes.count - 1] = (last.from, n.to)
            } else { notes.append(n) }
        }
        return notes
    }

    /// The middle pitch of a note, leaving out the slide in and the fall at the end when there's room.
    static func centre(_ p: [Float], _ from: Int, _ to: Int) -> Double {
        let trim = (to - from) / 5
        let mid = p[(from + trim)..<(to - trim)].sorted()
        return mid.isEmpty ? Double(p[from]) : Double(mid[mid.count / 2])
    }

    /// 1 for a held note, falling to 0 for a slide (which has no one pitch to correct to).
    static func steadiness(_ level: [Float], _ from: Int, _ to: Int) -> Double {
        let trim = (to - from) / 5
        let a = from + trim, n = max(1, to - from - 2 * trim)
        var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for i in a..<min(level.count, a + n) { lo = min(lo, level[i]); hi = max(hi, level[i]) }
        return min(max(1.6 - Double(hi - lo), 0), 1)
    }

    static func target(_ centre: Double, _ seconds: Double, _ ctx: TuneContext) -> Int {
        let near = Int(centre.rounded())
        let range = (near - 6)...(near + 6)
        // A held note sung squarely between the scale's notes is a choice (a blue note, a raised 7th), not a mistake.
        if !ctx.strict && seconds >= 0.2 && abs(centre - Double(near)) < 0.3 { return near }
        return range.filter(ctx.inScale).min { abs(Double($0) - centre) < abs(Double($1) - centre) } ?? near
    }

    // MARK: - Correction

    /// Semitones to move the take by, per frame. `pitch` and `notes` count from the reference pitch the singer chose.
    public static func correction(_ pitch: PitchTrack, _ notes: [SungNote], _ s: TuneSettings, _ ctx: TuneContext) -> [Float] {
        var o = [Float](repeating: 0, count: pitch.midi.count)
        let speed = min(max(s.speedMs, 0), TuneSettings.maxSpeedMs)
        let side = Int((speed / 2 / (PitchTrack.frameSeconds * 1000)).rounded())
        // Slow settings move a note as a whole; fast ones follow the voice inside it.
        let whole = min(max((speed - 20) / 130, 0), 1)
        for n in notes {
            let fix = s.fixes[n.from]
            if fix?.asSung == true { continue }
            let target = fix?.note ?? n.target
            // A slide has no one pitch to correct to, so gentle settings leave it.
            let weight = fix?.note != nil ? 1 : s.amount * (1 + (n.steady - 1) * min(max(speed / 40, 0), 1))
            let sung = Array(pitch.midi[n.from..<n.to])
            var follow = smooth(sung, side)
            if side < pastVibrato && s.vibrato > 0 {
                let past = smooth(sung, pastVibrato)
                for i in follow.indices { follow[i] = past[i] + Float(1 - s.vibrato) * (follow[i] - past[i]) }
            }
            var step: Int?
            for i in follow.indices {
                var to = target
                if speed < stepsBelowMs && fix?.note == nil && abs(Double(follow[i]) - Double(target)) > 1.2 {
                    step = nearest(Double(follow[i]), step, ctx) ?? target
                    to = step!
                }
                let inside = (Double(follow[i]) - n.centre) * (1 - whole)
                o[n.from + i] = Float((Double(to) - n.centre - inside) * weight)
            }
        }
        return smoothVoiced(o, pitch, min(8, side / 2))
    }

    /// A gentler correction for the backing voices: they have to lock with each other, whatever the lead does.
    static func close(_ pitch: PitchTrack, _ notes: [SungNote], _ tune: Double) -> [Float] {
        let t = min(max(tune, 0), 1)
        var o = [Float](repeating: 0, count: pitch.midi.count)
        let inside = t * t
        let window = Int((30 - 24 * t).rounded())
        for n in notes {
            let level = smooth(Array(pitch.midi[n.from..<n.to]), window)
            for i in level.indices {
                let sung = n.centre + (Double(level[i]) - n.centre) * inside
                o[n.from + i] = Float(min(max(Double(n.target) - sung, -1.5), 1.5) * t * n.steady)
            }
        }
        return smoothVoiced(o, pitch, Int((8 - 6 * t).rounded()))
    }

    /// The closest allowed note, staying on the one before until the voice has clearly left it.
    static func nearest(_ at: Double, _ before: Int?, _ ctx: TuneContext) -> Int? {
        let near = Int(at.rounded())
        var best: Int?
        for n in (near - 6)...(near + 6) where ctx.inScale(n) {
            if best == nil || abs(Double(n) - at) < abs(Double(best!) - at) { best = n }
        }
        if let b = before, let x = best, abs(Double(b) - at) < abs(Double(x) - at) + 0.2 { return b }
        return best
    }

    /// How far the steady notes are from where they should be, in cents, longer notes counting more. Nil without any.
    public static func centsOff(_ notes: [SungNote]) -> Double? {
        var sum = 0.0, seconds = 0.0
        for n in notes where n.steady > 0.5 && n.seconds >= 0.1 {
            sum += min(100, 100 * abs(n.centre - Double(n.target))) * n.seconds
            seconds += n.seconds
        }
        return seconds > 0 ? sum / seconds : nil
    }

    // MARK: - Harmony

    /// The backing voices, sung by the singer's own take.
    public static func backing(_ shifter: VoiceShifter, rate: Int, pitch: PitchTrack, notes: [SungNote], style: HarmonyStyle, ctx: TuneContext) -> [HarmonyVoice] {
        if style == .none || notes.isEmpty { return [] }
        let gate = harmonyGate(pitch)
        let near = close(pitch, notes, 0.8)
        func voice(_ move: [Float], _ pan: Double, _ delayMs: Double, _ seed: Int) -> HarmonyVoice {
            let y = shifter.shift({ t in Double(read(near, t) + read(move, t)) + wander(t, seed) }, through: 0.3)
            return HarmonyVoice(samples: place(y, gate, rate, delayMs / 1000), pan: pan)
        }
        func line(_ above: Bool) -> [Float] { smooth(expand(harmony(notes, ctx, above: above), pitch.midi.count), 5) }
        let still = [Float](repeating: 0, count: pitch.midi.count)
        switch style {
        case .double: return [voice(still, -0.7, 17, 1), voice(still, 0.7, 26, 2)]
        case .high: return [voice(line(true), 0.35, 12, 3)]
        case .low: return [voice(line(false), -0.35, 14, 4)]
        default: return [voice(line(true), 0.55, 12, 3), voice(line(false), -0.55, 16, 4)]
        }
    }

    /// The harmony for each note, as semitones from the lead's note: the scale a third or so away, moving as little as it can.
    static func harmony(_ notes: [SungNote], _ ctx: TuneContext, above: Bool) -> [(from: Int, to: Int, move: Int)] {
        var o: [(from: Int, to: Int, move: Int)] = []
        var last: Int?
        var lastEnd = 0
        for n in notes {
            if let _ = last, Double(n.from - lastEnd) * PitchTrack.frameSeconds > 1 { last = nil }   // a new phrase
            var best = 0, bestCost = Double.greatestFiniteMagnitude
            for iv in 3...9 {
                let note = n.target + (above ? iv : -iv)
                if !ctx.inScale(note) { continue }
                var cost: Double
                switch iv { case 3, 4: cost = 0; case 5: cost = 0.3; case 6: cost = 0.8; case 7: cost = 0.5; default: cost = 0.35 }
                if let l = last { cost += 0.07 * Double(abs(note - l)) }
                if cost < bestCost { bestCost = cost; best = note }
            }
            if bestCost == .greatestFiniteMagnitude { best = n.target + (above ? 4 : -3) }
            o.append((n.from, n.to, best - n.target))
            last = best
            lastEnd = n.to
        }
        return o
    }

    /// A move per frame; gaps between notes hold the nearest one, so a voice never slides through silence.
    static func expand(_ line: [(from: Int, to: Int, move: Int)], _ frames: Int) -> [Float] {
        var o = [Float](repeating: 0, count: frames)
        for k in line.indices {
            let until = k + 1 < line.count ? line[k + 1].from : frames
            var f = k == 0 ? 0 : line[k].from
            while f < until && f < frames { o[f] = Float(line[k].move); f += 1 }
        }
        return o
    }

    /// 1 where the backing voices sing, with a little room for consonants.
    static func harmonyGate(_ pitch: PitchTrack) -> [Float] {
        let room = 24   // 120 ms
        var o = [Float](repeating: 0, count: pitch.midi.count)
        for v in pitch.voiced() {
            let a = max(0, v.from - room), b = min(o.count, v.to + room)
            for i in a..<b { o[i] = 1 }
        }
        return smooth(o, 4)
    }

    /// A few cents of slow drift, so a copy sounds like another take and not a machine.
    static func wander(_ t: Double, _ seed: Int) -> Double {
        let s = Double(seed)
        return 0.05 * sin(2 * .pi * (0.31 + 0.07 * s) * t + s) + 0.03 * sin(2 * .pi * (0.83 + 0.05 * s) * t + 2.4 * s)
    }

    static func place(_ y: [Float], _ gate: [Float], _ rate: Int, _ delay: Double) -> [Float] {
        var o = [Float](repeating: 0, count: y.count)
        let d = Int(delay * Double(rate))
        if d < y.count { for i in d..<y.count { o[i] = y[i - d] * read(gate, Double(i - d) / Double(rate)) } }
        return o
    }

    // MARK: - Curves

    public static func read(_ curve: [Float], _ seconds: Double) -> Float {
        if curve.isEmpty { return 0 }
        let f = min(max(seconds / PitchTrack.frameSeconds, 0), Double(curve.count - 1))
        let i = Int(f)
        return curve[i] + (curve[min(i + 1, curve.count - 1)] - curve[i]) * Float(f - Double(i))
    }

    /// Average over `side` frames each way (fewer at the ends).
    static func smooth(_ v: [Float], _ side: Int) -> [Float] {
        if side <= 0 || v.isEmpty { return v }
        var sum = [Double](repeating: 0, count: v.count + 1)
        for i in 0..<v.count { sum[i + 1] = sum[i] + Double(v[i]) }
        var o = [Float](repeating: 0, count: v.count)
        for i in 0..<v.count {
            let a = max(0, i - side), b = min(v.count, i + side + 1)
            o[i] = Float((sum[b] - sum[a]) / Double(b - a))
        }
        return o
    }

    static func smoothVoiced(_ v: [Float], _ pitch: PitchTrack, _ side: Int) -> [Float] {
        var o = v
        for s in pitch.voiced() {
            let part = smooth(Array(v[s.from..<s.to]), side)
            for i in part.indices { o[s.from + i] = part[i] }
        }
        return o
    }
}
