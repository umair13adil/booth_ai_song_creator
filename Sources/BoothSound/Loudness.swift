import Foundation

/// How loud audio sounds (ITU-R BS.1770 integrated loudness, in LUFS), so clips can be compared fairly.
public enum Loudness {
    public static let silence = -70.0

    public static func integrated(_ b: AudioBuffer) -> Double {
        let rate = Double(b.sampleRate)
        let block = Int(0.4 * rate), hop = max(1, block / 4)
        guard block > 0, b.length >= block else { return silence }
        // K-weighting: a shelf for the head, a high-pass for the ear.
        let weighted: [[Float]] = b.channels.map { c in
            var x = c
            Biquad.highShelf(rate, 1499, db: 4).process(&x)
            Biquad.highPass(rate, 38.1, q: 0.5).process(&x)
            return x
        }
        // Running sums of squares make each block cheap.
        let sums: [[Double]] = weighted.map { x in
            var s = [Double](repeating: 0, count: x.count + 1)
            for i in 0..<x.count { s[i + 1] = s[i] + Double(x[i]) * Double(x[i]) }
            return s
        }
        var powers: [Double] = []
        var p = 0
        while p + block <= b.length {
            var sum = 0.0
            for s in sums { sum += (s[p + block] - s[p]) / Double(block) }
            // One channel plays from both speakers.
            powers.append(weighted.count == 1 ? sum * 2 : sum)
            p += hop
        }
        func lufs(_ power: Double) -> Double { power <= 0 ? silence : max(silence, -0.691 + 10 * log10(power)) }
        let loud = powers.filter { lufs($0) > silence }
        guard !loud.isEmpty else { return silence }
        let gate = lufs(loud.reduce(0, +) / Double(loud.count)) - 10
        let kept = loud.filter { lufs($0) > gate }
        return lufs(kept.isEmpty ? 0 : kept.reduce(0, +) / Double(kept.count))
    }

    /// Brings every clip to the same loudness: `target`, or as close as all of them can get without going over -1 dBFS.
    /// Returns the loudness they ended up at.
    @discardableResult
    public static func match(_ clips: inout [AudioBuffer], target: Double = -14) -> Double {
        let measured = clips.indices.map { i in (i: i, lufs: integrated(clips[i]), peakDb: 20 * log10(Double(max(clips[i].peak(), 1e-6)))) }
            .filter { $0.lufs > silence }
        guard !measured.isEmpty else { return silence }
        let reach = min(target, measured.map { $0.lufs + (-1 - $0.peakDb) }.min()!)
        for x in measured { clips[x.i].gain(Float(pow(10, (reach - x.lufs) / 20))) }
        return reach
    }
}

/// The last step before a song goes online: as loud as streaming services play songs (-14 LUFS), with no peak over
/// -1 dB, also between samples, where an MP3 or a phone would otherwise crackle.
public enum StreamingMaster {
    public static let target = -14.0, ceiling = -1.0
    /// The most the limiter may take off a peak, in dB.
    static let mostLimiting = 6.0

    public static func process(_ b: inout AudioBuffer, target: Double = target, ceiling: Double = ceiling) {
        let lufs = Loudness.integrated(b)
        if lufs <= Loudness.silence { if b.peak() > 0 { b.normalizePeak(ceiling) }; return }
        let peaks = Self.peaks(b)
        let peak = 20 * log10(max(Double(peaks.max() ?? 0), 1e-6))
        var gain = min(target - lufs, ceiling - peak + mostLimiting)
        if peak + gain <= ceiling { b.gain(dbToGain(gain)); return }
        let source = b.channels
        var pass = 0
        while true {
            limit(source, &b.channels, peaks, gain: dbToGain(gain), ceiling: dbToGain(ceiling), rate: b.sampleRate)
            if pass == 2 { return }
            // Limiting costs a little loudness: make up for it, as far as the most limiting allows.
            let more = min(gain + target - Loudness.integrated(b), ceiling - peak + mostLimiting)
            if more - gain < 0.1 { return }
            gain = more
            pass += 1
        }
    }

    /// The highest point between and on samples, in dB.
    public static func truePeakDb(_ b: AudioBuffer) -> Double {
        20 * log10(max(Double(b.length == 0 ? 0 : (peaks(b).max() ?? 0)), 1e-6))
    }

    static let taps = 16
    static let between: [[Float]] = [0.25, 0.5, 0.75].map { at in
        let f: [Double] = (0..<taps).map { k in
            let d = Double(k - taps / 2 + 1) - at
            return sin(Double.pi * d) / (Double.pi * d) * (0.5 + 0.5 * cos(Double.pi * d / (Double(taps / 2) + 0.5)))
        }
        let sum = f.reduce(0, +)
        return f.map { Float($0 / sum) }
    }

    /// For every sample the loudest point at it or right beside it, over all channels.
    static func peaks(_ b: AudioBuffer) -> [Float] {
        var peaks = [Float](repeating: 0, count: b.length)
        for x in b.channels {
            var o = x.map { abs($0) }
            if x.count > taps {
                for i in (taps / 2 - 1)..<(x.count - taps / 2) {
                    if max(abs(x[i]), abs(x[i + 1])) < 0.05 { continue }   // too quiet to matter
                    for f in between {
                        var v: Float = 0
                        for k in 0..<taps { v += x[i - taps / 2 + 1 + k] * f[k] }
                        v = abs(v)
                        if v > o[i] { o[i] = v }
                        if v > o[i + 1] { o[i + 1] = v }
                    }
                }
            }
            for i in 0..<peaks.count where o[i] > peaks[i] { peaks[i] = o[i] }
        }
        return peaks
    }

    /// Turns down smoothly just before each peak and lets go slowly after it.
    static func limit(_ from: [[Float]], _ to: inout [[Float]], _ peaks: [Float], gain: Float, ceiling: Float, rate: Int) {
        let n = peaks.count
        guard n > 0 else { return }
        let ahead = max(1, rate / 200)   // 5 ms
        let release = 1 - exp(-1.0 / (Double(rate) * 0.08))
        // The least gain needed within reach of each sample...
        var need = [Float](repeating: 1, count: n)
        var queue = [Int](repeating: 0, count: n)
        var head = 0, tail = 0
        for i in 0..<(n + ahead) {
            if i < n {
                while tail > head && peaks[queue[tail - 1]] <= peaks[i] { tail -= 1 }
                queue[tail] = i; tail += 1
            }
            if i < ahead { continue }
            while queue[head] < i - 2 * ahead { head += 1 }
            need[i - ahead] = min(1, ceiling / max(peaks[queue[head]] * gain, 1e-9))
        }
        // ...let go of slowly, then averaged over the same reach, so it is all the way down when the peak comes.
        var held = 1.0
        for i in 0..<n {
            let v = Double(need[i])
            held = v < held ? v : held + (v - held) * release
            need[i] = Float(held)
        }
        func at(_ i: Int) -> Double { Double(need[min(max(i, 0), n - 1)]) }
        let width = Double(2 * ahead + 1)
        var sum = 0.0
        for i in -ahead...ahead { sum += at(i) }
        for i in 0..<n {
            let g = Float(sum / width) * gain
            for c in to.indices { to[c][i] = from[c][i] * g }
            sum += at(i + ahead + 1) - at(i - ahead)
        }
    }
}
