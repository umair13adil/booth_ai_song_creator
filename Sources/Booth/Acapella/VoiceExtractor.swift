import BoothSound
import Foundation

/// Takes the singing out of a finished song. A port of the Windows app's Booth.Core/Acapella/VoiceExtractor.
enum VoiceExtractor {
    static let shortest = 1.0, longest = 15.0 * 60
    /// The model hears 8 seconds at a time. The stretches overlap by one second, and there one fades into the next.
    static let step = 7 * SongSpectrum.rate, fade = SongSpectrum.rate * 8 / 10, lead = SongSpectrum.rate / 2

    /// Throws with words for the singer when there's nothing to do with this file.
    static func check(_ song: AudioBuffer) throws {
        if song.seconds < shortest { throw QuickError("That file is too short to take a vocal out of.") }
        if song.seconds > longest { throw QuickError("That file is longer than 15 minutes. Cut it into parts first.") }
        if song.peak() < 0.001 { throw QuickError("That file is silent. Pick another one.") }
    }

    /// The song as the model wants it: 44.1 kHz stereo.
    static func prepare(_ song: AudioBuffer) -> AudioBuffer {
        let s = song.sampleRate == SongSpectrum.rate ? song : Resampler.to(song, rate: SongSpectrum.rate)
        switch s.channels.count {
        case 2: return s
        case 1: return AudioBuffer(sampleRate: s.sampleRate, channels: [s.channels[0], s.channels[0]])
        default: return AudioBuffer(sampleRate: s.sampleRate, channels: [s.channels[0], s.channels[1]])
        }
    }

    /// How many stretches the model will hear.
    static func starts(_ length: Int) -> [Int] {
        var out: [Int] = []
        var at = -lead
        repeat { out.append(at); at += step } while at + SongSpectrum.samples - step < length
        return out
    }

    /// `song` comes from `prepare`. The voice comes back just as long, and at the level it has in the song.
    /// `progress` gets the fraction done and the seconds left (nil until there's something to go by).
    static func extract(_ song: AudioBuffer, net: VoiceHearing, progress: ((Double, Double?) -> Void)? = nil,
                        cancelled: () -> Bool = { false }) throws -> AudioBuffer {
        let n = SongSpectrum.samples
        var vl = [Float](repeating: 0, count: song.length), vr = vl
        var weight = [Float](repeating: 0, count: song.length)
        var spectrum = [Float](repeating: 0, count: SongSpectrum.length), sung = spectrum
        var left = [Float](repeating: 0, count: n), right = left
        // It starts a little early, so the song's first second isn't at the edge of what the model hears.
        let all = starts(song.length)
        progress?(0, nil)
        let clock = Date()
        for (k, at) in all.enumerated() {
            if cancelled() { throw CancellationError() }
            let l = piece(song.channels[0], at), r = piece(song.channels[1], at)
            // Nothing there: silence has no voice in it.
            if l.contains(where: { $0 != 0 }) || r.contains(where: { $0 != 0 }) {
                SongSpectrum.forward(l, r, into: &spectrum)
                try autoreleasepool { try net.run(spectrum, into: &sung) }
                SongSpectrum.back(sung, left: &left, right: &right)
            } else {
                for i in 0..<n { left[i] = 0; right[i] = 0 }
            }
            var i = max(0, -at)
            while i < n && at + i < song.length {
                let w = min(1, (Float(min(i, n - 1 - i)) + 1) / Float(fade))
                vl[at + i] += left[i] * w
                vr[at + i] += right[i] * w
                weight[at + i] += w
                i += 1
            }
            let done = Double(k + 1) / Double(all.count)
            progress?(done, Date().timeIntervalSince(clock) * (1 - done) / done)
        }
        for i in 0..<song.length {
            vl[i] /= weight[i]
            vr[i] /= weight[i]
            guard vl[i].isFinite && vr[i].isFinite else { throw AcapellaError.noAnswer }
        }
        return AudioBuffer(sampleRate: song.sampleRate, channels: [vl, vr])
    }

    /// One stretch of the song. Before its start and after its end it is mirrored, so nothing begins with a jump.
    static func piece(_ x: [Float], _ at: Int) -> [Float] {
        var y = [Float](repeating: 0, count: SongSpectrum.samples)
        for i in 0..<y.count {
            var j = at + i
            if j < 0 { j = -j }
            if j >= x.count { j = 2 * (x.count - 1) - j }
            if j >= 0 && j < x.count { y[i] = x[j] }
        }
        return y
    }

    /// The rest of the song: the band without the singer.
    static func without(_ song: AudioBuffer, _ voice: AudioBuffer) -> AudioBuffer {
        AudioBuffer(sampleRate: song.sampleRate, channels: song.channels.enumerated().map { k, c in
            let v = voice.channels[k]
            return (0..<c.count).map { c[$0] - v[$0] }
        })
    }
}
