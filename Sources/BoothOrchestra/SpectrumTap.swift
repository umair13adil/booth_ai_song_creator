import Foundation

/// Keeps the last moments of the mix and each instrument's loudness, so the stage can draw the live waveform tinted by
/// who is playing. The audio thread only writes into small ring buffers (about 30 KB in all); the UI reads them.
public final class SpectrumTap: @unchecked Sendable {
    /// Envelope history: one peak per block for each instrument, and the mix's lowest and highest sample per block.
    public static let history = 512
    let block: Int
    private var env: [[Float]]
    private var mixLow = [Float](repeating: 0, count: SpectrumTap.history), mixHigh = [Float](repeating: 0, count: SpectrumTap.history)
    private var envNow: [Float]
    private var lowNow: Float = 0, highNow: Float = 0
    private var blockFill = 0, envWrite = 0
    private var now: [Double]
    private var mixNow: Float = 0
    private let gate = NSLock()
    public let sampleRate: Int

    public init(sampleRate: Int) {
        self.sampleRate = sampleRate
        let n = Instrument.allCases.count
        now = [Double](repeating: 0, count: n)
        block = max(64, sampleRate / 120)
        env = (0..<n).map { _ in [Float](repeating: 0, count: SpectrumTap.history) }
        envNow = [Float](repeating: 0, count: n)
    }

    /// Seconds of history the envelope holds.
    public var historySeconds: Double { Double(Self.history * block) / Double(sampleRate) }

    // MARK: - Audio thread (called inside OrchestraBand's lock, one frame at a time)

    @inline(__always) func add(_ i: Instrument, _ y: Double) { now[i.rawValue] += y }
    @inline(__always) func addMix(_ y: Float) { mixNow = y }

    func advance() {
        for i in 0..<now.count {
            envNow[i] = max(envNow[i], Float(abs(now[i])))
            now[i] = 0
        }
        lowNow = min(lowNow, mixNow)
        highNow = max(highNow, mixNow)
        blockFill += 1
        if blockFill < block { return }
        blockFill = 0
        gate.lock()
        for i in 0..<env.count { env[i][envWrite] = envNow[i]; envNow[i] = 0 }
        mixLow[envWrite] = lowNow
        mixHigh[envWrite] = highNow
        lowNow = 0; highNow = 0
        envWrite = (envWrite + 1) % Self.history
        gate.unlock()
    }

    // MARK: - UI thread

    /// The last `count` blocks, oldest first: each instrument's peak, and the mix's low and high. For the live waveform.
    public func envelope(_ count: Int = SpectrumTap.history) -> (parts: [[Float]], low: [Float], high: [Float]) {
        let c = min(max(count, 1), Self.history)
        gate.lock(); defer { gate.unlock() }
        let end = envWrite
        var p = env.map { _ in [Float](repeating: 0, count: c) }
        var lo = [Float](repeating: 0, count: c), hi = [Float](repeating: 0, count: c)
        for k in 0..<c {
            let j = ((end - c + k) % Self.history + Self.history) % Self.history
            for i in 0..<p.count { p[i][k] = env[i][j] }
            lo[k] = mixLow[j]; hi[k] = mixHigh[j]
        }
        return (p, lo, hi)
    }
}

/// A small Freeverb hall for the live band: 8 combs and 4 allpasses a side, the same as Booth's offline reverb.
final class LiveReverb {
    private var combs: [[Comb]], allpasses: [[Allpass]]

    init(rate: Int, size: Double, damp: Double) {
        let scale = Double(rate) / 44100
        let c = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617], a = [556, 441, 341, 225], spread = 23
        combs = (0..<2).map { side in c.map { Comb(size: Int(Double($0 + side * spread) * scale), feedback: Float(size), damp: Float(damp)) } }
        allpasses = (0..<2).map { side in a.map { Allpass(size: Int(Double($0 + side * spread) * scale)) } }
    }

    @inline(__always) func next(_ x: Float) -> (Float, Float) { (one(0, x * 0.04), one(1, x * 0.04)) }

    @inline(__always) private func one(_ side: Int, _ x: Float) -> Float {
        var s: Float = 0
        for k in 0..<combs[side].count { s += combs[side][k].process(x) }
        for k in 0..<allpasses[side].count { s = allpasses[side][k].process(s) }
        return s
    }

    struct Comb {
        var buf: [Float]
        var idx = 0
        var store: Float = 0
        let feedback: Float, damp: Float
        init(size: Int, feedback: Float, damp: Float) { buf = [Float](repeating: 0, count: max(1, size)); self.feedback = feedback; self.damp = damp }
        @inline(__always) mutating func process(_ x: Float) -> Float {
            let y = buf[idx]
            store = y * (1 - damp) + store * damp
            buf[idx] = x + store * feedback
            idx += 1; if idx >= buf.count { idx = 0 }
            return y
        }
    }

    struct Allpass {
        var buf: [Float]
        var idx = 0
        init(size: Int) { buf = [Float](repeating: 0, count: max(1, size)) }
        @inline(__always) mutating func process(_ x: Float) -> Float {
            let b = buf[idx]
            let y = -x + b
            buf[idx] = x + b * 0.5
            idx += 1; if idx >= buf.count { idx = 0 }
            return y
        }
    }
}
