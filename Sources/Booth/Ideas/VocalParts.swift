import Foundation

/// Finds the song's parts in the vocal itself: the tune that comes back, sung with the most energy, is the chorus.
/// When nothing repeats, falls back to VocalForm's 8-bar blocks. A port of VocalParts.cs.
enum VocalParts {
    static let block = 4       // bars compared at a time
    static let slots = 8       // pitch readings per bar (one per eighth note)
    static let same = 0.62     // share of readings that must match for two blocks to be the same tune

    struct Result { var sections: [Section]; var found: Bool }

    /// `offset` is where the take starts in the song, in seconds; `lead` the bars before the first sung bar.
    static func find(_ a: VocalAnalysis, barSeconds: Double, offset: Double, lead: Int, lastSungBar: Int) -> Result {
        let fallback = Result(sections: VocalForm.sections(leadBars: lead, lastSungBar: lastSungBar), found: false)
        let first = max(1, lead) + 1
        let bars = lastSungBar - first + 1
        if bars < block * 3 || a.pitch.isEmpty { return fallback }

        var starts: [(bar: Int, bars: Int)] = []
        var b = first
        while b <= lastSungBar { starts.append((b, min(block, lastSungBar - b + 1))); b += block }
        if starts.count > 1 && starts[starts.count - 1].bars < 3 {
            // fold a short tail into the block before it
            starts[starts.count - 2].bars += starts[starts.count - 1].bars
            starts.removeLast()
        }
        let blocks = starts.map { read(a, bar: $0.bar, bars: $0.bars, barSeconds: barSeconds, offset: offset) }

        // Blocks that share a tune get the same group.
        var group = Array(blocks.indices)
        for i in blocks.indices {
            for j in 0..<i where alike(blocks[i], blocks[j]) >= same { group[i] = group[j]; break }
        }

        let sung = blocks.indices.filter { blocks[$0].voiced >= 0.15 }
        if sung.isEmpty { return fallback }
        func strength(_ ix: [Int]) -> Double {
            let n = Double(ix.count)
            return ix.reduce(0) { $0 + blocks[$1].levelDb } / n / 3 + ix.reduce(0) { $0 + blocks[$1].height } / n / 3
        }
        var groups: [Int: [Int]] = [:]
        var order: [Int] = []
        for i in sung {
            if groups[group[i]] == nil { order.append(group[i]) }
            groups[group[i], default: []].append(i)
        }
        let everything = strength(sung)
        // The chorus comes back at least once with something else in between, and isn't sung weaker than the rest.
        let chorus = order.compactMap { k -> (key: Int, score: Double)? in
            let g = groups[k]!
            guard g.count >= 2, g.count < sung.count, g.max()! - g.min()! > g.count - 1 else { return nil }
            let s = strength(g) - everything
            return s > 0 ? (k, s) : nil
        }.sorted { ($0.score, -$0.key) > ($1.score, -$1.key) }.first?.key
        guard let chorus else { return fallback }

        var sections = [Section(name: "Intro", startBar: 1, bars: first - 1, kind: .intro)]
        var verses = 0, choruses = 0
        var i = 0
        while i < blocks.count {
            let isChorus = group[i] == chorus
            var len = starts[i].bars
            var k = i + 1
            while k < blocks.count && (group[k] == chorus) == isChorus && len + starts[k].bars <= 16 { len += starts[k].bars; k += 1 }
            let n: Int
            if isChorus { choruses += 1; n = choruses } else { verses += 1; n = verses }
            let name = isChorus ? "Chorus" : "Verse"
            sections.append(Section(name: n == 1 ? name : "\(name) \(n)", startBar: starts[i].bar, bars: len, kind: isChorus ? .chorus : .verse))
            i = k
        }
        sections.append(Section(name: "Outro", startBar: sections[sections.count - 1].endBar, bars: 2, kind: .outro))
        return Result(sections: sections, found: true)
    }

    struct Reading { var notes: [Double]; var voiced: Double; var levelDb: Double; var height: Double }

    static func read(_ a: VocalAnalysis, bar: Int, bars: Int, barSeconds: Double, offset: Double) -> Reading {
        var notes = [Double](repeating: .nan, count: block * slots)
        var energy = 0.0, height = 0.0
        var voiced = 0, all = 0
        for s in 0..<(bars * slots) {
            let t = Double(bar - 1) * barSeconds + Double(s) * barSeconds / Double(slots) - offset
            let f0 = Int(t / a.frameSeconds), f1 = Int((t + barSeconds / Double(slots)) / a.frameSeconds)
            var here: [Float] = []
            let lo = max(0, f0), hi = min(a.pitch.count, f1)
            if lo < hi {
                for f in lo..<hi {
                    all += 1
                    guard let p = a.pitch[f] else { continue }
                    here.append(p)
                    energy += Double(a.energy[f]) * Double(a.energy[f])
                    height += Double(p)
                    voiced += 1
                }
            }
            if s < notes.count && here.count * 3 >= f1 - f0 && !here.isEmpty { here.sort(); notes[s] = Double(here[here.count / 2]) }
        }
        return Reading(notes: notes, voiced: all == 0 ? 0 : Double(voiced) / Double(all),
                       levelDb: voiced == 0 ? -60 : 10 * log10(max(energy / Double(voiced), 1e-9)), height: voiced == 0 ? 0 : height / Double(voiced))
    }

    /// Share of the readings that land on the same note (either may be an octave apart), allowing one reading of timing slip.
    static func alike(_ x: Reading, _ y: Reading) -> Double {
        if x.voiced < 0.15 || y.voiced < 0.15 { return 0 }
        var best = 0.0
        for slip in [0, -1, 1] {
            var same = 0, seen = 0
            for i in x.notes.indices {
                let j = i + slip
                if j < 0 || j >= y.notes.count { continue }
                let nx = x.notes[i].isNaN, ny = y.notes[j].isNaN
                if nx && ny { continue }
                seen += 1
                if nx || ny { continue }
                let d = abs(x.notes[i] - y.notes[j]).truncatingRemainder(dividingBy: 12)
                if min(d, 12 - d) <= 0.8 { same += 1 }
            }
            if seen >= slots { best = max(best, Double(same) / Double(seen)) }
        }
        return best
    }

    /// The part to audition: about `seconds` of whole bars with the most singing and energy, better still if a chorus arrives in it.
    static func strongest(_ a: VocalAnalysis, _ sections: [Section], barSeconds: Double, offset: Double, seconds: Double = 24) -> (start: Double, length: Double) {
        let total = sections.reduce(0) { $0 + $1.bars }
        let bars = min(max(1, total), max(1, Int((seconds / barSeconds).rounded())))
        var voiced = [Double](repeating: 0, count: total), level = [Double](repeating: 0, count: total)
        for b in 0..<total {
            let f0 = max(0, Int((Double(b) * barSeconds - offset) / a.frameSeconds))
            let f1 = min(a.pitch.count, Int((Double(b + 1) * barSeconds - offset) / a.frameSeconds))
            var e = 0.0, n = 0
            if f0 < f1 { for f in f0..<f1 where a.pitch[f] != nil { n += 1; e += Double(a.energy[f]) * Double(a.energy[f]) } }
            voiced[b] = f1 > f0 ? Double(n) / Double(f1 - f0) : 0
            level[b] = n == 0 ? 0 : sqrt(e / Double(n))
        }
        let loudest = max(level.max() ?? 0, 1e-9)
        var best = 0, bestScore = -Double.greatestFiniteMagnitude
        var s = 0
        while s + bars <= total {
            var score = 0.0
            for b in s..<(s + bars) { score += voiced[b] + level[b] / loudest * 0.7 }
            score /= Double(bars)
            // Hearing the band lift into a chorus says the most about an idea.
            if sections.contains(where: { $0.kind == .chorus && Double($0.startBar - 1 - s) >= Double(bars) / 4 && Double($0.startBar - 1 - s) <= Double(bars) * 0.6 }) { score += 0.35 }
            if score > bestScore + 1e-9 { bestScore = score; best = s }
            s += 1
        }
        return (Double(best) * barSeconds, Double(bars) * barSeconds)
    }
}
