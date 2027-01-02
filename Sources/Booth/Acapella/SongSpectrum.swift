import Accelerate
import Foundation

/// Turns 8 seconds of stereo sound into the picture the voice model reads, and back. The sizes are the model's own.
/// A port of the Windows app's Booth.Core/Acapella/SongSpectrum.
enum SongSpectrum {
    static let rate = 44100, size = 2048, hop = 441, bins = size / 2 + 1, frames = 801, samples = hop * (frames - 1)
    static let length = 4 * bins * frames
    static let window: [Double] = (0..<size).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size)) }

    /// One transform per worker: vDSP's setups may be shared, its buffers may not.
    private static let setup = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), .FORWARD)!

    /// Left and right go through one transform, as its real and imaginary half. `spectrum` has `length` floats:
    /// [left re, left im, right re, right im], each `bins` rows of `frames`.
    static func forward(_ left: [Float], _ right: [Float], into spectrum: inout [Float]) {
        precondition(left.count >= samples && right.count >= samples && spectrum.count == length)
        spectrum.withUnsafeMutableBufferPointer { out in
            let o = out.baseAddress!
            left.withUnsafeBufferPointer { lp in
                right.withUnsafeBufferPointer { rp in
                    let l = lp.baseAddress!, r = rp.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: workers) { w in
                        var ir = [Double](repeating: 0, count: size), ii = ir, orr = ir, oi = ir
                        for f in stride(from: w, to: frames, by: workers) {
                            for i in 0..<size {
                                var at = f * hop + i - size / 2
                                // Past the ends the sound is mirrored.
                                if at < 0 { at = -at }
                                if at >= samples { at = 2 * (samples - 1) - at }
                                ir[i] = Double(l[at]) * window[i]
                                ii[i] = Double(r[at]) * window[i]
                            }
                            vDSP_DFT_ExecuteD(setup, ir, ii, &orr, &oi)
                            for b in 0..<bins {
                                let m = (size - b) % size
                                o[b * frames + f] = Float((orr[b] + orr[m]) / 2)
                                o[(bins + b) * frames + f] = Float((oi[b] - oi[m]) / 2)
                                o[(2 * bins + b) * frames + f] = Float((oi[b] + oi[m]) / 2)
                                o[(3 * bins + b) * frames + f] = Float((orr[m] - orr[b]) / 2)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Back to sound: `left` and `right` get `samples` each.
    static func back(_ spectrum: [Float], left: inout [Float], right: inout [Float]) {
        precondition(spectrum.count == length)
        // Each frame's sound, left then right, one after another.
        var parts = [Float](repeating: 0, count: frames * 2 * size)
        parts.withUnsafeMutableBufferPointer { pp in
            let p = pp.baseAddress!
            spectrum.withUnsafeBufferPointer { sp in
                let s = sp.baseAddress!
                DispatchQueue.concurrentPerform(iterations: workers) { w in
                    var re = [Double](repeating: 0, count: size), im = re, orr = re, oi = re
                    for f in stride(from: w, to: frames, by: workers) {
                        for i in 0..<size { re[i] = 0; im[i] = 0 }
                        for b in 0..<bins {
                            let lr = Double(s[b * frames + f]), rr = Double(s[(2 * bins + b) * frames + f])
                            var li = Double(s[(bins + b) * frames + f]), ri = Double(s[(3 * bins + b) * frames + f])
                            if b == 0 || b == size / 2 { li = 0; ri = 0 }
                            // left + i·right, turned round so the forward transform can be used to go back.
                            re[b] = lr - ri
                            im[b] = -(li + rr)
                            if b > 0 && b < size / 2 {
                                re[size - b] = lr + ri
                                im[size - b] = -(rr - li)
                            }
                        }
                        vDSP_DFT_ExecuteD(setup, re, im, &orr, &oi)
                        let base = f * 2 * size
                        for i in 0..<size {
                            p[base + i] = Float(orr[i] / Double(size) * window[i])
                            p[base + size + i] = Float(-oi[i] / Double(size) * window[i])
                        }
                    }
                }
            }
        }
        if left.count != samples { left = [Float](repeating: 0, count: samples) } else { for i in 0..<samples { left[i] = 0 } }
        if right.count != samples { right = [Float](repeating: 0, count: samples) } else { for i in 0..<samples { right[i] = 0 } }
        var norm = [Double](repeating: 0, count: samples)
        for f in 0..<frames {
            let base = f * 2 * size
            for i in 0..<size {
                let at = f * hop + i - size / 2
                if at < 0 || at >= samples { continue }
                left[at] += parts[base + i]
                right[at] += parts[base + size + i]
                norm[at] += window[i] * window[i]
            }
        }
        for i in 0..<samples {
            left[i] = Float(Double(left[i]) / norm[i])
            right[i] = Float(Double(right[i]) / norm[i])
        }
    }

    private static var workers: Int { max(1, min(8, ProcessInfo.processInfo.activeProcessorCount)) }
}
