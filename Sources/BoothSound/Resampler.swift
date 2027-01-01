import Foundation

/// Changes a recording's sample rate cleanly (windowed sinc): beats are often 44.1 kHz while the mic records at 48 kHz.
public enum Resampler {
    static let half = 32   // filter reach to each side, in samples of the slower rate

    public static func to(_ b: AudioBuffer, rate: Int) -> AudioBuffer {
        if b.sampleRate == rate { return b }
        return AudioBuffer(sampleRate: rate, channels: b.channels.map { convert($0, from: b.sampleRate, to: rate) })
    }

    static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    public static func convert(_ x: [Float], from: Int, to: Int) -> [Float] {
        let g = gcd(from, to)
        let up = to / g, down = from / g
        // Going down, everything above the new rate's limit is filtered out, or it would fold back as harsh noise.
        let cutoff = min(1.0, Double(to) / Double(from)) * 0.96
        let reach = Int((Double(half) * max(1.0, Double(from) / Double(to))).rounded(.up))
        let taps = 2 * reach
        // One filter for each place an output sample can fall between two input samples.
        var filters = [[Float]](repeating: [], count: up)
        for p in 0..<up {
            var f = [Double](repeating: 0, count: taps)
            var sum = 0.0
            for k in 0..<taps {
                let d = Double(k - reach + 1) - Double(p) / Double(up)
                let w = d / Double(reach)
                let window = abs(w) >= 1 ? 0 : 0.42 + 0.5 * cos(Double.pi * w) + 0.08 * cos(2 * Double.pi * w)
                let s = Double.pi * cutoff * d
                f[k] = (abs(s) < 1e-9 ? 1 : sin(s) / s) * window
                sum += f[k]
            }
            filters[p] = f.map { Float($0 / sum) }
        }
        let count = Int(Int64(x.count) * Int64(to) / Int64(from))
        var y = [Float](repeating: 0, count: count)
        x.withUnsafeBufferPointer { xs in
            for i in 0..<count {
                let at = Int64(i) * Int64(down)
                let first = Int(at / Int64(up)) - reach + 1
                let f = filters[Int(at % Int64(up))]
                var v: Float = 0
                let start = max(0, -first), end = min(taps, xs.count - first)
                if start < end { for k in start..<end { v += xs[first + k] * f[k] } }
                y[i] = v
            }
        }
        return y
    }
}
