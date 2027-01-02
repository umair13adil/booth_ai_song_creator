import BoothSound
import Foundation

/// Sound kept for later, in memory made once.
final class Delay {
    private let buf: UnsafeMutablePointer<Float>
    let length: Int
    private var at = 0
    init(_ samples: Int) {
        length = max(1, samples)
        buf = .allocate(capacity: length)
        buf.initialize(repeating: 0, count: length)
    }
    deinit { buf.deallocate() }
    @inline(__always) func read() -> Float { buf[at] }
    /// Puts one in and gives the one from `length` samples ago.
    @inline(__always) @discardableResult func pass(_ x: Float) -> Float {
        let y = buf[at]
        buf[at] = x
        at += 1; if at == length { at = 0 }
        return y
    }
    /// The sound `lag` samples ago.
    @inline(__always) func back(_ lag: Double) -> Float {
        var p = Double(at) - lag
        if p < 0 { p += Double(length) }
        let i = Int(p), f = Float(p - Double(i))
        return buf[i % length] * (1 - f) + buf[(i + 1) % length] * f
    }
}

/// Hears the note while it's being sung. It only looks back, about 30 ms, so it holds up nothing.
final class LivePitch {
    static let lowHz = 65.0, highHz = 1100.0
    /// YIN's measure of how unlike the wave is to itself one vibration earlier: under this it's a note.
    static let starts = 0.15, holds = 0.3
    let rate: Int, every: Int, window: Int, longest: Int, shortest: Int, hop: Int
    let low1: Biquad, low2: Biquad
    private let past: UnsafeMutablePointer<Float>
    private let pastCount: Int
    private let unlike: UnsafeMutablePointer<Double>
    private var at = 0, skip = 0, wait = 0

    /// One vibration, in samples of the incoming sound. 0 while there's no note.
    private(set) var period = 0.0
    var voiced: Bool { period > 0 }
    var midi: Double { voiced ? 69 + 12 * log2(Double(rate) / period / 440) : .nan }

    init(rate: Int) {
        self.rate = rate
        every = max(1, Int((Double(rate) / 12000).rounded()))
        let r = Double(rate) / Double(every)
        shortest = Int(r / Self.highHz)
        longest = Int((r / Self.lowHz).rounded(.up))
        window = Int(r * 0.016)
        hop = max(1, Int(r * 0.0025))
        low1 = Biquad.lowPass(Double(rate), 2500, q: 0.54)
        low2 = Biquad.lowPass(Double(rate), 2500, q: 1.31)
        pastCount = 2 * (window + longest + 2)
        past = .allocate(capacity: pastCount); past.initialize(repeating: 0, count: pastCount)
        unlike = .allocate(capacity: longest + 2); unlike.initialize(repeating: 0, count: longest + 2)
    }
    deinit { past.deallocate(); unlike.deallocate() }

    /// Feeds one sample. True when the note was looked at again.
    func feed(_ x: Float) -> Bool {
        let y = low2.process(low1.process(x))
        skip += 1
        if skip < every { return false }
        skip = 0
        // Written twice, half the buffer apart, so the newest stretch is always in one piece.
        let half = pastCount / 2
        past[at] = y; past[at + half] = y
        at += 1; if at == half { at = 0 }
        wait += 1
        if wait < hop { return false }
        wait = 0
        look(past + at, half)
        return true
    }

    private func look(_ x: UnsafePointer<Float>, _ end: Int) {
        let now = x + (end - window)
        var power = 0.0
        for i in 0..<window { power += Double(now[i] * now[i]) }
        // About -60 dB: quieter than anyone sings.
        if power / Double(window) < 1e-6 { period = 0; return }
        var sum = 0.0
        for lag in 1...(longest + 1) {
            let other = x + (end - window - lag)
            var d: Float = 0
            for i in 0..<window { let e = now[i] - other[i]; d += e * e }
            sum += Double(d)
            unlike[lag] = Double(d) * Double(lag) / max(sum, 1e-12)
        }
        let limit = voiced ? Self.holds : Self.starts
        var best = 0
        // Stay with the note being sung if it still fits; otherwise the shortest vibration that fits.
        if voiced {
            let c = period / Double(every)
            let from = max(shortest, Int(c * 0.89)), to = min(longest, Int((c * 1.12).rounded(.up)))
            if from <= to { for lag in from...to where best == 0 || unlike[lag] < unlike[best] { best = lag } }
            if best > 0 && unlike[best] > Self.starts { best = 0 }
        }
        var lag = max(1, shortest)
        while best == 0 && lag <= longest {
            if unlike[lag] < limit {
                while lag < longest && unlike[lag + 1] < unlike[lag] { lag += 1 }
                best = lag
            }
            lag += 1
        }
        if best == 0 { period = 0; return }
        let a = unlike[best - 1], b = unlike[best], e = unlike[best + 1], curve = a - 2 * b + e
        let found = (Double(best) + (curve > 1e-9 ? min(max((a - e) / (2 * curve), -0.5), 0.5) : 0)) * Double(every)
        // A small step is followed most of the way, a new note at once.
        period = voiced && abs(found / period - 1) < 0.02 ? period + 0.6 * (found - period) : found
    }
}

/// The last moments of the singer's voice, and where in it the vocal cords last struck.
final class LiveInput {
    private let ring: UnsafeMutablePointer<Float>
    static let size = 16384, mask = 16383
    /// How many samples have come in.
    private(set) var now = 0
    init() { ring = .allocate(capacity: Self.size); ring.initialize(repeating: 0, count: Self.size) }
    deinit { ring.deallocate() }

    @inline(__always) func add(_ x: Float) { ring[now & Self.mask] = x; now += 1 }
    @inline(__always) subscript(i: Int) -> Float { i < 0 || i >= now || i < now - Self.size ? 0 : ring[i & Self.mask] }

    /// Between samples (cubic).
    @inline(__always) func at(_ p: Double) -> Float {
        let i = Int(p.rounded(.down))
        let f = Float(p - Double(i))
        let a = self[i - 1], b = self[i], c = self[i + 1], d = self[i + 2]
        return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))
    }

    /// The latest burst (the bright start of a vibration), from the last two vibrations.
    func burst(_ period: Double) -> Double {
        let parts = 24
        var re = 0.0, im = 0.0
        let step = period / Double(parts)
        for k in 1...(2 * parts) {
            let i = Int(Double(now - 1) - Double(k) * step)
            let d = Double(self[i] - self[i - 1])
            let angle = -2 * Double.pi * Double(k % parts) / Double(parts)
            re += d * d * cos(angle)
            im += d * d * sin(angle)
        }
        return Double(now - 1) + atan2(im, re) / (2 * .pi) * period
    }
}

/// Sings the incoming voice on another note or with another size of throat, as it comes in: one grain per vibration,
/// laid out again closer together or further apart. The voice is held up by at most about one vibration.
final class LiveGrains {
    struct Grain { var to = 0.0, from = 0.0, before = 1.0, after = 1.0, step = 1.0; var gain: Float = 0; var on = false }
    private var grains = [Grain](repeating: Grain(), count: 8)
    private var newest = 0
    private var next = -1.0, from = 0.0
    private(set) var late = 0.0
    private var dice: UInt32 = 0x9E37_79B9
    private var odd = false
    let input: LiveInput
    let rate: Int

    init(_ input: LiveInput, rate: Int) { self.input = input; self.rate = rate }

    private func roll() -> Double { dice ^= dice << 13; dice ^= dice >> 17; dice ^= dice << 5; return Double(dice) / Double(UInt32.max) }

    /// The next sample. `period` is 0 where there's no note: breath and consonants, which keep their pitch.
    func next(_ period: Double, _ ratio: Double, _ size: Double, _ rasp: Double) -> Float {
        let now = Double(input.now - 1)
        if next < 0 { next = now; from = now }
        if now >= next { start(period, ratio, size, rasp) }
        var y: Float = 0
        for k in 0..<grains.count where grains[k].on {
            let g = grains[k]
            let d = now - g.to
            if d >= g.after { grains[k].on = false; continue }
            if d <= -g.before { continue }
            let w = 0.5 + 0.5 * Float(cos(.pi * d / (d < 0 ? g.before : g.after)))
            y += w * g.gain * input.at(g.from + d * g.step)
        }
        return y
    }

    private func start(_ period: Double, _ ratio: Double, _ sizeIn: Double, _ rasp: Double) {
        let sung = period > 0
        // Breath and consonants pass as they are.
        let size = sung ? sizeIn : 1
        let source = sung ? period : Double(rate) * 0.004
        var gap = source / (sung ? ratio : 1)
        if sung && rasp > 0 { gap *= 1 + 0.05 * rasp * (roll() - 0.5) }
        let half = min(gap, source / size)
        if grains[newest].on { grains[newest].after = half }

        let to = next + gap
        // The least it must be behind for every sample of the grain to have been sung by the time it's needed.
        let least = 3 + (size > 1 ? half * (size - 1) : half * (1 - size))
        var mark = from + source
        if sung {
            // Drift towards the bursts, very slowly.
            var off = input.burst(source) - mark
            off -= (off / source).rounded() * source
            mark += 0.01 * off
        }
        // Whole vibrations are repeated or left out to stay just behind the singer.
        if to - mark < least { mark -= ((least - (to - mark)) / source).rounded(.up) * source }
        else if to - mark >= least + source { mark += ((to - mark - least) / source).rounded(.down) * source }
        from = mark
        late += 0.02 * (to - mark - late)

        odd.toggle()
        var gain = min(max(gap / half, 1), 4).squareRoot()
        if sung && rasp > 0 { gain *= 1 - rasp * (odd ? 0.55 : 0) - 0.3 * rasp * roll() }
        newest = (newest + 1) % grains.count
        grains[newest] = Grain(to: to, from: mark, before: half, after: half, step: size, gain: Float(gain), on: true)
        next = to
    }
}

/// Booth's room, one sample at a time (the same Freeverb as the offline reverb).
final class LiveRoom {
    private var combs: [[(buf: [Float], idx: Int, store: Float)]]
    private var allpasses: [[(buf: [Float], idx: Int)]]
    let feedback: Float, damp: Float

    init(rate: Int, size: Double, damp: Double) {
        let scale = Double(rate) / 44100
        let c = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617], a = [556, 441, 341, 225], spread = 23
        combs = (0..<2).map { side in c.map { (buf: [Float](repeating: 0, count: max(1, Int(Double($0 + side * spread) * scale))), idx: 0, store: 0) } }
        allpasses = (0..<2).map { side in a.map { (buf: [Float](repeating: 0, count: max(1, Int(Double($0 + side * spread) * scale))), idx: 0) } }
        feedback = Float(size); self.damp = Float(damp)
    }

    func next(_ x: Float) -> (Float, Float) { (one(0, x * 0.04), one(1, x * 0.04)) }

    private func one(_ side: Int, _ x: Float) -> Float {
        var s: Float = 0
        for k in 0..<combs[side].count {
            let i = combs[side][k].idx
            let y = combs[side][k].buf[i]
            combs[side][k].store = y * (1 - damp) + combs[side][k].store * damp
            combs[side][k].buf[i] = x + combs[side][k].store * feedback
            combs[side][k].idx = i + 1 == combs[side][k].buf.count ? 0 : i + 1
            s += y
        }
        for k in 0..<allpasses[side].count {
            let i = allpasses[side][k].idx
            let b = allpasses[side][k].buf[i]
            allpasses[side][k].buf[i] = s + b * 0.5
            allpasses[side][k].idx = i + 1 == allpasses[side][k].buf.count ? 0 : i + 1
            s = -s + b
        }
        return s
    }
}

/// One live sound at work: a microphone in, the changed and tuned voice out on both sides, sample by sample.
/// Makes nothing new in memory while it runs, because a pause to tidy up memory would be heard.
public final class LiveVoice {
    let s: LiveSettings
    let rate: Int
    let rumble: Biquad, body: Biquad, presence: Biquad, air: Biquad, breath: Biquad, lowCut: Biquad
    let pitch: LivePitch
    let input = LiveInput()
    let lead: LiveGrains
    var copies: [(copy: LiveCopy, grains: LiveGrains, later: Delay, left: Float, right: Float)]
    let size: Double, rasp: Double, breathing: Double, ring: Double, speed: Double
    var copyRatios: [Double]
    let octaves: Int
    let plain: Bool
    let scale: [Int]
    let manyNotes: Bool
    let echoLeft: Delay, echoRight: Delay, comb: Delay
    let echoDark: Biquad
    let room: LiveRoom?
    let echo: Float, repeatGain: Float, wet: Float
    var gate = 0.0, level = 0.0, loud = 0.0, limit = 1.0, move = 0.0, combLag = 0.0
    var ratio = 1.0, squeezeGain = 1.0
    var breathLevel: Float = 0
    var target: Int?
    var dice: UInt32 = 2_463_534_242

    /// The note being sung and the one the voice is taken to, as MIDI numbers. NaN without a note.
    public private(set) var sung = Double.nan
    public private(set) var heard = Double.nan
    /// How long this sound holds the voice up, in seconds.
    public var delay: Double { plain ? 0 : lead.late / Double(rate) }

    /// How often LivePitch looks.
    static let hop = 0.0025

    public init(_ settings: LiveSettings, rate: Int) {
        s = settings
        self.rate = rate
        let a = min(max(s.amount, 0), 1)
        let v = s.sound
        size = pow(v.size, a)
        rasp = v.rasp * a
        breathing = v.air * a
        ring = v.ring * a
        speed = s.speedMs < 1 ? 1 : 1 - exp(-Self.hop / (s.speedMs / 1000))
        let notes = s.notes.count == 12 && s.notes.contains(true) ? s.notes : [Bool](repeating: true, count: 12)
        scale = (0..<128).filter { notes[$0 % 12] }
        manyNotes = notes.filter { $0 }.count > 8
        let r = Double(rate)
        rumble = Biquad.highPass(r, 75)
        body = Biquad.lowShelf(r, 220, db: v.bodyDb * a)
        presence = Biquad.peak(r, 3200, db: v.presenceDb * a, q: 1.1)
        air = Biquad.highShelf(r, 9000, db: v.airDb * a)
        breath = Biquad.highPass(r, 2800)
        lowCut = Biquad.highPass(r, 160)
        pitch = LivePitch(rate: rate)
        lead = LiveGrains(input, rate: rate)
        let inp = input
        copies = v.copies.map { c in
            let angle = (c.pan + 1) * .pi / 4
            let g = c.gain * a * 1.414
            return (c, LiveGrains(inp, rate: rate), Delay(Int(r * c.delayMs / 1000) + 2), Float(g * cos(angle)), Float(g * sin(angle)))
        }
        copyRatios = [Double](repeating: 1, count: v.copies.count)
        octaves = a >= 0.5 ? 12 * v.octaves : 0
        // With nothing to change, the voice goes straight through.
        plain = s.tune <= 0.01 && octaves == 0 && abs(size - 1) < 0.002 && rasp <= 0 && ring <= 0
        let space = min(max(s.space, 0), 2)
        echo = Float(v.echo * space)
        repeatGain = Float(min(0.55, 0.15 + v.echo * space))
        echoLeft = Delay(Int(r * v.echoMs / 1000))
        echoRight = Delay(Int(r * v.echoMs / 1000))
        echoDark = Biquad.lowPass(r, 4500)
        wet = Float(v.room * space)
        room = wet > 0 ? LiveRoom(rate: rate, size: 0.7 + 0.28 * v.roomSize, damp: 0.35) : nil
        comb = Delay(rate / 60)
    }

    public func process(_ mic: UnsafePointer<Float>, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        let r = Double(rate)
        for i in 0..<n {
            var x = rumble.process(mic[i].isFinite ? mic[i] : 0)
            // Between lines the room is turned down.
            level = max(Double(abs(x)), level * (1 - 1 / (0.06 * r)))
            let open = level > 0.004 ? 1 : max(0.15, level / 0.004)
            gate += (open - gate) * (open > gate ? 1 / (0.001 * r) : 1 / (0.08 * r))
            x *= Float(gate)

            input.add(x)
            if pitch.feed(x) { follow() }
            var y = plain ? x : lead.next(pitch.period, ratio, size, rasp)

            if ring > 0 { y = ringing(y) }
            if breathing > 0 {
                dice ^= dice << 13; dice ^= dice >> 17; dice ^= dice << 5
                breathLevel += (abs(x) - breathLevel) * Float(1 / (0.006 * r))
                y = y * Float(1 - 0.35 * breathing) + breath.process((Float(dice) / Float(UInt32.max) - 0.5) * 3.2 * breathLevel * Float(breathing))
            }
            if rasp > 0 { y += Float(0.5 * rasp) * (tanh(5 * y) / 3 - y) }

            y = even(air.process(presence.process(body.process(y))))
            var l = y, rr = y
            for k in 0..<copies.count {
                let c = copies[k]
                let z = c.later.pass(c.grains.next(pitch.period, copyRatios[k], size * c.copy.size, 0))
                l += z * c.left * Float(squeezeGain)
                rr += z * c.right * Float(squeezeGain)
            }
            if echo > 0 {
                let el = echoLeft.read(), er = echoRight.read()
                echoLeft.pass(echoDark.process(lowCut.process(y) + er * repeatGain))
                echoRight.pass(el * repeatGain + 0.3 * y)
                l += el * echo
                rr += er * echo
            }
            if let room {
                let (wl, wr) = room.next((l + rr) * 0.5)
                l += wl * wet
                rr += wr * wet
            }
            // Never over -1 dB: this goes straight to someone's ears.
            let peak = Double(max(abs(l), abs(rr)))
            limit = min(1, limit + (1 - limit) / (0.1 * r))
            if peak * limit > 0.89 { limit = 0.89 / peak }
            left[i] = l * Float(limit)
            right[i] = rr * Float(limit)
        }
    }

    /// Loud and soft words brought closer together.
    private func even(_ y: Float) -> Float {
        let a = Double(abs(y)), r = Double(rate)
        loud += (a - loud) * (a > loud ? 1 / (0.004 * r) : 1 / (0.09 * r))
        let over = 20 * log10(loud + 1e-9) + 14 + 14 * s.sound.smooth
        let squeeze = over > 0 ? -over * (1 - 1 / (1.4 + 3.6 * s.sound.smooth)) : 0
        squeezeGain = pow(10, (squeeze + 7 * s.sound.smooth) / 20)
        return y * Float(squeezeGain)
    }

    /// A tube that rings on the note being sung.
    private func ringing(_ y: Float) -> Float {
        let lag = min(Double(comb.length - 3), pitch.voiced ? pitch.period / ratio : Double(rate) / 110)
        combLag = combLag == 0 ? lag : combLag + (lag - combLag) * (1 / (0.004 * Double(rate)))
        let back = comb.back(combLag)
        comb.pass(y + 0.78 * back)
        return y * Float(1 - 0.5 * ring) + back * Float(0.5 * ring)
    }

    /// The note was looked at again: decide where the voice should be.
    private func follow() {
        let midi = pitch.midi
        sung = midi
        if midi.isNaN { heard = .nan; target = nil; return }
        if s.tune > 0.01 {
            var best = scale[0]
            for n in scale where abs(Double(n) - midi) < abs(Double(best) - midi) { best = n }
            // Stay on a note until the voice has clearly left it, or vibrato would make it flicker.
            let starting = target == nil
            if let t = target, abs(Double(t) - midi) <= abs(Double(best) - midi) + 0.25 {} else { target = best }
            // Weaker settings also go only part of the way.
            let to = min(max((Double(target!) - midi) * min(1, s.tune * 1.6), -3), 3)
            if starting { move *= 0.5 }
            move += (to - move) * speed
        } else { move = 0 }
        let up = move + Double(octaves)
        heard = midi + up
        ratio = pow(2, up / 12)
        for k in 0..<copies.count {
            let c = copies[k].copy
            copyRatios[k] = pow(2, (up + Double(12 * c.octaves) + c.cents / 100 + Double(c.scaleSteps == 0 ? 0 : step(c.scaleSteps))) / 12)
        }
    }

    /// Semitones to the note so many steps up the scale. Without a scale of the singer's own it's a plain double.
    private func step(_ steps: Int) -> Int {
        guard let t = target, !manyNotes, let i = scale.firstIndex(of: t) else { return 0 }
        return i + steps < 0 || i + steps >= scale.count ? 0 : scale[i + steps] - t
    }
}

/// The voice changer: sings the picked sound, and slides over to another one while the singer goes on.
/// `settings` can be set from any thread; the last one wins.
public final class LiveChanger: @unchecked Sendable {
    private var now: LiveVoice
    private var coming: LiveVoice?
    private var asked: LiveVoice?
    private let lock = NSLock()
    private var done = 0
    private let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    let rate: Int
    /// The new sound listens for a moment before it is heard, so it starts on the right note.
    let warm: Int, fade: Int

    public init(_ settings: LiveSettings, rate: Int) {
        self.rate = rate
        now = LiveVoice(settings, rate: rate)
        warm = Int(Double(rate) * 0.045); fade = Int(Double(rate) * 0.03)
        left = .allocate(capacity: 256); left.initialize(repeating: 0, count: 256)
        right = .allocate(capacity: 256); right.initialize(repeating: 0, count: 256)
    }
    deinit { left.deallocate(); right.deallocate() }

    /// A new sound, made on the caller's thread and handed over.
    public func use(_ settings: LiveSettings) {
        let v = LiveVoice(settings, rate: rate)
        lock.lock(); asked = v; lock.unlock()
    }

    public var delay: Double { now.delay }
    public var sung: Double { now.sung }
    public var heard: Double { now.heard }

    public func process(_ mic: UnsafePointer<Float>, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ count: Int) {
        var from = 0
        while from < count {
            let n = min(256, count - from)
            part(mic + from, l + from, r + from, n)
            from += n
        }
    }

    private func part(_ mic: UnsafePointer<Float>, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        now.process(mic, l, r, n)
        if coming == nil, lock.try() {
            if let a = asked { coming = a; asked = nil; done = 0 }
            lock.unlock()
        }
        guard let c = coming else { return }
        c.process(mic, left, right, n)
        for i in 0..<n {
            let g = min(max(Float(done - warm) / Float(fade), 0), 1)
            l[i] += (left[i] - l[i]) * g
            r[i] += (right[i] - r[i]) * g
            done += 1
        }
        if done >= warm + fade { now = c; coming = nil }
    }
}
