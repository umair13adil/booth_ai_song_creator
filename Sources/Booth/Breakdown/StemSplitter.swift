import BoothSound
import Foundation

/// The track in three layers a DJ can loop or solo: drums (every hit), bass (held notes below about 150 Hz) and music
/// (everything else, the voice included). Added together they give back the track. These are rough splits made on the
/// singer's own Mac, to listen to and learn from, not studio stems. A port of the Windows app's StemSplitter.cs.
enum StemSplitter {
    struct Stems { var drums, bass, music: AudioBuffer }

    static let names = ["Drums", "Bass", "Music"]

    static func split(_ track: AudioBuffer, cancelled: @escaping @Sendable () -> Bool = { false }) throws -> Stems {
        let rate = track.sampleRate
        let n = rate >= 32000 ? 4096 : 2048
        let hop = n / 4
        let len = track.length
        let frames = (len + n) / hop + 1
        let window = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
        let bins = n / 2 + 1
        // Frame f covers samples f·hop - (n - hop) ... so that every sample is covered by four frames.
        func start(_ f: Int) -> Int { f * hop - (n - hop) }
        func load(_ x: [Float], _ at: Int, _ re: inout [Double], _ im: inout [Double]) {
            for i in 0..<n {
                let k = at + i
                re[i] = k >= 0 && k < x.count ? Double(x[k]) * window[i] : 0
                im[i] = 0
            }
        }

        // Pass 1: the masks, from the two channels together.
        let drumMask: [[Float]]
        do {
            let mono = track.mono()
            let mag = TrackAnalyzer.Rows<[Float]>(frames, [])
            let chunk = 128
            DispatchQueue.concurrentPerform(iterations: (frames + chunk - 1) / chunk) { c in
                let fft = FastFFT(n)
                var re = [Double](repeating: 0, count: n), im = [Double](repeating: 0, count: n)
                for f in (c * chunk)..<min(frames, (c + 1) * chunk) {
                    load(mono, start(f), &re, &im)
                    fft.transform(&re, &im)
                    var m = [Float](repeating: 0, count: bins)
                    for k in 0..<bins { m[k] = Float(sqrt(re[k] * re[k] + im[k] * im[k])) }
                    mag[f] = m
                }
            }
            if cancelled() { throw CancellationError() }
            // About 0.4 s across time and 170 Hz across frequency, at 44.1 kHz.
            drumMask = Hpss.percussiveMask(mag.v, timeK: 17, freqK: 17)
        }
        if cancelled() { throw CancellationError() }
        let low = (0..<bins).map { k -> Double in
            let hz = Double(k) * Double(rate) / Double(n)
            return hz <= 120 ? 1 : hz >= 200 ? 0 : 0.5 + 0.5 * cos(Double.pi * (hz - 120) / 80)
        }

        // Pass 2: each channel through the masks, frames four apart at a time so they never overlap while written.
        var drums: [[Float]] = [], bass: [[Float]] = [], music: [[Float]] = []
        // Hann in and out at a quarter-window hop adds up to 1.5.
        let norm = 1 / 1.5
        for c in track.channels.indices {
            let x = track.channels[c]
            let d = UnsafeMutablePointer<Float>.allocate(capacity: max(1, len)); d.initialize(repeating: 0, count: max(1, len))
            let b = UnsafeMutablePointer<Float>.allocate(capacity: max(1, len)); b.initialize(repeating: 0, count: max(1, len))
            defer { d.deallocate(); b.deallocate() }
            let dOut = SendablePointer(d), bOut = SendablePointer(b)
            for group in 0..<4 {
                let ids = Array(stride(from: group, to: frames, by: 4))
                let chunk = 64
                DispatchQueue.concurrentPerform(iterations: (ids.count + chunk - 1) / chunk) { ci in
                    let fft = FastFFT(n)
                    var re = [Double](repeating: 0, count: n), im = [Double](repeating: 0, count: n)
                    var dre = [Double](repeating: 0, count: n), dim = [Double](repeating: 0, count: n)
                    for f in ids[(ci * chunk)..<min(ids.count, (ci + 1) * chunk)] {
                        let s0 = start(f)
                        load(x, s0, &re, &im)
                        fft.transform(&re, &im)
                        let mask = drumMask[f]
                        for k in 0..<n {
                            let kk = k < bins ? k : n - k
                            let pm = Double(mask[kk]), bm = (1 - pm) * low[kk]
                            dre[k] = re[k] * pm; dim[k] = im[k] * pm
                            re[k] *= bm; im[k] *= bm
                        }
                        fft.transform(&dre, &dim, inverse: true)
                        fft.transform(&re, &im, inverse: true)
                        for i in 0..<n {
                            let at = s0 + i
                            guard at >= 0 && at < len else { continue }
                            let w = window[i] * norm / Double(n)
                            dOut.p[at] += Float(dre[i] * w)
                            bOut.p[at] += Float(re[i] * w)
                        }
                    }
                }
                if cancelled() { throw CancellationError() }
            }
            // What isn't drums or bass is music, so the three always add up to the track.
            let dd = Array(UnsafeBufferPointer(start: d, count: len)), bb = Array(UnsafeBufferPointer(start: b, count: len))
            var m = [Float](repeating: 0, count: len)
            for i in 0..<len { m[i] = x[i] - dd[i] - bb[i] }
            drums.append(dd); bass.append(bb); music.append(m)
        }
        return Stems(drums: AudioBuffer(sampleRate: rate, channels: drums), bass: AudioBuffer(sampleRate: rate, channels: bass),
                     music: AudioBuffer(sampleRate: rate, channels: music))
    }

    private struct SendablePointer: @unchecked Sendable {
        let p: UnsafeMutablePointer<Float>
        init(_ p: UnsafeMutablePointer<Float>) { self.p = p }
    }

    /// Writes the three layers beside each other as 24-bit WAVs and returns them, in `names` order.
    static func save(_ stems: Stems, to folder: URL, trackName: String) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var out: [URL] = []
        for (buf, name) in [(stems.drums, names[0]), (stems.bass, names[1]), (stems.music, names[2])] {
            let url = folder.appendingPathComponent("\(ProducerPack.fileSafe(trackName)) - \(name).wav")
            try WAVFile.write(url, buf, bits: 24)
            out.append(url)
        }
        return out
    }
}
