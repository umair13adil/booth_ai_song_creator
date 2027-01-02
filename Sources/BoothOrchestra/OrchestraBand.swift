import Foundation

/// A note that sounded, for the stage's animation and the MIDI export. Bar and step are the performance's own
/// (after any jumps), so a recording plays back exactly as it was heard.
public struct PlayedNote: Hashable, Sendable {
    public var instrument: Instrument
    public var bar: Int
    public var step: Int
    public var steps: Int
    public var midi: Int
    public var velocity: Int
    public var accent: Bool
    public init(_ instrument: Instrument, bar: Int, step: Int, steps: Int, midi: Int, velocity: Int, accent: Bool) {
        self.instrument = instrument; self.bar = bar; self.step = step; self.steps = steps; self.midi = midi; self.velocity = velocity; self.accent = accent
    }
}

/// The orchestra's audio: reads the score board one bar ahead and plays it on the sample clock.
/// The clock is the sample counter, so the band never drifts and never waits for an agent: if a phrase is missing
/// the Conductor has already put a fallback there. Everything in `render` is fast enough for the audio callback.
public final class OrchestraBand: @unchecked Sendable {
    public let board: ScoreBoard
    public let sampleRate: Int
    public static let countInBars = 2
    public static let maxVoices = 96
    /// Master level into a soft limiter: the full orchestra at its peak lands near -12 dBFS RMS with headroom.
    static let master = 0.25

    private let gate = NSLock()
    private var pending: [(at: Int, voice: OrchestraVoice)] = []
    private var voices: [OrchestraVoice] = []
    private let hall: LiveReverb
    private let barSamples: Int, lookAhead: Int
    private let stepSamples: Double
    private var pos = 0
    private var nextBar = 1                 // the performance bar planned next
    private var planBarNext = 1             // which plan bar it plays
    private var jumpTo: Int?
    private var seed: UInt32 = 1
    private var levels = [Double](repeating: 0, count: Instrument.allCases.count)
    private var peak = [Double](repeating: 0, count: Instrument.allCases.count)
    private var played: [PlayedNote] = []
    private var started: [PlayedNote] = []
    private var barMap: [Int: Int] = [:]
    private var bar = 0, planBar = 0
    private var finished = false
    private let palette: OrchestraPalette

    /// The mix and each instrument, for the live waveform.
    public let tap: SpectrumTap

    public init(_ board: ScoreBoard, sampleRate: Int = 48000) {
        self.board = board
        self.sampleRate = sampleRate
        barSamples = Int((board.plan.brief.barSeconds * Double(sampleRate)).rounded())
        stepSamples = Double(barSamples) / 16
        lookAhead = Int(0.15 * Double(sampleRate))
        hall = LiveReverb(rate: sampleRate, size: 0.9, damp: 0.4)
        tap = SpectrumTap(sampleRate: sampleRate)
        palette = board.plan.brief.palette
        played.reserveCapacity(4096)
    }

    @inline(__always) private func locked<T>(_ f: () -> T) -> T { gate.lock(); defer { gate.unlock() }; return f() }

    public var position: Int { locked { pos } }
    public var seconds: Double { Double(position) / Double(sampleRate) }
    /// The plan bar that is sounding now (0 during the count-in).
    public var currentPlanBar: Int { locked { planBar } }
    /// The performance bar sounding now (0 during the count-in).
    public var currentBar: Int { locked { bar } }
    /// Beat 0..<4 within the bar, for the stage.
    public var beat: Double {
        locked {
            bar == 0 ? 0 : Double((pos - Self.countInBars * barSamples) % barSamples) / Double(barSamples) * 4
        }
    }
    public var isFinished: Bool { locked { finished } }

    /// Jump to the plan bar `bar` at the next phrase edge.
    public func jump(to bar: Int) { locked { jumpTo = min(max(bar, 1), board.plan.totalBars) } }

    /// The plan bar that will be planned next: the Conductor keeps phrases ready from here.
    public var nextPlanBar: Int { locked { planBarNext } }

    /// Recent loudness of each instrument, 0..1, for the meters.
    public func level(_ i: Instrument) -> Double { locked { min(1, levels[i.rawValue] * 2.5) } }

    public var playedNotes: [PlayedNote] { locked { played } }

    /// Notes that started since the last call, for the stage's flashes.
    public func drainStarted() -> [PlayedNote] { locked { let s = started; started.removeAll(keepingCapacity: true); return s } }

    /// Which plan bar each performance bar played (jumps make them differ).
    public var bars: [Int: Int] { locked { barMap } }

    /// Fills `frames` stereo frames into two channel buffers (the audio callback's own memory; nothing is allocated here
    /// except when a bar is planned).
    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        gate.lock(); defer { gate.unlock() }
        for k in 0..<peak.count { peak[k] = 0 }
        let countIn = Self.countInBars * barSamples
        for f in 0..<frames {
            let p = pos + f
            if !finished && p >= countIn + (nextBar - 1) * barSamples - lookAhead { planNext(start: countIn + (nextBar - 1) * barSamples) }
            if p < countIn && p % (barSamples / 4) == 0 { tick(at: p, first: p % barSamples == 0) }

            if !pending.isEmpty {
                var i = pending.count - 1
                while i >= 0 {
                    if pending[i].at <= p {
                        if voices.count >= Self.maxVoices { voices.removeFirst() }
                        voices.append(pending[i].voice)
                        pending.remove(at: i)
                    }
                    i -= 1
                }
            }

            var l = 0.0, r = 0.0, send = 0.0
            var v = voices.count - 1
            while v >= 0 {
                let voice = voices[v]
                let y = voice.next()
                let pan = voice.pan
                l += y * (1 - max(0, pan))
                r += y * (1 + min(0, pan))
                send += y * voice.send
                let inst = voice.instrument.rawValue
                peak[inst] = max(peak[inst], abs(y))
                tap.add(voice.instrument, y)
                if voice.done { voices.remove(at: v) }
                v -= 1
            }
            let (wl, wr) = hall.next(Float(send))
            let ol = Float(tanh((l + Double(wl) * 6) * Self.master))
            let or = Float(tanh((r + Double(wr) * 6) * Self.master))
            left[f] = ol
            right[f] = or
            tap.addMix((ol + or) * 0.5)
            tap.advance()
        }
        let fall = pow(0.5, Double(frames) / (0.15 * Double(sampleRate)))
        for i in 0..<levels.count { levels[i] = max(levels[i] * fall, peak[i]) }
        pos += frames
        updateBar()
    }

    private func updateBar() {
        let countIn = Self.countInBars * barSamples
        if pos < countIn { bar = 0; planBar = 0; return }
        let b = (pos - countIn) / barSamples + 1
        if b == bar { return }
        bar = b
        planBar = barMap[b] ?? planBar
        // The board only needs what is still to come, and what the agents read back.
        if b % 16 == 0 { board.trim(before: planBar - 2 * board.phraseBars) }
        if played.count > 20000 { played.removeFirst(played.count - 20000) }
        if started.count > 512 { started.removeFirst(started.count - 512) }
    }

    /// Plans the performance bar `nextBar`, which starts at sample `start`.
    private func planNext(start: Int) {
        // A jump lands on a phrase edge of the plan.
        if let j = jumpTo, (planBarNext - 1) % board.phraseBars == 0 {
            planBarNext = board.phraseStart(j)
            jumpTo = nil
        }
        if planBarNext > board.plan.totalBars { finished = true; return }
        barMap[nextBar] = planBarNext
        for n in board.notesFor(planBarNext) {
            let stepInBar = n.step % PhraseChecker.stepsPerBar
            let at = start + Int(Double(stepInBar) * stepSamples)
            let secs = Double(n.steps) * stepSamples / Double(sampleRate)
            pending.append((at, OrchestraVoice(n.instrument, midi: n.midi, velocity: n.velocity, lengthSeconds: secs, accent: n.accent,
                                               sampleRate: sampleRate, seed: seed, palette: palette)))
            seed &+= 1
            let pn = PlayedNote(n.instrument, bar: nextBar, step: stepInBar, steps: n.steps, midi: n.midi, velocity: n.velocity, accent: n.accent)
            played.append(pn)
            started.append(pn)
        }
        nextBar += 1
        planBarNext += 1
    }

    /// The count-in: a soft tick on each beat, louder on the first.
    private func tick(at: Int, first: Bool) {
        pending.append((at, OrchestraVoice(.percussion, midi: 36, velocity: first ? 70 : 40, lengthSeconds: 0.1, accent: false, sampleRate: sampleRate, seed: seed)))
        seed &+= 1
    }

    /// Plays recorded notes again, offline, for saving a file: the same sounds, with no board and no agents. Also
    /// gives how loud each instrument is at each video frame (`fps` a second), for the short's animation.
    public static func renderOffline(_ notes: [PlayedNote], bpm: Int, sampleRate: Int, tailSeconds: Int = 4, palette: OrchestraPalette = .hybrid,
                                     fps: Int = 30, progress: ((Double) -> Void)? = nil) -> OfflineRender {
        let barSamples = 240.0 / Double(max(bpm, 30)) * Double(sampleRate)
        let step = barSamples / 16
        let lastBar = notes.map(\.bar).max() ?? 1
        let total = Int(Double(lastBar) * barSamples) + tailSeconds * sampleRate
        var left = [Float](repeating: 0, count: total), right = [Float](repeating: 0, count: total)
        let perFrame = max(1, sampleRate / fps)
        let frames = total / perFrame + 1
        var env = Instrument.allCases.map { _ in [Float](repeating: 0, count: frames) }
        let hall = LiveReverb(rate: sampleRate, size: 0.9, damp: 0.4)
        let queue = notes.enumerated().map { (k, n) in (at: Int(Double(n.bar - 1) * barSamples + Double(n.step) * step), note: n, seed: UInt32(truncatingIfNeeded: k + 1)) }
            .sorted { $0.at < $1.at }
        var voices: [OrchestraVoice] = []
        var qi = 0
        for p in 0..<total {
            while qi < queue.count && queue[qi].at <= p {
                let q = queue[qi]; qi += 1
                if voices.count >= maxVoices { voices.removeFirst() }
                voices.append(OrchestraVoice(q.note.instrument, midi: q.note.midi, velocity: q.note.velocity, lengthSeconds: Double(q.note.steps) * step / Double(sampleRate),
                                             accent: q.note.accent, sampleRate: sampleRate, seed: q.seed, palette: palette))
            }
            var l = 0.0, r = 0.0, send = 0.0
            let f = p / perFrame
            var v = voices.count - 1
            while v >= 0 {
                let voice = voices[v]
                let y = voice.next()
                l += y * (1 - max(0, voice.pan))
                r += y * (1 + min(0, voice.pan))
                send += y * voice.send
                let i = voice.instrument.rawValue
                env[i][f] = max(env[i][f], Float(abs(y)))
                if voice.done { voices.remove(at: v) }
                v -= 1
            }
            let (wl, wr) = hall.next(Float(send))
            left[p] = Float(tanh((l + Double(wl) * 6) * master))
            right[p] = Float(tanh((r + Double(wr) * 6) * master))
            if let progress, p % (sampleRate * 2) == 0 { progress(Double(p) / Double(total)) }
        }
        return OfflineRender(left: left, right: right, sampleRate: sampleRate, envelope: env, fps: fps)
    }
}

/// Audio rendered offline, and each instrument's loudness per video frame.
public struct OfflineRender: Sendable {
    public var left: [Float]
    public var right: [Float]
    public var sampleRate: Int
    public var envelope: [[Float]]
    public var fps: Int
    public var frames: Int { left.count }
    public var seconds: Double { Double(frames) / Double(sampleRate) }

    /// Fades the start and the end, so a clip cut from the middle starts and stops cleanly.
    public mutating func fade(in inSeconds: Double, out outSeconds: Double) {
        let fin = Int(inSeconds * Double(sampleRate)), fout = Int(outSeconds * Double(sampleRate))
        for i in 0..<frames {
            var g = 1.0
            if i < fin { g = Double(i) / Double(fin) }
            if i > frames - fout { g = min(g, Double(frames - i) / Double(fout)) }
            if g >= 1 { continue }
            left[i] *= Float(g)
            right[i] *= Float(g)
        }
    }
}
