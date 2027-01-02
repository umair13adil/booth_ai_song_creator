import Accelerate
import Foundation

/// A complex FFT of one size, on Accelerate. Each thread makes its own.
final class FastFFT {
    let n: Int
    private let forward: vDSP_DFT_SetupD
    private let inverse: vDSP_DFT_SetupD
    private var outRe: [Double], outIm: [Double]

    init(_ n: Int) {
        self.n = n
        forward = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(n), .FORWARD)!
        inverse = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(n), .INVERSE)!
        outRe = [Double](repeating: 0, count: n)
        outIm = [Double](repeating: 0, count: n)
    }
    deinit { vDSP_DFT_DestroySetupD(forward); vDSP_DFT_DestroySetupD(inverse) }

    /// In place. The inverse is not scaled (it comes back n times bigger).
    func transform(_ re: inout [Double], _ im: inout [Double], inverse inv: Bool = false) {
        vDSP_DFT_ExecuteD(inv ? inverse : forward, re, im, &outRe, &outIm)
        swap(&re, &outRe)
        swap(&im, &outIm)
    }
}

/// Splits a spectrogram into what holds still in time (notes: harmonic) and what holds still across frequency (hits:
/// percussive), the way a DJ's stem tools start: a median across time and one across frequency (Fitzgerald, 2010).
/// A port of the Windows app's Hpss.cs.
enum Hpss {
    /// For every frame and bin, the share of the sound that is percussive, 0...1. `mag` is frames × bins.
    /// `timeK` and `freqK` are the median lengths (odd).
    static func percussiveMask(_ mag: [[Float]], timeK: Int, freqK: Int) -> [[Float]] {
        let frames = mag.count
        let bins = frames == 0 ? 0 : mag[0].count
        let out = Grid(frames: frames, bins: bins)
        // Along time, one bin at a time.
        DispatchQueue.concurrentPerform(iterations: bins) { k in
            var column = [Float](repeating: 0, count: frames), window = [Float](repeating: 0, count: timeK)
            for f in 0..<frames { column[f] = mag[f][k] }
            for f in 0..<frames { out.set(f, k, median(column, f, timeK, &window)) }
        }
        // Along frequency, one frame at a time; the mask replaces the harmonic median in place.
        DispatchQueue.concurrentPerform(iterations: frames) { f in
            var window = [Float](repeating: 0, count: freqK)
            let row = mag[f]
            for k in 0..<bins {
                let p = Double(median(row, k, freqK, &window)), h = Double(out.get(f, k))
                let hh = h * h, pp = p * p
                out.set(f, k, Float(pp + hh <= 1e-18 ? 0.5 : pp / (pp + hh)))
            }
        }
        return out.rows()
    }

    /// The median of `k` values of `x` around `at`, the edges repeated.
    private static func median(_ x: [Float], _ at: Int, _ k: Int, _ w: inout [Float]) -> Float {
        let half = k / 2, n = x.count
        for i in 0..<k { w[i] = x[max(0, min(n - 1, at - half + i))] }
        // Insertion sort: k is small.
        for i in 1..<k {
            let v = w[i]
            var j = i - 1
            while j >= 0 && w[j] > v { w[j + 1] = w[j]; j -= 1 }
            w[j + 1] = v
        }
        return w[half]
    }

    /// One flat block of floats that many threads write to at once, each in its own cells.
    private final class Grid: @unchecked Sendable {
        let frames: Int, bins: Int
        private let p: UnsafeMutablePointer<Float>
        init(frames: Int, bins: Int) {
            self.frames = frames; self.bins = bins
            p = .allocate(capacity: max(1, frames * bins))
            p.initialize(repeating: 0, count: max(1, frames * bins))
        }
        deinit { p.deallocate() }
        @inline(__always) func set(_ f: Int, _ k: Int, _ v: Float) { p[f * bins + k] = v }
        @inline(__always) func get(_ f: Int, _ k: Int) -> Float { p[f * bins + k] }
        func rows() -> [[Float]] { (0..<frames).map { f in Array(UnsafeBufferPointer(start: p + f * bins, count: bins)) } }
    }
}
