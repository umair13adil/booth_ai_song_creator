import BoothSound
import Foundation

struct BreakdownError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Breaks a finished track down the way a DJ listens to one: the tempo and bar grid, the key, where each part starts and
/// how big it is, what the drums do, and how much the drums, the bass and the rest each carry. Everything is measured;
/// nothing of the track (its notes, melody or sound) is kept, only these numbers. A port of the Windows app's
/// TrackAnalyzer.cs.
enum TrackAnalyzer {
    static let rate = VocalAnalyzer.rate
    static let win = 2048, hop = 256
    /// Analysis bins kept: up to 5 kHz (the analysis signal is low-passed there).
    static let bins = Int(5000 * Double(win) / rate)
    static let frameSeconds = Double(hop) / rate
    /// Where in a frame's window a hit shows most.
    static let lead = 0.75 * Double(win)

    static func hz(_ bin: Int) -> Double { Double(bin) * rate / Double(win) }
    static func bin(_ hz: Double) -> Int { Int((hz * Double(win) / rate).rounded()) }

    /// The track at the analysis rate, in mono, with nothing above 5 kHz.
    static func toAnalysisRate(_ b: AudioBuffer) -> [Float] {
        var mono = b.mono()
        if b.sampleRate == Int(rate) { return mono }
        Biquad.lowPass(Double(b.sampleRate), 5000).process(&mono)
        Biquad.lowPass(Double(b.sampleRate), 5000).process(&mono)
        return Resampler.convert(mono, from: b.sampleRate, to: Int(rate))
    }

    static func analyze(_ track: AudioBuffer, name: String, cancelled: () -> Bool = { false }) throws -> TrackProfile {
        if track.seconds < 8 { throw BreakdownError(message: "That track is too short to break down. Bring at least 8 seconds of music.") }
        if track.peak() < 0.001 { throw BreakdownError(message: "That track is silent. Pick another one.") }
        let x = toAnalysisRate(track)
        if cancelled() { throw CancellationError() }
        let s = spectrum(x)
        let hats = hatOnsets(track, s.frames)
        if cancelled() { throw CancellationError() }

        // Tempo and bar grid.
        guard let tempo = VocalAnalyzer.tempoGuesses(s.flux, frameRate: 1 / frameSeconds).first else {
            throw BreakdownError(message: "Booth couldn't find a steady beat in that track.")
        }
        let beat = 60 / tempo.bpm
        // A hit shows most in the frame whose window it enters a quarter of the way in (where the Hann window rises fastest).
        let firstBeat = tempo.firstBeat + (lead - Double(hop) / 2) / rate
        let bar = 4 * beat
        let down = downbeat(s, firstBeat, beat, track.seconds)
        var firstBar = firstBeat + Double(down) * beat
        while firstBar - bar > -0.05 { firstBar -= bar }
        if firstBar < 0 && firstBar > -0.08 { firstBar = 0 }
        if firstBar < 0 { firstBar += bar }
        // A last bar counts when most of it is there.
        let bars = max(1, Int(((track.seconds - firstBar) / bar + 0.25).rounded(.down)))

        // One row of numbers per bar.
        let gate = hatGate(hats)
        let rows = (0..<bars).map { barRow(s, hats, gate, firstBar + Double($0) * bar, bar) }
        let energy = normalized(rows.map { 20 * log10($0.rms + 1e-6) })
        let key = beatKey(x) ?? fallbackKey(s)
        let groove = self.groove(s, hats, gate, firstBar, beat, bars)
        let layers = self.layers(s)
        let loud = rows.indices.filter { energy[$0] > 0.3 }.map { rows[$0].centroid }
        let brightness = max(0, min(1, ((loud.isEmpty ? 1000 : loud.reduce(0, +) / Double(loud.count)) - 300) / 1500))
        let bpc = barsPerChord(rows, energy)
        if cancelled() { throw CancellationError() }

        let sections = self.sections(rows, energy, firstBar, bar, groove, layers)
        let styles = styleGuesses(tempo.bpm, groove, layers, brightness)
        return TrackProfile(name: name, seconds: track.seconds, bpm: (tempo.bpm * 10).rounded() / 10, tempoConfidence: tempo.confidence,
                            firstBar: firstBar, bars: bars, key: key, sections: sections, layers: layers, groove: groove,
                            brightness: brightness, barsPerChord: bpc, barEnergy: energy.map { ($0 * 1000).rounded() / 1000 }, styles: styles)
    }

    /// The key of a finished beat, from how strong each of the twelve notes is in it. Nil when no key stands out.
    static func beatKey(_ x: [Float]) -> MusicalKey? {
        let g = VocalAnalyzer.keyGuesses(BeatChroma.histogram(x, rate: rate))
        guard g.count >= 2, g[0].score > 0.6, g[0].score - g[1].score > 0.03 else { return nil }
        return g[0].key
    }

    // MARK: - The spectrum

    final class Spec {
        var frames = 0
        var rms: [Float] = [], flux: [Float] = [], lowFlux: [Float] = [], snareFlux: [Float] = []
        /// Energy per frame: percussive, harmonic below 150 Hz (bass), harmonic above (the rest).
        var perc: [Float] = [], bass: [Float] = [], music: [Float] = []
        var centroid: [Float] = []
        var chroma: [[Float]] = []
    }

    /// Results that many threads fill at once, each its own slots.
    final class Rows<T>: @unchecked Sendable {
        private let p: UnsafeMutablePointer<T>
        let count: Int
        init(_ n: Int, _ x: T) { count = n; p = .allocate(capacity: max(1, n)); p.initialize(repeating: x, count: max(1, n)) }
        deinit { p.deinitialize(count: max(1, count)); p.deallocate() }
        subscript(i: Int) -> T {
            get { p[i] }
            set { p[i] = newValue }
        }
        var v: [T] { Array(UnsafeBufferPointer(start: p, count: count)) }
    }

    static func spectrum(_ x: [Float]) -> Spec {
        let frames = max(1, (x.count - win) / hop)
        let window = (0..<win).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(win)) }
        let magRows = Rows<[Float]>(frames, [])
        let rmsRows = Rows<Float>(frames, 0)
        let chunk = 256
        DispatchQueue.concurrentPerform(iterations: (frames + chunk - 1) / chunk) { c in
            let fft = FastFFT(win)
            var re = [Double](repeating: 0, count: win), im = [Double](repeating: 0, count: win)
            for f in (c * chunk)..<min(frames, (c + 1) * chunk) {
                let p = f * hop
                var e = 0.0
                for i in 0..<win {
                    let v = p + i < x.count ? Double(x[p + i]) : 0
                    e += v * v
                    re[i] = v * window[i]
                    im[i] = 0
                }
                rmsRows[f] = Float(sqrt(e / Double(win)))
                fft.transform(&re, &im)
                var m = [Float](repeating: 0, count: bins)
                for k in 0..<bins { m[k] = Float(sqrt(re[k] * re[k] + im[k] * im[k])) }
                magRows[f] = m
            }
        }
        let mag = magRows.v
        // A short time median keeps the bass notes harmonic; a wide frequency median catches the hits.
        let pmask = Hpss.percussiveMask(mag, timeK: 17, freqK: 17)
        let low = bin(150), snareLo = bin(150), snareHi = bin(2500), chromaLo = bin(55), chromaHi = bin(1760)
        let pcOf = (0..<bins).map { k in k < 1 ? -1 : ((Int((69 + 12 * log2(hz(k) / 440)).rounded()) % 12) + 12) % 12 }

        let s = Spec()
        s.frames = frames
        s.rms = rmsRows.v
        let out = Rows<(Float, Float, Float, Float, Float, Float, Float, [Float])>(frames, (0, 0, 0, 0, 0, 0, 0, []))
        DispatchQueue.concurrentPerform(iterations: (frames + chunk - 1) / chunk) { c in
            for f in (c * chunk)..<min(frames, (c + 1) * chunk) {
                let m = mag[f], prev = f > 0 ? mag[f - 1] : m
                let pm = pmask[f], pmPrev = f > 0 ? pmask[f - 1] : pm
                var flux = 0.0, lowFlux = 0.0, snare = 0.0, perc = 0.0, bass = 0.0, music = 0.0, num = 0.0, den = 0.0
                var chroma = [Float](repeating: 0, count: 12)
                for k in 1..<bins {
                    let mk = Double(m[k])
                    let d = log(1 + 100 * mk) - log(1 + 100 * Double(prev[k]))
                    if d > 0 { flux += d; if k < low { lowFlux += d } }
                    if k >= snareLo && k < snareHi {
                        let dp = log(1 + 100 * mk * Double(pm[k])) - log(1 + 100 * Double(prev[k]) * Double(pmPrev[k]))
                        if dp > 0 { snare += dp }
                    }
                    let e = mk * mk, pe = e * Double(pm[k]), he = e - pe
                    perc += pe
                    if k < low { bass += he } else { music += he }
                    num += hz(k) * mk
                    den += mk
                    if k >= chromaLo && k <= chromaHi { chroma[pcOf[k]] += Float(sqrt(max(0, he))) }
                }
                out[f] = (Float(flux), Float(lowFlux), Float(snare), Float(perc), Float(bass), Float(music), Float(den > 0 ? num / den : 0), chroma)
            }
        }
        let o = out.v
        s.flux = o.map(\.0); s.lowFlux = o.map(\.1); s.snareFlux = o.map(\.2)
        s.perc = o.map(\.3); s.bass = o.map(\.4); s.music = o.map(\.5); s.centroid = o.map(\.6); s.chroma = o.map(\.7)
        return s
    }

    /// Hi-hat and cymbal hits, from the track at its own rate (the analysis signal stops at 5 kHz): one value per analysis
    /// frame, the rise in energy above 6 kHz.
    static func hatOnsets(_ track: AudioBuffer, _ frames: Int) -> [Float] {
        var onset = [Float](repeating: 0, count: frames)
        let r = track.sampleRate
        guard r >= 16000 else { return onset }
        var mono = track.mono()
        Biquad.highPass(Double(r), 6000).process(&mono)
        Biquad.highPass(Double(r), 6000).process(&mono)
        let step = Double(hop) * Double(r) / rate
        var prev = 0.0
        for f in 0..<frames {
            let at = Int((Double(f * hop) + lead) * Double(r) / rate)
            let n = Int(step)
            var e = 0.0
            var i = 0
            while i < n && at + i < mono.count { let v = Double(mono[at + i]); e += v * v; i += 1 }
            let v = log(1 + 1000 * sqrt(e / Double(max(1, n))))
            onset[f] = Float(max(0, v - prev))
            prev = v
        }
        return onset
    }

    static func frameAt(_ seconds: Double, _ frames: Int) -> Int {
        max(0, min(frames - 1, Int(((seconds * rate - Double(win) / 2) / Double(hop)).rounded())))
    }
    static func onsetFrameAt(_ seconds: Double, _ frames: Int) -> Int {
        max(0, min(frames - 1, Int(((seconds * rate - lead) / Double(hop)).rounded())))
    }

    /// The strongest value within a frame of `seconds`.
    static func at(_ series: [Float], _ seconds: Double) -> Double {
        let f = onsetFrameAt(seconds, series.count)
        var v: Float = 0
        for i in max(0, f - 1)...min(series.count - 1, f + 1) { v = max(v, series[i]) }
        return Double(v)
    }

    // MARK: - Bars

    /// Which beat of the first four starts a bar: kicks land there, and the chords change there.
    static func downbeat(_ s: Spec, _ firstBeat: Double, _ beat: Double, _ seconds: Double) -> Int {
        let lowMean = max(1e-9, Double(s.lowFlux.reduce(0, +)) / Double(max(1, s.lowFlux.count)))
        var best = -Double.greatestFiniteMagnitude, pick = 0
        for p in 0..<4 {
            var score = 0.0, n = 0
            var t = firstBeat + Double(p) * beat
            while t + beat < seconds {
                score += at(s.lowFlux, t) / lowMean + 1.5 * chordChange(s, t, beat)
                n += 1
                t += 4 * beat
            }
            if n > 0 && score / Double(n) > best { best = score / Double(n); pick = p }
        }
        return pick
    }

    /// How different the notes are in the beat after `t` from the beat before it, 0...1.
    static func chordChange(_ s: Spec, _ t: Double, _ beat: Double) -> Double {
        1 - cosine(chromaOver(s, t - beat, t), chromaOver(s, t, t + beat))
    }

    static func chromaOver(_ s: Spec, _ from: Double, _ to: Double) -> [Double] {
        var c = [Double](repeating: 0, count: 12)
        let a = frameAt(max(0, from), s.frames), b = frameAt(max(0, to), s.frames)
        for f in a..<max(a + 1, b) { for i in 0..<12 { c[i] += Double(s.chroma[f][i]) } }
        return c
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var ab = 0.0, aa = 0.0, bb = 0.0
        for i in a.indices { ab += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i] }
        return aa <= 0 || bb <= 0 ? 1 : ab / sqrt(aa * bb)
    }

    struct Row {
        var rms, perc, bass, music, centroid, hats: Double
        var chroma: [Double]
        var total: Double { perc + bass + music }
        var percShare: Double { total > 0 ? perc / total : 0 }
        var bassShare: Double { total > 0 ? bass / total : 0 }
    }

    static func barRow(_ s: Spec, _ hats: [Float], _ hatGate: Float, _ start: Double, _ bar: Double) -> Row {
        let a = frameAt(start, s.frames), b = max(a + 1, frameAt(start + bar, s.frames))
        var rms = 0.0, perc = 0.0, bass = 0.0, music = 0.0, cen = 0.0, hatHits = 0.0
        var chroma = [Double](repeating: 0, count: 12)
        for f in a..<b {
            rms += Double(s.rms[f]) * Double(s.rms[f])
            perc += Double(s.perc[f]); bass += Double(s.bass[f]); music += Double(s.music[f]); cen += Double(s.centroid[f])
            if hats[f] > hatGate && (f == 0 || hats[f] >= hats[f - 1]) && (f + 1 >= hats.count || hats[f] > hats[f + 1]) { hatHits += 1 }
            for i in 0..<12 { chroma[i] += Double(s.chroma[f][i]) }
        }
        let n = Double(b - a)
        let sum = chroma.reduce(0, +)
        if sum > 0 { for i in 0..<12 { chroma[i] /= sum } }
        return Row(rms: sqrt(rms / n), perc: perc / n, bass: bass / n, music: music / n, centroid: cen / n, hats: hatHits / 4, chroma: chroma)
    }

    /// A hit stands clearly above the hats' usual rise.
    static func hatGate(_ hats: [Float]) -> Float {
        guard !hats.isEmpty else { return 0.02 }
        let mean = Double(hats.reduce(0, +)) / Double(hats.count)
        let sd = sqrt(hats.reduce(0.0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(hats.count))
        return Float(max(0.02, mean + 1.2 * sd))
    }

    /// Each bar's loudness in dB mapped to 0...1, from the quiet end of the track (5%) to the loud end (95%).
    static func normalized(_ db: [Double]) -> [Double] {
        let sorted = db.sorted()
        let lo = sorted[Int(0.05 * Double(sorted.count - 1))], hi = sorted[Int(0.95 * Double(sorted.count - 1))]
        let span = max(4, hi - lo)
        return db.map { max(0, min(1, ($0 - lo) / span)) }
    }

    static func fallbackKey(_ s: Spec) -> MusicalKey? {
        var hist = [Double](repeating: 0, count: 12)
        for c in s.chroma { for i in 0..<12 { hist[i] += Double(c[i]) } }
        let g = VocalAnalyzer.keyGuesses(hist)
        guard g.count >= 2, g[0].score > 0.5, g[0].score - g[1].score > 0.02 else { return nil }
        return g[0].key
    }

    static func barsPerChord(_ rows: [Row], _ energy: [Double]) -> Double {
        var changes = 0, counted = 0
        for i in rows.indices.dropFirst() where energy[i] >= 0.2 && energy[i - 1] >= 0.2 {
            counted += 1
            if 1 - cosine(rows[i].chroma, rows[i - 1].chroma) > 0.12 { changes += 1 }
        }
        return counted == 0 ? 4 : (max(0.5, min(8, Double(counted) / Double(max(1, changes)))) * 2).rounded() / 2
    }

    // MARK: - Groove and layers

    static func groove(_ s: Spec, _ hats: [Float], _ gate: Float, _ firstBar: Double, _ beat: Double, _ bars: Int) -> TrackGroove {
        var snare3 = 0.0, snare24 = 0.0, straight = 0.0, swung = 0.0, hatCount = 0.0, hits = 0.0
        var beats = 0, drumBars = 0, fourBars = 0
        let fluxMean = Double(s.flux.reduce(0, +)) / Double(max(1, s.flux.count))
        let fluxGate = fluxMean + sqrt(s.flux.reduce(0.0) { $0 + (Double($1) - fluxMean) * (Double($1) - fluxMean) } / Double(max(1, s.flux.count)))
        let lowPeak = Double(s.lowFlux.max() ?? 0)
        for b in 0..<bars {
            let t0 = firstBar + Double(b) * 4 * beat
            if t0 + 4 * beat > Double(s.frames) * frameSeconds { break }
            // A bar has a kick on every beat when each beat has a clear low hit and the offbeats don't.
            let on = (0..<4).map { at(s.lowFlux, t0 + Double($0) * beat) }
            let off = (0..<4).map { at(s.lowFlux, t0 + (Double($0) + 0.5) * beat) }.reduce(0, +) / 4
            if (on.max() ?? 0) > 0.15 * lowPeak {
                drumBars += 1
                if (on.min() ?? 0) > 1.6 * off && (on.min() ?? 0) > 0.1 * lowPeak { fourBars += 1 }
            }
            snare3 += at(s.snareFlux, t0 + 2 * beat)
            snare24 += (at(s.snareFlux, t0 + beat) + at(s.snareFlux, t0 + 3 * beat)) / 2
            for q in 0..<4 {
                let t = t0 + Double(q) * beat
                straight += at(s.flux, t + beat / 2)
                swung += at(s.flux, t + beat * 2 / 3)
                let a = onsetFrameAt(t, s.frames), e = onsetFrameAt(t + beat, s.frames)
                var f = max(1, a)
                while f < e && f + 1 < s.frames {
                    if hats[f] > gate && hats[f] >= hats[f - 1] && hats[f] > hats[f + 1] { hatCount += 1 }
                    if Double(s.flux[f]) > fluxGate && s.flux[f] >= s.flux[f - 1] && s.flux[f] > s.flux[f + 1] { hits += 1 }
                    f += 1
                }
                beats += 1
            }
        }
        guard beats > 0 else { return TrackGroove() }
        let four = drumBars > 0 && Double(fourBars) >= 0.6 * Double(drumBars)
        // Hats are counted where there are drums.
        let drumBeats = Double(max(4, drumBars * 4))
        return TrackGroove(fourOnTheFloor: four, halfTime: !four && snare3 > 1.4 * snare24,
                           hatsPerBeat: (hatCount / drumBeats * 10).rounded() / 10,
                           swing: (max(0, min(1, (swung / max(1e-9, swung + straight) - 0.5) * 2.5)) * 100).rounded() / 100,
                           busyness: (hits / drumBeats * 10).rounded() / 10)
    }

    static func layers(_ s: Spec) -> TrackLayers {
        let p = s.perc.reduce(0.0) { $0 + Double($1) }, b = s.bass.reduce(0.0) { $0 + Double($1) }, m = s.music.reduce(0.0) { $0 + Double($1) }
        let t = p + b + m
        guard t > 0 else { return .none }
        return TrackLayers(drums: (p / t * 1000).rounded() / 1000, bass: (b / t * 1000).rounded() / 1000, music: (m / t * 1000).rounded() / 1000)
    }

    // MARK: - Sections

    static func sections(_ rows: [Row], _ energy: [Double], _ firstBar: Double, _ bar: Double, _ groove: TrackGroove, _ layers: TrackLayers) -> [TrackSection] {
        let feats = features(rows, energy)
        let cuts = boundaries(feats, rows.count)
        let spans = (0..<(cuts.count - 1)).map { (start: cuts[$0], bars: cuts[$0 + 1] - cuts[$0]) }
        let means = spans.map { mean(feats, $0.start, $0.start + $0.bars) }
        func avg(_ v: ArraySlice<Double>) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        let e = spans.map { avg(energy[$0.start..<($0.start + $0.bars)]) }
        let letters = self.letters(means, e)
        let maxE = e.max() ?? 1
        let drumsLevel = spans.map { sp in avg(rows[sp.start..<(sp.start + sp.bars)].map(\.perc)[...]) }
        let bassLevel = spans.map { sp in avg(rows[sp.start..<(sp.start + sp.bars)].map(\.bass)[...]) }
        let maxDrums = max(1e-12, drumsLevel.max() ?? 0), maxBass = max(1e-12, bassLevel.max() ?? 0)
        let rising = spans.map { slope(energy, $0.start, $0.bars) > 0.015 }

        var parts = [TrackPart](repeating: .verse, count: spans.count)
        let median = e.sorted()[e.count / 2]
        var body = Array(spans.indices)
        func quietEdge(_ i: Int) -> Bool {
            e[i] < 0.6 * maxE || (spans[i].bars <= 16 && e[i] < 0.75 * maxE) || (spans[i].bars <= 8 && e[i] < median)
        }
        if spans.count >= 3 && quietEdge(0) { parts[0] = .intro; body.removeAll { $0 == 0 } }
        let last = spans.count - 1
        if spans.count >= 3 && quietEdge(last) { parts[last] = .outro; body.removeAll { $0 == last } }
        if !body.isEmpty {
            let groups = Dictionary(grouping: body, by: { letters[$0] })
            let big = groups.max { a, b in
                let sa = a.value.map { e[$0] }.reduce(0, +) / Double(a.value.count) + 0.05 * Double(a.value.count)
                let sb = b.value.map { e[$0] }.reduce(0, +) / Double(b.value.count) + 0.05 * Double(b.value.count)
                return sa != sb ? sa < sb : (body.firstIndex { letters[$0] == a.key } ?? 0) > (body.firstIndex { letters[$0] == b.key } ?? 0)
            }!.key
            let dance = groove.fourOnTheFloor || (groove.hatsPerBeat >= 3.5 && layers.bass > 0.25)
            let bigOnes = body.filter { letters[$0] == big }
            let chorusE = bigOnes.map { e[$0] }.reduce(0, +) / Double(bigOnes.count)
            for i in bigOnes where e[i] >= 0.8 * chorusE { parts[i] = dance ? .drop : .chorus }
            var choruses = 0
            for i in body {
                if parts[i] == .chorus || parts[i] == .drop { choruses += 1; continue }
                let next: TrackPart = i + 1 < parts.count ? parts[i + 1] : .outro
                let leadsIn = next == .chorus || next == .drop || (i + 1 < letters.count && letters[i + 1] == big)
                let low = e[i] < 0.55 * chorusE || drumsLevel[i] < 0.25 * maxDrums
                if leadsIn && spans[i].bars <= 8 && rising[i] { parts[i] = .build }
                else if choruses > 0 && low { parts[i] = .breakdown }
                else if leadsIn && spans[i].bars <= 8 && i + 1 < e.count && e[i] < e[i + 1] { parts[i] = .build }
                else if choruses > 0 && letters.filter({ $0 == letters[i] }).count == 1 && i >= spans.count / 2 { parts[i] = .bridge }
            }
        }

        var counts: [TrackPart: Int] = [:]
        var out: [TrackSection] = []
        for i in spans.indices {
            let p = parts[i]
            counts[p, default: 0] += 1
            let many = parts.filter { $0 == p }.count > 1
            out.append(TrackSection(part: p, name: p.title + (many && counts[p]! > 1 ? " \(counts[p]!)" : ""), startBar: spans[i].start + 1,
                                    bars: spans[i].bars, startSeconds: ((firstBar + Double(spans[i].start) * bar) * 100).rounded() / 100,
                                    seconds: (Double(spans[i].bars) * bar * 100).rounded() / 100, energy: (e[i] / max(1e-9, maxE) * 1000).rounded() / 1000,
                                    letter: letters[i], drums: drumsLevel[i] >= 0.25 * maxDrums, bass: bassLevel[i] >= 0.25 * maxBass, rising: rising[i]))
        }
        return out
    }

    /// Per bar: the notes, how loud, how much is drums and bass, how bright, the hats. Each scaled so they count alike.
    static func features(_ rows: [Row], _ energy: [Double]) -> [[Double]] {
        var raw = rows.indices.map { i -> [Double] in
            let r = rows[i]
            return r.chroma + [energy[i] * 3, r.percShare, r.bassShare, r.hats / 4, r.centroid / 3000]
        }
        let dims = raw[0].count
        let weight = [Double](repeating: 0.6, count: 12) + [3, 2, 2, 1, 1]
        for d in 12..<dims {
            let mean = raw.reduce(0.0) { $0 + $1[d] } / Double(raw.count)
            let sd = sqrt(raw.reduce(0.0) { $0 + ($1[d] - mean) * ($1[d] - mean) } / Double(raw.count))
            for i in raw.indices { raw[i][d] = sd > 1e-9 ? (raw[i][d] - mean) / sd * weight[d] / 3 : 0 }
        }
        // Chroma is already a share of 1: scale it to sit beside the others.
        for i in raw.indices { for d in 0..<12 { raw[i][d] *= weight[d] * 4 } }
        return raw
    }

    static func mean(_ feats: [[Double]], _ from: Int, _ to: Int) -> [Double] {
        var m = [Double](repeating: 0, count: feats[0].count)
        for i in from..<to { for d in m.indices { m[d] += feats[i][d] / Double(to - from) } }
        return m
    }

    static func distance(_ a: [Double], _ b: [Double]) -> Double { sqrt(zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }) }

    /// Where the parts change, as 0-based bar indexes, the start (0) and the end included. Changes go on four-bar phrases.
    static func boundaries(_ feats: [[Double]], _ n: Int) -> [Int] {
        var cuts = [0, n]
        if n < 12 { return cuts }
        // How much the bars after each phrase line differ from the bars before it: the sound over four bars, the notes over
        // eight (chords often cycle every eight bars, so four-bar halves of one cycle differ anyway).
        var novelty: [Int: Double] = [:]
        var b = 4
        while b <= n - 4 {
            let w = min(8, min(b, n - b))
            let sound = distance(Array(mean(feats, b - 4, b)[12...]), Array(mean(feats, b, b + 4)[12...]))
            let notes = distance(Array(mean(feats, b - w, b)[..<12]), Array(mean(feats, b, b + w)[..<12]))
            novelty[b] = sound + 0.5 * notes
            b += 4
        }
        if novelty.isEmpty { return cuts }
        // Most phrases are not changes, so the usual novelty is the floor and a change stands well above it.
        let sorted = novelty.values.sorted()
        let gate = max(2 * sorted[sorted.count / 2], 0.15 * sorted.last!)
        func fits(_ b: Int, _ gap: Int) -> Bool { cuts.allSatisfy { $0 == 0 || $0 == n ? abs(b - $0) >= 4 : abs(b - $0) >= gap } }
        for (b, v) in novelty.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }) {
            if v < gate { break }
            // Only the peaks: the line where the change is, not the phrases beside it.
            if (novelty[b - 4] ?? 0) > v || (novelty[b + 4] ?? 0) > v { continue }
            // Intros and outros may be four bars; parts in between are eight or more.
            let edge = b <= 4 || b >= n - 4
            if fits(b, edge ? 4 : 8) && (edge || cuts.allSatisfy { $0 == 0 || $0 == n || abs(b - $0) >= 8 }) && (b < 8 || b - 4 >= 4) { cuts.append(b) }
        }
        cuts.sort()
        // Nothing runs longer than 32 bars without a look for where it changes.
        var i = 0
        while i < cuts.count - 1 {
            if cuts[i + 1] - cuts[i] <= 32 { i += 1; continue }
            let lo = cuts[i], hi = cuts[i + 1]
            var inside = novelty.filter { $0.key - lo >= 8 && hi - $0.key >= 8 }.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? 0
            if inside == 0 { inside = lo + 16 }
            cuts.insert(inside, at: i + 1)
        }
        return cuts
    }

    /// Parts that sound alike get the same letter.
    static func letters(_ means: [[Double]], _ energy: [Double]) -> [String] {
        var letters = [String](repeating: "", count: means.count)
        guard !means.isEmpty else { return letters }
        var pairs: [Double] = []
        for i in means.indices { for j in (i + 1)..<means.count { pairs.append(distance(means[i], means[j])) } }
        let gate = pairs.isEmpty ? 0 : 0.35 * pairs.reduce(0, +) / Double(pairs.count)
        var firsts: [(letter: String, mean: [Double], energy: Double)] = []
        for i in means.indices {
            // A part that is much louder or quieter is a different part, however alike its notes.
            let near = firsts.filter { abs($0.energy - energy[i]) < 0.2 }.map { ($0.letter, distance($0.mean, means[i])) }.min { $0.1 < $1.1 }
            if let near, near.1 < gate { letters[i] = near.0 } else {
                letters[i] = String(UnicodeScalar(UInt8(65 + min(25, firsts.count))))
                firsts.append((letters[i], means[i], energy[i]))
            }
        }
        return letters
    }

    static func slope(_ y: [Double], _ from: Int, _ count: Int) -> Double {
        guard count >= 2 else { return 0 }
        let mx = Double(count - 1) / 2
        var my = 0.0
        for i in 0..<count { my += y[from + i] / Double(count) }
        var num = 0.0, den = 0.0
        for i in 0..<count { num += (Double(i) - mx) * (y[from + i] - my); den += (Double(i) - mx) * (Double(i) - mx) }
        return num / den
    }

    // MARK: - Styles

    static func styleGuesses(_ bpm: Double, _ g: TrackGroove, _ l: TrackLayers, _ bright: Double) -> [StyleGuess] {
        let drive = max(0, min(1, 0.35 * min(1, l.drums * 2.5) + 0.35 * min(1, g.busyness / 3) + 0.3 * bright))
        var guesses: [StyleGuess] = []
        for genre in Genre.allCases {
            let r = genre.recipe
            func tempoFit(_ t: Double) -> Double {
                t >= r.tempo.low && t <= r.tempo.high ? 1 : exp(-min(abs(t - r.tempo.low), abs(t - r.tempo.high)) / 8)
            }
            let tempo = max(tempoFit(bpm), r.twoSpeeds ? max(tempoFit(bpm * 2), tempoFit(bpm / 2)) : 0)
            var score = 1.2 * tempo + (1 - abs(drive - r.energy))
            var why: [String] = []
            if tempo > 0.9 { why.append("\(Int(bpm.rounded())) BPM suits it") }
            switch genre {
            case .house where g.fourOnTheFloor: score += 1.3; why.append("a kick on every beat")
            case .trap where g.hatsPerBeat >= 3.5:
                score += 0.8 + (l.bass > 0.25 ? 0.4 : 0); why.append("fast hi-hats"); if l.bass > 0.25 { why.append("heavy low end") }
            case .trap where g.halfTime, .rnb where g.halfTime, .hipHop where g.halfTime: score += 0.4; why.append("a half-time backbeat")
            case .lofi where bright < 0.4:
                score += 0.5 + (g.swing > 0.3 ? 0.3 : 0); why.append("a dark, soft sound"); if g.swing > 0.3 { why.append("a lazy swing") }
            case .hipHop where g.swing > 0.3: score += 0.4; why.append("swung drums")
            case .jazz where g.swing > 0.4 && l.drums < 0.35: score += 0.7; why.append("swing and open space")
            case .ballad where l.drums < 0.15, .acoustic where l.drums < 0.15: score += 0.7; why.append("very light drums")
            case .rock where bright > 0.6 && l.drums > 0.3 && !g.fourOnTheFloor: score += 0.5; why.append("bright and driving")
            case .funk where g.hatsPerBeat >= 3 && l.bass > 0.2 && g.swing < 0.35: score += 0.4; why.append("busy sixteenths and bass")
            case .afrobeats where g.busyness >= 2.5 && g.swing < 0.4: score += 0.3; why.append("a busy, rolling groove")
            case .reggaeton where g.fourOnTheFloor && bpm >= 84 && bpm <= 104: score += 0.9; why.append("a steady kick at a reggaeton tempo")
            case .pop: score += 0.15
            default: break
            }
            if g.fourOnTheFloor && ![.house, .pop, .reggaeton].contains(genre) { score -= 0.4 }
            if why.isEmpty { why.append(r.title + " sits near its feel") }
            let text = why.prefix(3).joined(separator: ", ")
            guesses.append(StyleGuess(genre: genre, score: (score * 1000).rounded() / 1000, why: text.prefix(1).uppercased() + text.dropFirst()))
        }
        return Array(guesses.sorted { $0.score > $1.score }.prefix(4))
    }
}
