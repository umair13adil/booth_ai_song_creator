import Foundation

/// RBJ cookbook biquad.
public final class Biquad {
    private let b0, b1, b2, a1, a2: Double
    private var z1 = 0.0, z2 = 0.0

    private init(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0; self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    @inline(__always) public func process(_ x: Float) -> Float {
        let xd = Double(x)
        let y = b0 * xd + z1
        z1 = b1 * xd - a1 * y + z2
        z2 = b2 * xd - a2 * y
        return Float(y)
    }

    public func process(_ s: inout [Float]) {
        s.withUnsafeMutableBufferPointer { b in for i in b.indices { b[i] = process(b[i]) } }
    }

    public static func highPass(_ rate: Double, _ f: Double, q: Double = 0.707) -> Biquad {
        let w = 2 * Double.pi * f / rate, c = cos(w), al = sin(w) / (2 * q)
        return Biquad((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al)
    }

    public static func lowPass(_ rate: Double, _ f: Double, q: Double = 0.707) -> Biquad {
        let w = 2 * Double.pi * f / rate, c = cos(w), al = sin(w) / (2 * q)
        return Biquad((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al)
    }

    public static func peak(_ rate: Double, _ f: Double, db: Double, q: Double) -> Biquad {
        let A = pow(10, db / 40), w = 2 * Double.pi * f / rate, c = cos(w), al = sin(w) / (2 * q)
        return Biquad(1 + al * A, -2 * c, 1 - al * A, 1 + al / A, -2 * c, 1 - al / A)
    }

    public static func lowShelf(_ rate: Double, _ f: Double, db: Double) -> Biquad { shelf(rate, f, db, low: true) }
    public static func highShelf(_ rate: Double, _ f: Double, db: Double) -> Biquad { shelf(rate, f, db, low: false) }

    private static func shelf(_ rate: Double, _ f: Double, _ db: Double, low: Bool) -> Biquad {
        let A = pow(10, db / 40), w = 2 * Double.pi * f / rate, c = cos(w)
        let al = sin(w) / 2 * 2.0.squareRoot(), sq = 2 * A.squareRoot() * al
        if low {
            return Biquad(A * ((A + 1) - (A - 1) * c + sq), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - sq),
                          (A + 1) + (A - 1) * c + sq, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - sq)
        }
        return Biquad(A * ((A + 1) + (A - 1) * c + sq), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - sq),
                      (A + 1) - (A - 1) * c + sq, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - sq)
    }
}

/// Feed-forward compressor with a smoothed peak detector, linked across channels.
public enum Compressor {
    public static func process(_ ch: inout [[Float]], rate: Int, thresholdDb: Double, ratio: Double,
                               attackMs: Double, releaseMs: Double, makeupDb: Double) {
        guard let n = ch.first?.count else { return }
        let att = exp(-1.0 / (Double(rate) * attackMs / 1000))
        let rel = exp(-1.0 / (Double(rate) * releaseMs / 1000))
        let makeup = pow(10, makeupDb / 20)
        var env = 0.0
        for i in 0..<n {
            var x = 0.0
            for c in ch.indices { x = max(x, Double(abs(ch[c][i]))) }
            env = x > env ? att * env + (1 - att) * x : rel * env + (1 - rel) * x
            let over = 20 * log10(env + 1e-9) - thresholdDb
            let gainDb = over > 0 ? -over * (1 - 1 / ratio) : 0
            let g = Float(pow(10, gainDb / 20) * makeup)
            for c in ch.indices { ch[c][i] *= g }
        }
    }
}

/// Freeverb-style stereo reverb (8 combs and 4 allpasses on each side).
public enum Reverb {
    private static let combs = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allpasses = [556, 441, 341, 225]
    private static let spread = 23

    public static func process(_ mono: [Float], rate: Int, roomSize: Double, damp: Double, wet: Double) -> [[Float]] {
        let scale = Double(rate) / 44100
        var output: [[Float]] = [[Float](repeating: 0, count: mono.count), [Float](repeating: 0, count: mono.count)]
        for side in 0..<2 {
            var cs = combs.map { Comb(size: Int(Double($0 + side * spread) * scale), feedback: Float(roomSize), damp: Float(damp)) }
            var aps = allpasses.map { Allpass(size: Int(Double($0 + side * spread) * scale)) }
            let w = Float(wet)
            output[side].withUnsafeMutableBufferPointer { o in
                for i in 0..<mono.count {
                    let x = mono[i] * 0.015
                    var s: Float = 0
                    for k in cs.indices { s += cs[k].process(x) }
                    for k in aps.indices { s = aps[k].process(s) }
                    o[i] = s * w
                }
            }
        }
        return output
    }

    private struct Comb {
        var buf: [Float]
        var idx = 0
        var store: Float = 0
        let feedback: Float, damp: Float
        init(size: Int, feedback: Float, damp: Float) {
            buf = [Float](repeating: 0, count: max(1, size)); self.feedback = feedback; self.damp = damp
        }
        @inline(__always) mutating func process(_ x: Float) -> Float {
            let y = buf[idx]
            store = y * (1 - damp) + store * damp
            buf[idx] = x + store * feedback
            idx += 1; if idx >= buf.count { idx = 0 }
            return y
        }
    }

    private struct Allpass {
        var buf: [Float]
        var idx = 0
        init(size: Int) { buf = [Float](repeating: 0, count: max(1, size)) }
        @inline(__always) mutating func process(_ x: Float) -> Float {
            let b = buf[idx]
            buf[idx] = x + b * 0.5
            idx += 1; if idx >= buf.count { idx = 0 }
            return -x + b
        }
    }
}

/// Booth's vocal chain in software, the same as on Windows: tone and warmth (EQ), smoothness (compressor),
/// echo (tempo-synced ping-pong delay) and space (reverb).
public enum VocalChain {
    public struct Options: Sendable {
        public var bpm: Double
        public var levelDb: Double = 0
        public var rumbleFilter = true
        public var normalize = true
        public var effects = true
        public var denoise = false
        public init(bpm: Double, levelDb: Double = 0, rumbleFilter: Bool = true, normalize: Bool = true, effects: Bool = true, denoise: Bool = false) {
            self.bpm = bpm; self.levelDb = levelDb; self.rumbleFilter = rumbleFilter; self.normalize = normalize
            self.effects = effects; self.denoise = denoise
        }
    }

    public static func process(_ input: AudioBuffer, sound v: QuickSound, options o: Options) -> AudioBuffer {
        let rate = input.sampleRate
        let r = Double(rate)
        var dry = input.mono()
        let tail = Int(r * (0.4 + 2.5 * v.space + 60.0 / o.bpm * 4 * v.echo))
        dry += [Float](repeating: 0, count: max(0, tail))

        if o.denoise { dry = NoiseCleanup.process(dry) }

        // Even out the take first.
        let peak = dry.reduce(Float(0)) { max($0, abs($1)) }
        if o.normalize && peak > 1e-5 { dry.scale(by: 0.708 / peak) }

        if o.rumbleFilter { Biquad.highPass(r, 90).process(&dry) }
        if !o.effects {
            var d = AudioBuffer(sampleRate: rate, channels: [dry, dry])
            if d.peak() > 0.944 { d.gain(0.944 / d.peak()) }
            if o.levelDb != 0 { d.gain(dbToGain(o.levelDb)) }
            return d
        }

        // Tone: low end, presence and air.
        let t = v.tone
        Biquad.lowShelf(r, v.bodyHz, db: v.bodyDb).process(&dry)
        Biquad.peak(r, 3200, db: (t - 0.35) * 8, q: 1.2).process(&dry)
        Biquad.highShelf(r, 9000, db: (t - 0.45) * 12).process(&dry)

        // Smoothness: compressor.
        let c = v.smooth
        var one = [dry]
        Compressor.process(&one, rate: rate, thresholdDb: -10 - 20 * c, ratio: 1.5 + 4.5 * c, attackMs: 10, releaseMs: 80, makeupDb: 1 + 7 * c)
        dry = one[0]

        var left = dry, right = dry

        // Echo: quarter-note delay, darker repeats, ping-pong.
        if v.echo > 0.01 {
            let delay = max(1, Int(r * 60.0 / o.bpm))
            let fb = Float(0.15 + 0.45 * v.echo), mix = Float(0.45 * v.echo)
            let lp = Biquad.lowPass(r, 6000)
            var bufL = [Float](repeating: 0, count: delay), bufR = [Float](repeating: 0, count: delay)
            var k = 0
            for i in 0..<dry.count {
                let outL = bufL[k], outR = bufR[k]
                bufL[k] = lp.process(dry[i] + outR * fb)
                bufR[k] = outL * fb
                left[i] += outL * mix
                right[i] += outR * mix
                k += 1; if k >= delay { k = 0 }
            }
        }

        // Space: reverb.
        if v.space > 0.01 {
            let rev = Reverb.process(dry, rate: rate, roomSize: 0.7 + 0.28 * v.space, damp: 0.3, wet: 0.04 + 0.6 * v.space)
            for i in 0..<dry.count { left[i] += rev[0][i]; right[i] += rev[1][i] }
        }

        var output = AudioBuffer(sampleRate: rate, channels: [left, right])
        let p = output.peak()
        if p > 0.944 { output.gain(0.944 / p) }   // never above -0.5 dBFS
        if o.levelDb != 0 { output.gain(dbToGain(o.levelDb)) }
        return output
    }
}

/// Master bus: glue compression, a touch of tone, peaks at -1 dBFS.
public enum Mastering {
    public static let styles = ["gentle", "loud", "warm"]

    public static func title(_ style: String) -> String {
        switch style {
        case "loud": return "Loud and punchy"
        case "warm": return "Soft and warm"
        case "none": return "No mastering"
        default: return "Gentle polish"
        }
    }

    public static func process(_ mix: AudioBuffer, style: String) -> AudioBuffer {
        let rate = mix.sampleRate, r = Double(rate)
        var buf = mix
        if style == "none" { buf.normalizePeak(-1); return buf }
        buf.normalizePeak(-3)
        for c in buf.channels.indices { Biquad.highPass(r, 25).process(&buf.channels[c]) }
        switch style {
        case "loud":
            Compressor.process(&buf.channels, rate: rate, thresholdDb: -18, ratio: 4, attackMs: 10, releaseMs: 120, makeupDb: 6)
            for c in buf.channels.indices {
                buf.channels[c].withUnsafeMutableBufferPointer { b in for i in b.indices { b[i] = Float(tanh(Double(b[i]) * 1.4)) / 1.1 } }
            }
        case "warm":
            for c in buf.channels.indices { Biquad.highShelf(r, 8000, db: -2.5).process(&buf.channels[c]) }
            for c in buf.channels.indices { Biquad.lowShelf(r, 180, db: 1.5).process(&buf.channels[c]) }
            Compressor.process(&buf.channels, rate: rate, thresholdDb: -14, ratio: 1.8, attackMs: 30, releaseMs: 250, makeupDb: 2)
        default:
            Compressor.process(&buf.channels, rate: rate, thresholdDb: -12, ratio: 2, attackMs: 20, releaseMs: 200, makeupDb: 3)
        }
        buf.normalizePeak(-1)
        return buf
    }
}
