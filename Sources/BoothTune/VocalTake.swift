import BoothSound
import Foundation

/// Why a recording can't be tuned, in words for the singer.
public struct TuneError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// A recording Booth has listened to closely, ready to be tuned any number of ways. Nothing here changes the recording.
public final class VocalTake: @unchecked Sendable {
    public static let shortest = 1.0, longest = 15.0 * 60
    /// Below this, what was dropped in is probably not a vocal alone.
    public static let clearEnough = 0.75

    public let audio: AudioBuffer
    public let pitch: PitchTrack
    /// The key the notes fit best. Nil when none stands out.
    public let key: TuneKey?
    /// For echoes, when the vocal gets a finished sound.
    public let bpm: Double
    /// How much of the sound is one clear voice, 0 to 1.
    public let clear: Double
    private let shifter: VoiceShifter
    private var cleaned: [[Float]]?
    private let lock = NSLock()

    init(audio: AudioBuffer, pitch: PitchTrack, analysis: [Float], bpm: Double) {
        self.audio = audio
        self.pitch = pitch
        self.bpm = min(max(bpm, 50), 200)
        shifter = VoiceShifter(audio.mono(), sampleRate: audio.sampleRate, pitch: pitch)
        key = Self.findKey(pitch)
        clear = Self.clarity(analysis, pitch)
    }

    /// Listens to a recording. Throws with words for the singer when it can't be tuned. `bpm` sets the echoes' timing.
    public static func listen(_ audio: AudioBuffer, bpm: Double = 100) throws -> VocalTake {
        if audio.seconds < shortest { throw TuneError("That recording is too short to tune.") }
        if audio.seconds > longest { throw TuneError("That recording is longer than 15 minutes. Cut it into parts first.") }
        if audio.peak() < 0.001 { throw TuneError("That recording is silent. Pick another one.") }
        let x = PitchTrack.analysisRate(audio)
        let pitch = PitchTrack.of(analysis: x)
        let voiced = pitch.voiced().reduce(0) { $0 + $1.to - $1.from }
        if Double(voiced) * PitchTrack.frameSeconds < 0.5 { throw TuneError("Booth can't hear any singing in that recording.") }
        return VocalTake(audio: audio, pitch: pitch, analysis: x, bpm: bpm)
    }

    static let majorProfile = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minorProfile = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    static func findKey(_ pitch: PitchTrack) -> TuneKey? {
        // Every note counts as the semitone it's nearest to, once the singer's own lean is allowed for.
        let all = TuneContext(key: TuneKey(root: 0, minor: false), allowed: [Bool](repeating: true, count: 12))
        let notes = VoiceTuner.notes(pitch, all)
        guard let lastNote = notes.last else { return nil }
        // A long note doesn't say more about the key than a few ordinary ones do. The last one does: tunes like to end at home.
        var hist = [Double](repeating: 0, count: 12)
        for n in notes { hist[TuneContext.pc(n.target)] += min(0.3, n.seconds * n.steady) }
        let sum = hist.reduce(0, +)
        if sum <= 0 { return nil }
        hist[TuneContext.pc(lastNote.target)] += 0.1 * sum
        func corr(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
            var num = 0.0, da = 0.0, db = 0.0
            for i in 0..<12 { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) * (a[i] - ma); db += (b[i] - mb) * (b[i] - mb) }
            return num / max((da * db).squareRoot(), 1e-9)
        }
        let total = hist.reduce(0, +)
        var best: (key: TuneKey, score: Double, rank: Double)?
        for root in 0..<12 {
            for minor in [false, true] {
                let prof = minor ? minorProfile : majorProfile
                let k = TuneKey(root: root, minor: minor)
                let score = corr(hist, (0..<12).map { prof[TuneContext.pc($0 - root)] })
                let ctx = TuneContext(key: k)
                let inside = (0..<12).filter { ctx.inScale($0) }.map { hist[$0] }.reduce(0, +) / total
                if best == nil || score + inside > best!.rank { best = (k, score, score + inside) }
            }
        }
        guard let b = best, b.score > 0.4 else { return nil }
        return b.key
    }

    /// The share of the loud moments that have one clear pitch.
    static func clarity(_ x: [Float], _ pitch: PitchTrack) -> Double {
        let hop = 60
        var level = [Float](repeating: 0, count: pitch.midi.count)
        for f in level.indices {
            var e = 0.0
            let a = max(0, f * hop - 200), b = min(x.count, f * hop + 200)
            if b > a { for i in a..<b { e += Double(x[i] * x[i]) } }
            level[f] = Float((e / Double(max(1, b - a))).squareRoot())
        }
        let sorted = level.sorted()
        guard !sorted.isEmpty else { return 0 }
        let loud = 0.15 * sorted[Int(Double(sorted.count - 1) * 0.95)]
        var voiced = 0, all = 0
        for f in level.indices where level[f] >= loud {
            all += 1
            if !pitch.midi[f].isNaN { voiced += 1 }
        }
        return all == 0 ? 0 : Double(voiced) / Double(all)
    }

    // MARK: - The notes

    static func context(_ s: TuneSettings) -> TuneContext {
        TuneContext(key: s.key, allowed: s.notes?.count == 12 && s.notes!.contains(true) ? s.notes : nil, strict: s.strict)
    }

    /// The sung notes, with the note each one goes to under these settings, changes by hand included.
    public func notes(_ s: TuneSettings) -> [SungNote] {
        VoiceTuner.notes(pitch.from(a4: s.a4), Self.context(s)).map { n in
            var m = n
            if let to = s.fixes[n.from]?.note { m.target = to }
            return m
        }
    }

    /// The voice as sung, counted from the reference pitch.
    public func sung(_ s: TuneSettings) -> [Float] { pitch.from(a4: s.a4).midi }

    /// Where the voice is after tuning, per frame, for the picture.
    public func tunedPitch(_ s: TuneSettings) -> [Float] {
        let p = pitch.from(a4: s.a4), ctx = Self.context(s)
        let c = VoiceTuner.correction(p, VoiceTuner.notes(p, ctx), s, ctx)
        return zip(p.midi, c).map { $0 + $1 }
    }

    // MARK: - The sound

    /// The tuned vocal. Dry, it has the channels, length and level of the recording.
    public func render(_ s: TuneSettings) throws -> AudioBuffer {
        let ctx = Self.context(s)
        let p = pitch.from(a4: s.a4)
        let curve = VoiceTuner.correction(p, VoiceTuner.notes(p, ctx), s, ctx)
        let from = source(s)
        try Task.checkCancellation()
        var lead = AudioBuffer(sampleRate: audio.sampleRate, channels: from.map { c in shifter.shift({ t in Double(VoiceTuner.read(curve, t)) }, source: c) })
        try Task.checkCancellation()
        // The harmonies follow the notes the lead ends up on.
        let voices = VoiceTuner.backing(shifter, rate: audio.sampleRate, pitch: p, notes: notes(s), style: s.harmony, ctx: ctx)
        try Task.checkCancellation()
        let sound = s.finish.flatMap { f in QuickSound.quickPresets.first { $0.name == f } }
        if sound == nil && voices.isEmpty {
            if lead.peak() > 0.99 { lead.gain(0.99 / lead.peak()) }
            return lead
        }
        // The lead and its backing voices go through the vocal chain together, the voices panned and set under the lead.
        let mono = lead.mono()
        let scale = mono.reduce(Float(0)) { max($0, abs($1)) }
        let opts = VocalChain.Options(bpm: bpm, rumbleFilter: sound != nil, normalize: false, effects: sound != nil)
        let v = sound ?? QuickSound.quickPresets[0]
        var out = VocalChain.process(AudioBuffer(sampleRate: audio.sampleRate, channels: [mono.map { $0 * (scale > 1e-5 ? 0.708 / scale : 1) }]), sound: v, options: opts)
        let level = Float(pow(10, s.harmonyDb / 20)) * (scale > 1e-5 ? 0.708 / scale : 1)
        for h in voices {
            let wet = VocalChain.process(AudioBuffer(sampleRate: audio.sampleRate, channels: [h.samples.map { $0 * level }]), sound: v, options: opts)
            let angle = (h.pan + 1) * .pi / 4
            let gl = Float(cos(angle)) * 1.41, gr = Float(sin(angle)) * 1.41
            for i in 0..<min(out.length, wet.length) {
                out.channels[0][i] += wet.channels[0][i] * gl
                out.channels[1][i] += wet.channels[1][i] * gr
            }
        }
        if out.peak() > 0.944 { out.gain(0.944 / out.peak()) }
        return out
    }

    /// The recording as it was sung, as loud as the tuned one, or the louder of the two would seem better.
    public func asSung(_ tuned: AudioBuffer) -> AudioBuffer {
        var plain = audio
        let want = Loudness.integrated(tuned), have = Loudness.integrated(plain)
        if want > Loudness.silence && have > Loudness.silence { plain.gain(Float(pow(10, min(max(want - have, -24), 24) / 20))) }
        if plain.peak() > 0.99 { plain.gain(0.99 / plain.peak()) }
        return plain
    }

    func source(_ s: TuneSettings) -> [[Float]] {
        guard s.clean else { return audio.channels }
        lock.lock(); defer { lock.unlock() }
        if let c = cleaned { return c }
        let c = audio.channels.map { NoiseCleanup.process($0) }
        cleaned = c
        return c
    }
}
