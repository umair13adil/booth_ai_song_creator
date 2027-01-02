import Foundation

/// How one agent is doing, for the stage and the speed test.
public struct AgentStats: Sendable {
    public var written = 0, fallbacks = 0, repeats = 0, late = 0, fixed = 0, calls = 0
    public var seconds = 0.0, maxSeconds = 0.0
    public var tokensOut = 0
    public var status = "waiting"
    public var meanSeconds: Double { calls == 0 ? 0 : seconds / Double(calls) }
}

/// Runs the swarm. It keeps every instrument's phrases written one or two phrases ahead of the music, asks the
/// agents in parallel (the model server has a slot for each), and puts a fallback phrase on the board whenever an
/// answer is late or unreadable. Steady parts (strings, drums, synth) repeat a good phrase instead of asking again
/// when nothing has changed, which roughly halves the model's work. With the full orchestra, players share the
/// model's slots (see LocalOrchestraAgents.slots), so memory stays the same however many play.
public final class Conductor: @unchecked Sendable {
    let board: ScoreBoard
    let writer: PhraseWriter?
    let lookahead: Int
    private let gate = NSLock()
    private var inFlight: Set<Flight> = []
    private var tasks: [Task<Void, Never>] = []
    private var stats: [Instrument: AgentStats] = [:]
    private var recent: [Double] = []
    private var seed = 1
    private var stopped = false

    private struct Flight: Hashable { var instrument: Instrument; var start: Int }

    /// A phrase went on the board (from any thread).
    public var wrote: ((BoardPhrase) -> Void)?

    public init(_ board: ScoreBoard, writer: PhraseWriter?, lookaheadPhrases: Int = 2) {
        self.board = board
        self.writer = writer
        lookahead = min(max(lookaheadPhrases, 1), 4)
        for i in board.band { stats[i] = AgentStats() }
    }

    @discardableResult @inline(__always) private func locked<T>(_ f: () -> T) -> T { gate.lock(); defer { gate.unlock() }; return f() }

    /// How long one phrase lasts, in seconds.
    var phraseSeconds: Double { board.plan.brief.barSeconds * Double(board.phraseBars) }

    /// The model answers slower than the music needs: only the lead and the motif holder keep asking; the others
    /// repeat their last phrase, the way a section holds a figure while the soloist plays.
    public var slow: Bool {
        locked { recent.count >= 3 && recent.reduce(0, +) / Double(recent.count) > phraseSeconds * Double(lookahead) * 0.8 }
    }

    /// The recent mean answer time, in seconds.
    public var recentSeconds: Double { locked { recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count) } }

    public var usesModel: Bool { writer != nil }

    public func stats(_ i: Instrument) -> AgentStats { locked { stats[i] ?? AgentStats() } }

    /// Writes every instrument's first phrase together, during the count-in. Waits at most `limit` seconds, then falls back.
    public func rehearse(limit: Double) async {
        let work = board.band.map { i in Task { await self.writeAsync(i, 1) } }
        locked { tasks += work }
        let deadline = Date().addingTimeInterval(limit)
        while Date() < deadline && !board.band.allSatisfy({ board.has($0, 1) }) && !isStopped {
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        for i in board.band where !board.has(i, 1) { fallback(i, 1, late: true) }
    }

    var isStopped: Bool { locked { stopped } }

    /// Keeps the board filled, reading the band's position from `nextPlanBar`, until stopped.
    public func run(_ nextPlanBar: @escaping @Sendable () -> Int) async {
        while !isStopped && !Task.isCancelled {
            tick(nextPlanBar())
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    /// One look at the board: cover anything due now, and ask for what's coming. `nextBar` is the plan bar the band plays next.
    public func tick(_ nextBar: Int) {
        let total = board.plan.totalBars
        if nextBar > total || isStopped { return }
        let p = board.phraseBars
        let current = 1 + (nextBar - 1) / p * p
        for i in board.band {
            // About to be played and still missing: the reflex plays it; the agent's answer, when it comes, is dropped.
            if board.phraseAt(i, nextBar) == nil { fallback(i, current, late: true) }
            for k in 1...lookahead {
                let start = current + k * p
                if start > total { break }
                if board.has(i, start) { continue }
                let fresh = locked { inFlight.insert(Flight(instrument: i, start: start)).inserted }
                if !fresh { continue }
                let t = Task { await self.writeAsync(i, start) }
                locked {
                    tasks.removeAll { $0.isCancelled }
                    if tasks.count > 64 { tasks.removeFirst(tasks.count - 64) }
                    tasks.append(t)
                }
            }
        }
    }

    func writeAsync(_ i: Instrument, _ start: Int) async {
        defer { _ = locked { inFlight.remove(Flight(instrument: i, start: start)) } }
        if isStopped || Task.isCancelled { return }
        let bars = min(board.phraseBars, board.plan.totalBars - start + 1)
        let role = board.roleAt(i, start)
        let energy = board.energyAt(start)
        if role == .rest {
            if let c = PhraseChecker.check(Phrase(bars: bars), i, bars: bars, energy: energy, role: role) { put(i, start, c, .agent) }
            return
        }
        guard let writer else { fallback(i, start, late: false); return }
        if tryRepeat(i, start, bars, energy, role) { return }
        if slow && role != .lead && board.motif != i && tryHold(i, start, bars, energy, role) { return }

        locked { stats[i]?.status = "writing" }
        let answer = await writer.write(i, palette: board.plan.brief.palette, board: board.snapshot(i, start), bars: bars)
        if isStopped || Task.isCancelled { return }
        let c = PhraseChecker.check(answer.value, i, bars: bars, energy: energy, role: board.roleAt(i, start))
        locked {
            var s = stats[i] ?? AgentStats()
            s.calls += 1
            recent.append(answer.seconds)
            if recent.count > 8 { recent.removeFirst(recent.count - 8) }
            s.seconds += answer.seconds
            s.maxSeconds = max(s.maxSeconds, answer.seconds)
            s.tokensOut += answer.tokensOut
            if let c, !c.fixes.isEmpty { s.fixed += 1 }
            stats[i] = s
        }
        if board.has(i, start) { locked { stats[i]?.late += 1 }; return }   // the reflex already covered it
        guard let c else { fallback(i, start, late: false); return }
        put(i, start, c, .agent)
    }

    /// Steady parts repeat their last agent phrase when the section, energy and role haven't changed, every other phrase.
    func tryRepeat(_ i: Instrument, _ start: Int, _ bars: Int, _ energy: Int, _ role: PartRole) -> Bool {
        guard [.strings, .percussion, .synth, .lowStrings, .timpani, .harp, .choir].contains(i) else { return false }
        if (start - 1) / board.phraseBars % 2 == 0 { return false }
        guard let last = board.lastBefore(i, start), last.source == .agent, last.checked.phrase.bars == bars else { return false }
        if board.plan.at(last.startBar).index != board.plan.at(start).index || board.energyAt(last.startBar) != energy { return false }
        var p = last.checked.phrase
        p.signals = PhraseSignals()
        guard let c = PhraseChecker.check(p, i, bars: bars, energy: energy, role: role) else { return false }
        put(i, start, c, .repeat)
        return true
    }

    /// Holds the last phrase (agent-written or held) when the model is slow.
    func tryHold(_ i: Instrument, _ start: Int, _ bars: Int, _ energy: Int, _ role: PartRole) -> Bool {
        guard let last = board.lastBefore(i, start), last.source != .fallback, last.checked.phrase.bars == bars, last.checked.hits > 0 else { return false }
        var p = last.checked.phrase
        p.signals = PhraseSignals()
        guard let c = PhraseChecker.check(p, i, bars: bars, energy: energy, role: role) else { return false }
        put(i, start, c, .repeat)
        return true
    }

    func fallback(_ i: Instrument, _ start: Int, late: Bool) {
        if start > board.plan.totalBars { return }
        let bars = min(board.phraseBars, board.plan.totalBars - start + 1)
        let role = board.roleAt(i, start)
        let energy = board.energyAt(start)
        let s = locked { () -> Int in seed += 1; return seed }
        let p = RuleWriter.write(i, bars: bars, energy: energy, role: role, holdsMotif: board.motif == i, motif: board.plan.motif, seed: s, style: board.plan.brief.style)
        guard let c = PhraseChecker.check(p, i, bars: bars, energy: energy, role: role)
                ?? PhraseChecker.check(Phrase(bars: bars), i, bars: bars, energy: energy, role: .rest) else { return }
        if late && writer != nil { locked { stats[i]?.late += 1 } }
        put(i, start, c, .fallback)
    }

    func put(_ i: Instrument, _ start: Int, _ c: CheckedPhrase, _ source: PhraseSource) {
        let bp = board.put(i, startBar: start, c, source: source)
        let holds = board.motif == i
        locked {
            var s = stats[i] ?? AgentStats()
            switch source {
            case .agent: s.written += 1
            case .repeat: s.repeats += 1
            case .fallback: s.fallbacks += 1
            }
            if c.hits == 0 { s.status = "resting" } else {
                switch source {
                case .agent: s.status = holds ? "holding the motif" : "playing its own phrase"
                case .repeat: s.status = "repeating its figure"
                case .fallback: s.status = "playing a fallback"
                }
            }
            stats[i] = s
        }
        wrote?(bp)
    }

    /// After a cue or a jump: the phrases from `fromBar` are written again.
    public func rewrite(from fromBar: Int, only: Instrument? = nil) { board.forget(from: board.phraseStart(fromBar), only: only) }

    public func stop() {
        let all = locked { () -> [Task<Void, Never>] in stopped = true; let t = tasks; tasks = []; return t }
        for t in all { t.cancel() }
    }
}
