import Foundation

/// Turns down the steady noise of a room or a cheap mic (hiss, fans, hum) under a voice. It learns the noise from the
/// take's own pauses, so there is nothing to set. A take with no pause to learn from is left as it is.
public enum NoiseCleanup {
    static let size = 2048, hop = size / 2, bins = size / 2 + 1
    /// How far the noise goes down (-14 dB). Taking it out altogether leaves a watery sound.
    static let floor: Float = 0.2

    public static func process(_ x: [Float]) -> [Float] {
        guard x.count >= size else { return x }
        let frames = x.count / hop + 2
        let window = (0..<size).map { sin(Double.pi * (Double($0) + 0.5) / Double(size)) }

        func spectrum(_ f: Int, _ re: inout [Double], _ im: inout [Double]) {
            let at = (f - 1) * hop
            for i in 0..<size {
                let j = at + i
                re[i] = j >= 0 && j < x.count ? Double(x[j]) * window[i] : 0
                im[i] = 0
            }
            Fourier.transform(&re, &im)
        }

        // How loud every frequency is over time, and which moments are only noise.
        var power = [[Float]](repeating: [], count: frames)
        var level = [Double](repeating: 0, count: frames)
        var noisy = [Bool](repeating: false, count: frames)
        var re = [Double](repeating: 0, count: size), im = [Double](repeating: 0, count: size)
        for f in 0..<frames {
            spectrum(f, &re, &im)
            var p = [Float](repeating: 0, count: bins)
            var total = 0.0
            for k in 0..<bins { let v = re[k] * re[k] + im[k] * im[k]; p[k] = Float(v); total += v }
            power[f] = p
            level[f] = 10 * log10(total / Double(bins) / Double(size) + 1e-20)
            noisy[f] = level[f] > -100 && flatness(p) > 0.35
        }
        var pauses = (0..<frames).filter { noisy[$0] }.sorted { level[$0] < level[$1] }
        pauses = Array(pauses.prefix(max(8, min(pauses.count / 2, frames / 10))))
        guard pauses.count >= 8 else { return x }
        // As loud as the singing: that's a breathy voice or a noisy instrument, not a pause.
        let sortedLevels = level.sorted()
        let loud = sortedLevels[min(sortedLevels.count - 1, Int(Double(frames) * 0.95))]
        if loud - level[pauses[pauses.count / 2]] < 12 { return x }
        var noise = [Double](repeating: 0, count: bins)
        for f in pauses { for k in 0..<bins { noise[k] += Double(power[f][k]) / Double(pauses.count) } }

        // How much of each frequency to keep. `power` is reused for it.
        var before = [Float](repeating: 0, count: bins)
        var keep = [Float](repeating: 0, count: bins)
        for f in 0..<frames {
            for k in 0..<bins {
                let p = Double(power[f][k])
                keep[k] = max(floor, Float(max(0, 1 - 4 * noise[k] / (p + 1e-20)).squareRoot()))
            }
            for k in 0..<bins {
                // Smoothed over neighbours, or single frequencies flicker like little bells.
                var sum: Float = 0, n: Float = 0
                for j in max(0, k - 2)...min(bins - 1, k + 2) { sum += keep[j]; n += 1 }
                // Opens at once and closes slowly, so the ends of words stay.
                let v = max(sum / n, max(floor, before[k] * 0.75))
                before[k] = v
                power[f][k] = v
            }
        }

        var y = [Float](repeating: 0, count: x.count)
        for f in 0..<frames {
            spectrum(f, &re, &im)
            // Open a moment early, so the start of a word isn't softened.
            let g = power[f], next = power[min(frames - 1, f + 1)]
            for k in 0..<size {
                let b = k < bins ? k : size - k
                let keepIt = Double(max(g[b], next[b]))
                re[k] *= keepIt
                im[k] *= -keepIt
            }
            Fourier.transform(&re, &im)   // of the conjugate: the way back
            let at = (f - 1) * hop
            for i in 0..<size {
                let j = at + i
                if j >= 0 && j < y.count { y[j] += Float(re[i] * window[i] / Double(size)) }
            }
        }
        return y
    }

    /// 1 for even noise, near 0 for a sung note, measured in small groups of frequencies so the noise's colour doesn't matter.
    static func flatness(_ p: [Float]) -> Double {
        let group = 16
        var sum = 0.0, n = 0
        var k = 8
        while k + group <= 200 {
            var log = 0.0, mean = 0.0
            for i in k..<(k + group) { log += Foundation.log(Double(p[i]) + 1e-20); mean += Double(p[i]) }
            sum += exp(log / Double(group)) / (mean / Double(group) + 1e-20)
            n += 1
            k += group
        }
        return sum / Double(n)
    }
}
