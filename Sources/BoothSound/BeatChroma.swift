import Foundation

/// How strong each of the twelve notes is in a finished beat, for finding its key. A mix of chords, bass and drums isn't
/// one voice, so only clear, narrow peaks in the spectrum count: notes are narrow, drums are spread out.
public enum BeatChroma {
    static let size = 8192

    /// `x` mono at `rate` (Booth analyses at 12 kHz). Index 0 is C.
    public static func histogram(_ x: [Float], rate: Double) -> [Double] {
        var notes = [Double](repeating: 0, count: 12)
        var re = [Double](repeating: 0, count: size), im = re
        var mag = [Double](repeating: 0, count: size / 2)
        let low = Int(55 * Double(size) / rate), high = min(size / 2 - 13, Int(1400 * Double(size) / rate))
        guard low >= 13, high > low else { return notes }
        var p = 0
        while p + size <= x.count {
            for i in 0..<size { re[i] = Double(x[p + i]) * (0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))); im[i] = 0 }
            Fourier.transform(&re, &im)
            for k in 0..<mag.count { mag[k] = (re[k] * re[k] + im[k] * im[k]).squareRoot() }
            var frame = [Double](repeating: 0, count: 12)
            for k in low..<high {
                if mag[k] <= mag[k - 1] || mag[k] < mag[k + 1] { continue }
                var around = 0.0
                for j in (k - 12)...(k + 12) { around += mag[j] / 25 }
                if mag[k] < 3 * around { continue }
                let a = mag[k - 1], b = mag[k], c = mag[k + 1]
                let denom = a - 2 * b + c
                let hz = (Double(k) + (denom == 0 ? 0 : 0.5 * (a - c) / denom)) * rate / Double(size)
                guard hz > 0 else { continue }
                let midi = 69 + 12 * log2(hz / 440)
                frame[((Int(midi.rounded()) % 12) + 12) % 12] += b.squareRoot()
            }
            let sum = frame.reduce(0, +)
            if sum > 0 { for i in 0..<12 { notes[i] += frame[i] / sum } }
            p += size / 2
        }
        return notes
    }
}
