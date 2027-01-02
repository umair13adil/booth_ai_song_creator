import AppKit
import BoothOrchestra
import Foundation
import SwiftUI

/// One player on the stage: what its agent is doing, and the person's controls for it.
struct PlayerState: Identifiable, Equatable {
    var instrument: Instrument
    var id: Int { instrument.rawValue }
    var title: String
    var job: String
    var status = "waiting"
    /// What the card says before it plays: ready, writing bars 9–12, part written.
    var note = "ready"
    var resting = true
    var writing = false
    var live = false
    var muted = false
    var soloed = false
    var holdsMotif = false
    var dynamic = 1.0
    var cueText: String?
    var cueLanded = false
    var activeCue: Cue?
    var pendingCue: Cue?
    var cueBar = 0
    var clearAt = Date.distantFuture

    /// Resting: the card dims. Writing: its outline pulses while its AI writes the next phrase. Playing: it glows with each note.
    var stateText: String {
        !live ? note : resting ? (writing ? "resting · writing" : "resting") : writing ? "playing · writing next" : "playing"
    }
}

/// A played section someone can turn into a short.
struct ShortChoice: Identifiable, Equatable {
    var index: Int
    var label: String
    var energy: Int
    var id: Int { index }
}

/// One section of the plan on the section strip.
struct SectionState: Identifiable, Equatable {
    var index: Int
    var id: Int { index }
    var section: PlanSection
    var isNow = false
    var isPast = false
    var progress = 0.0
}

/// The stage's lights: each player's glow and meter, changed up to 30 times a second. Kept apart from the model so
/// only the lamps and meters redraw that often, not the whole screen.
@MainActor
final class StageLights: ObservableObject {
    @Published var glow = [Double](repeating: 0, count: Instrument.allCases.count)
    @Published var meter = [Int](repeating: 0, count: Instrument.allCases.count)

    func clear() {
        if glow.contains(where: { $0 != 0 }) { glow = [Double](repeating: 0, count: glow.count) }
        if meter.contains(where: { $0 != 0 }) { meter = [Int](repeating: 0, count: meter.count) }
    }
}

/// Realtime Orchestra: the person decides what to compose, the agents plan and play it, and the person conducts while
/// it plays. Brief → plan → compose → play → save. The players write the whole score before the first note, each
/// reading what the others wrote just before, so the performance plays in time however fast the model is; while it
/// plays, the Maestro calls each entry, rest and motif handoff a bar ahead, and the person's cues and knob shape it.
@MainActor
final class OrchestraModel: ObservableObject {
    enum Phase { case brief, planned, composing, playing, done }

    // The brief
    @Published var style: OrchestraStyle = .epicHybrid { didSet { styleChanged(oldValue) } }
    @Published var key = OrchestraKey(root: 2, minor: true)
    @Published var bpm = OrchestraStyle.epicHybrid.bpm
    @Published var bars = 64
    @Published var idea = ""
    @Published var presetName: String?
    private var motif: [Int] = []

    // Where it is
    @Published var phase: Phase = .brief
    @Published var paused = false
    @Published var busy: String?
    @Published var error: String?
    @Published var modelLine = ""
    @Published var barText = ""
    @Published var sectionText = ""
    @Published var motifText = ""
    @Published var agentsText = ""
    @Published var slowLine: String?
    @Published var cueLine: String?
    @Published var savedText: String?
    @Published var lastSaved: URL?
    @Published var energy = 5.0
    @Published var followPlan = true { didSet { followChanged() } }
    @Published var players: [PlayerState] = []
    @Published var sections: [SectionState] = []
    @Published var plan: ScorePlan?
    @Published var shortChoices: [ShortChoice] = []
    @Published var shortSection: Int?
    @Published var shortProgress = 0.0
    @Published var makingShort = false
    @Published var composeDone = 0
    @Published var composeTotal = 0
    /// The Maestro's latest call to the players.
    @Published var maestroLine: String?
    /// How the score was written: by the AI, repeated, by rule, and how long it took.
    @Published var composeSummary = ""
    let lights = StageLights()

    private(set) var band: OrchestraBand?
    private var board: ScoreBoard?
    private var conductor: Conductor?
    private var agents: LocalOrchestraAgents?
    private let audio = OrchestraAudio()
    private var timer: Timer?
    private var runTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var upcoming: [PlayedNote] = []
    private var energyChangedAt = Date.distantFuture
    private var suppressEnergy = false
    /// The whole score, written before it plays. Nil until composed, and again once the plan changes.
    private var composed: ScoreBoard?
    private var composeTask: Task<Void, Never>?
    private var composeStarted = Date()
    /// Phrases the agents wrote while composing, so only later ones count as rewritten after a cue.
    private var writtenBase = 0
    /// Rows of phrases (every player's phrase over the same bars) written from the start, and how many the band waits for.
    @Published var rowsWritten = 0
    @Published var rowsToStart = 2
    private var lastCall = 0

    init() {
        players = Instrument.stage.map { PlayerState(instrument: $0, title: $0.title, job: OrchestraPalette.hybrid.short($0)) }
    }

    var isBusy: Bool { busy != nil }
    var showsStage: Bool { phase != .brief }
    var composeFraction: Double { composeTotal == 0 ? 0 : Double(composeDone) / Double(composeTotal) }
    /// How close the band is to starting, while the first bars are written.
    var startFraction: Double { rowsToStart == 0 ? 0 : min(1, Double(rowsWritten) / Double(rowsToStart)) }
    /// The score is still being written while the band plays.
    var writingAhead: Bool { composeTask != nil && phase == .playing }
    /// The waveform has something to show only once the band has played.
    var showsWave: Bool { phase == .playing || phase == .done }
    var canSave: Bool { phase == .playing || phase == .done }
    var eyebrow: String {
        switch phase {
        case .brief: return "What shall we compose?"
        case .planned: return composed == nil ? "The Maestro's plan · press play to compose and perform" : "Composed · ready to play"
        case .composing: return "The orchestra is composing"
        case .playing: return "Playing now"
        case .done: return "The performance"
        }
    }
    var barsText: String { "\(bars) bars · \(timeString(Double(bars) * 240 / Double(bpm)))" }

    private func styleChanged(_ old: OrchestraStyle) {
        guard style != old else { return }
        bpm = style.bpm
        if key.minor != style.minor { key = OrchestraKey(root: key.root, minor: style.minor) }
        motif = []
        presetName = nil
    }

    /// Picking a style fills in its ready-made brief (key, tempo, length, idea and motif) when it has one. An idea the
    /// person typed stays; one a ready-made brief filled in gives way to the new one.
    func pick(_ s: OrchestraStyle) {
        let typed = !idea.isEmpty && !OrchestraPreset.all.contains { $0.idea == idea }
        guard let p = OrchestraPreset.all.first(where: { $0.style == s }) else {
            style = s
            if !typed { idea = "" }
            return
        }
        let mine = idea
        use(p)
        if typed { idea = mine }
    }

    /// A ready-made brief fills in everything; the person can still change any of it before planning.
    func use(_ p: OrchestraPreset) {
        style = p.style
        key = p.key
        bpm = p.bpm
        bars = p.bars
        idea = p.idea
        motif = p.motif
        presetName = p.name
    }

    func brief() -> OrchestraBrief {
        OrchestraBrief(style: style, bpm: bpm, key: key, bars: bars, idea: idea.trimmingCharacters(in: .whitespacesAndNewlines), motif: motif)
    }

    func newPiece() { stop(); phase = .brief; savedText = nil }

    // MARK: - Planning

    /// The Maestro plans the piece: with the local model when one is picked, by rule otherwise.
    func planPiece() {
        guard !isBusy else { return }
        error = nil
        let brief = brief()
        busy = "The Maestro is reading your brief"
        work?.cancel()
        work = Task { [weak self] in
            guard let self else { return }
            self.agents = nil
            let slots = LocalOrchestraAgents.slots(band: brief.band.count)
            if LocalAIStore.pickedId != nil {
                do {
                    let store = LocalAIStore.shared
                    let m = try await store.pickedModel()
                    let (endpoint, model) = try await store.runtime.ensure(m, slots: slots) { [weak self] s in self?.busy = s }
                    self.agents = LocalOrchestraAgents(endpoint: endpoint, model: model)
                    self.modelLine = "Every part is written live by \(m.name), on this Mac only."
                    if m.source == "Ollama" {
                        self.modelLine += " Ollama answers one player at a time unless it was started with OLLAMA_NUM_PARALLEL; a model Booth runs with llama.cpp keeps everyone writing."
                    }
                } catch {
                    self.modelLine = "The local AI didn't start (\(error.localizedDescription)), so each player uses its own built-in parts."
                }
            } else {
                self.modelLine = "No AI model is picked, so each player uses its own built-in parts. Pick a model on this Mac in Booth › Settings › Ask Booth to hear the AI agents."
            }
            if Task.isCancelled { return }
            self.busy = self.agents == nil ? "Planning the piece" : "The Maestro is planning the piece"
            var plan = RulePlanner.plan(brief)
            if let a = self.agents {
                let answer = await a.plan(brief)
                if let p = answer.value { plan = p } else { self.modelLine += " The Maestro's plan came back unreadable, so Booth used its own." }
            }
            if Task.isCancelled { return }
            self.show(plan)
            self.phase = .planned
            self.busy = nil
        }
    }

    private func show(_ plan: ScorePlan) {
        self.plan = plan
        composed = nil
        composeSummary = ""
        for k in players.indices { players[k].note = "ready" }
        let palette = plan.brief.palette
        for k in players.indices {
            players[k].title = palette.title(players[k].instrument)
            players[k].job = palette.short(players[k].instrument)
        }
        sections = plan.sections.enumerated().map { SectionState(index: $0.offset, section: $0.element) }
        let key = plan.brief.key
        motifText = "Motif: " + plan.motif.map { OrchestraKey.names[(key.root + key.scale[($0 - 1) % 7]) % 12] }.joined(separator: " ")
        sectionText = "\(plan.sections.count) sections · \(plan.totalBars) bars · \(key.longName) · \(plan.brief.bpm) BPM"
    }

    func nudgeSection(_ index: Int, by: Int) {
        guard var p = plan, phase == .planned || phase == .done, p.sections.indices.contains(index) else { return }
        stop()
        p.sections[index].energy = min(max(p.sections[index].energy + by, 0), 10)
        show(p)
    }

    // MARK: - Playing

    /// Play: composes the score first if it isn't written yet, then performs it.
    func play() {
        guard plan != nil, !isBusy, phase != .composing else { return }
        if composed == nil { compose(thenPlay: true) } else { perform() }
    }

    /// Every player writes its part for the whole piece. With no model, the built-in parts write it at once.
    private func compose(thenPlay: Bool) {
        guard let plan else { return }
        stop()
        error = nil
        savedText = nil
        let board = ScoreBoard(plan, phraseBars: 4)
        let conductor = Conductor(board, writer: agents)
        self.board = board
        self.conductor = conductor
        self.band = nil
        composeDone = 0
        composeTotal = board.band.count * ((plan.totalBars + board.phraseBars - 1) / board.phraseBars)
        for k in players.indices {
            players[k].muted = false; players[k].soloed = false; players[k].dynamic = 1; players[k].live = false
            players[k].cueText = nil; players[k].pendingCue = nil; players[k].activeCue = nil; players[k].note = "waiting for its part"
        }
        for k in sections.indices { sections[k].progress = 0; sections[k].isPast = false; sections[k].isNow = false }
        let started = Date()
        guard agents != nil else {
            conductor.composeByRule()
            finishCompose(board, conductor, seconds: Date().timeIntervalSince(started))
            if thenPlay { perform() }
            return
        }
        maestroLine = "The Maestro hands out the parts. Each player writes its phrases in turn, listening to what the others just wrote. The band starts as soon as the first bars are ready."
        phase = .composing
        composeStarted = started
        rowsWritten = 0
        rowsToStart = 2
        startTimer(fps: 10)
        let workers = min(board.band.count, LocalOrchestraAgents.maxPlayerSlots)
        composeTask = Task { [weak self] in
            await conductor.compose(workers: workers)
            guard let self, !Task.isCancelled, self.conductor === conductor, self.phase == .composing || self.phase == .playing else { return }
            let playing = self.phase == .playing
            self.finishCompose(board, conductor, seconds: Date().timeIntervalSince(started))
            if thenPlay && !playing { self.perform() }
        }
    }

    private func finishCompose(_ board: ScoreBoard, _ conductor: Conductor, seconds: Double) {
        composeTask = nil
        composed = board
        rowsWritten = (board.plan.totalBars + board.phraseBars - 1) / board.phraseBars
        composeDone = composeTotal
        let stats = board.band.map { conductor.stats($0) }
        let wrote = stats.map(\.written).reduce(0, +), repeats = stats.map(\.repeats).reduce(0, +), rule = stats.map(\.fallbacks).reduce(0, +)
        if conductor.usesModel {
            let answered = stats.filter { $0.calls > 0 }
            let mean = answered.isEmpty ? 0 : answered.map(\.meanSeconds).reduce(0, +) / Double(answered.count)
            composeSummary = String(format: "Composed in %.0f s · the AI wrote %ld phrases, repeated %ld, built-in parts %ld · mean answer %.1f s",
                                    seconds, wrote, repeats, rule, mean)
        } else {
            composeSummary = "Composed from the players' built-in parts · \(wrote + repeats + rule) phrases"
        }
        for k in players.indices {
            let st = conductor.stats(players[k].instrument)
            players[k].note = "part written · \(st.written + st.repeats + st.fallbacks) phrases"
        }
        // Still playing: the band carries on through the finished score.
        if phase == .playing { writtenBase = wrote; return }
        writtenBase = 0
        timer?.invalidate()
        timer = nil
        for k in players.indices { players[k].writing = false }
        for k in sections.indices { sections[k].progress = 0 }
        maestroLine = nil
        phase = .planned
    }

    /// Plays the composed score, from the top.
    private func perform() {
        guard let board = composed, plan != nil else { return }
        stop()
        error = nil
        savedText = nil
        board.resetLive()
        // A fresh conductor only for the person's cues: it rewrites one player's stretch live, the rest is the score.
        writtenBase = 0
        startBand(board, Conductor(board, writer: agents))
    }

    /// The first bars are written: the band starts, and the players keep writing ahead of it.
    private func startEarly() {
        guard let board, let conductor, phase == .composing else { return }
        timer?.invalidate()
        timer = nil
        startBand(board, conductor)
        if phase != .playing {
            // No sound: the score keeps being written, and Play starts it once it's done.
            phase = .composing
            startTimer(fps: 10)
        }
    }

    private func startBand(_ board: ScoreBoard, _ conductor: Conductor) {
        let band = OrchestraBand(board, sampleRate: audio.deviceRate)
        self.board = board
        self.conductor = conductor
        self.band = band
        for k in players.indices {
            players[k].muted = false; players[k].soloed = false; players[k].dynamic = 1; players[k].status = "ready"
            players[k].cueText = nil; players[k].pendingCue = nil; players[k].activeCue = nil
        }
        suppressEnergy = true
        followPlan = true
        energy = Double(board.energyAt(1))
        suppressEnergy = false
        for k in sections.indices { sections[k].progress = 0; sections[k].isPast = false; sections[k].isNow = false }
        upcoming.removeAll()
        lastCall = 0
        maestroLine = "Count-in."
        do { try audio.start(band) } catch {
            self.error = "Booth couldn't play through this Mac's speakers: \(error.localizedDescription)"
            self.band = nil
            if !conductor.isComposing { self.conductor = nil }
            return
        }
        phase = .playing
        paused = false
        startTimer(fps: 30)
        runTask = Task.detached { await conductor.run { band.nextPlanBar } }
    }

    /// The big round button over the stage: play, pause, carry on, play again.
    func togglePlay() {
        if phase == .composing { stop(); return }
        if phase == .playing, let band {
            if paused {
                do { try audio.start(band); paused = false } catch { self.error = "Booth couldn't play through this Mac's speakers: \(error.localizedDescription)" }
            } else { audio.pause(); paused = true }
            return
        }
        play()
    }

    func stop() {
        let wasPlaying = phase == .playing
        if composeTask != nil && phase == .playing {
            // Stopped while the score was still being written: the next Play writes it again.
            composeTask?.cancel()
            composeTask = nil
        }
        if phase == .composing {
            composeTask?.cancel()
            composeTask = nil
            phase = .planned
            maestroLine = nil
            for k in players.indices { players[k].note = "ready"; players[k].writing = false }
            for k in sections.indices { sections[k].progress = 0; sections[k].isNow = false }
        }
        paused = false
        timer?.invalidate()
        timer = nil
        audio.stop()
        conductor?.stop()
        runTask?.cancel()
        runTask = nil
        conductor = nil
        if wasPlaying { phase = (band?.playedNotes.isEmpty ?? true) ? .planned : .done }
        if phase == .done { fillShortChoices() }
        for k in players.indices where players[k].writing || players[k].live { players[k].writing = false; players[k].live = false }
        lights.clear()
        if wasPlaying { maestroLine = nil }
    }

    func leave() { stop(); work?.cancel(); busy = nil }

    private func startTimer(fps: Double) {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// While the orchestra composes: who is writing which bars, and how far each section has got.
    private func tickComposing() {
        guard let board, let conductor else { return }
        let done = conductor.composedCount
        if done != composeDone { composeDone = done }
        let rows = leadingRows(board)
        if rows != rowsWritten { rowsWritten = rows }
        let need = rowsNeeded(board, rows: rows)
        if need != rowsToStart { rowsToStart = need }
        if composeTask != nil && rows >= need && rows < totalRows(board) { startEarly(); return }
        let holder = board.motif
        for k in players.indices {
            let i = players[k].instrument
            var p = players[k]
            let st = conductor.stats(i)
            p.writing = st.status.hasPrefix("writing")
            p.note = p.writing ? st.status : (st.written + st.repeats + st.fallbacks == 0 ? "waiting for its part" : "\(st.written + st.repeats + st.fallbacks) phrases written")
            p.holdsMotif = holder == i
            if p != players[k] { players[k] = p }
        }
        let plan = board.plan
        for k in sections.indices {
            let start = plan.startBar(k), end = start + plan.sections[k].bars - 1
            let starts = stride(from: 1 + (start - 1) / board.phraseBars * board.phraseBars, through: end, by: board.phraseBars)
            var have = 0, all = 0
            for s0 in starts { for i in board.band { all += 1; if board.has(i, s0) { have += 1 } } }
            var next = sections[k]
            next.progress = all == 0 ? 0 : Double(have) / Double(all)
            next.isNow = have > 0 && have < all
            next.isPast = false
            if next != sections[k] { sections[k] = next }
        }
    }

    private func totalRows(_ board: ScoreBoard) -> Int { (board.plan.totalBars + board.phraseBars - 1) / board.phraseBars }

    /// Rows of phrases complete from the top of the piece.
    private func leadingRows(_ board: ScoreBoard) -> Int {
        var rows = 0
        for start in stride(from: 1, through: board.plan.totalBars, by: board.phraseBars) {
            guard board.band.allSatisfy({ board.has($0, start) }) else { break }
            rows += 1
        }
        return rows
    }

    /// How many rows to write before the band starts, so the players stay ahead of it to the end. Two when the model
    /// writes a row faster than the band plays one; more when it's slower, from how fast the rows have come so far.
    private func rowsNeeded(_ board: ScoreBoard, rows: Int) -> Int {
        let total = totalRows(board)
        guard rows > 0 else { return min(2, total) }
        let perRow = Date().timeIntervalSince(composeStarted) / Double(rows)
        let phrase = board.plan.brief.barSeconds * Double(board.phraseBars)
        let countIn = board.plan.brief.barSeconds * Double(OrchestraBand.countInBars)
        if perRow <= phrase * 0.85 { return min(2, total) }
        // Row k is written at (k - need + 1) × perRow and played at countIn + k × phrase; the last row is the tightest.
        let need = Int((Double(total) - (countIn + Double(total - 1) * phrase) / perRow).rounded(.up)) + 1
        return min(max(need, 2), total)
    }

    private func tick() {
        if phase == .composing { tickComposing(); return }
        guard let band, let board, let conductor else { return }
        if composeTask != nil {
            let done = conductor.composedCount
            if done != composeDone { composeDone = done }
            let rows = leadingRows(board)
            if rows != rowsWritten { rowsWritten = rows }
        }
        let nowBar = band.currentBar, planBar = band.currentPlanBar
        if band.isFinished && band.seconds > 0 && !band.playedNotes.contains(where: { $0.bar >= nowBar }) { stop(); return }

        // Notes flash their instrument when they sound, not when they're planned.
        upcoming += band.drainStarted()
        let beat = band.beat
        let nowStep = nowBar == 0 ? -1 : Double((nowBar - 1) * 16) + beat * 4
        var glow = lights.glow.map { $0 * 0.82 }
        upcoming.removeAll { n in
            guard Double((n.bar - 1) * 16 + n.step) <= nowStep else { return false }
            glow[n.instrument.rawValue] = max(glow[n.instrument.rawValue], Double(n.velocity) / 127)
            return true
        }
        let bar = max(1, planBar)
        let holder = board.motifAt(bar)
        var meter = lights.meter
        for k in players.indices {
            let i = players[k].instrument
            var p = players[k]
            glow[i.rawValue] = glow[i.rawValue] < 0.01 ? 0 : glow[i.rawValue]
            meter[i.rawValue] = Int((6 * band.level(i)).rounded())
            let st = conductor.stats(i).status
            p.writing = st.hasPrefix("writing")
            p.status = p.writing ? st : "ready"
            p.holdsMotif = holder == i
            p.live = nowBar > 0
            let now = board.phraseAt(i, bar)
            p.resting = p.muted || now == nil || now!.checked.hits == 0
            if p != players[k] { players[k] = p }
        }
        if glow != lights.glow { lights.glow = glow }
        if meter != lights.meter { lights.meter = meter }
        tickMaestro(board, band)

        if nowBar == 0 { barText = "Count-in" } else {
            let (s, index, inSection) = board.plan.at(planBar)
            barText = "Bar \(planBar) of \(board.plan.totalBars) · \(s.name), bar \(inSection + 1) · energy \(board.energyAt(planBar))"
            for k in sections.indices {
                let item = sections[k]
                var next = item
                next.isNow = item.index == index
                next.isPast = item.index < index
                next.progress = item.index < index ? 1 : item.index == index ? (Double(inSection) + beat / 4) / Double(max(1, s.bars)) : 0
                if next != item { sections[k] = next }
            }
        }
        if followPlan && nowBar > 0 {
            let e = Double(board.energyAt(planBar))
            if e != energy { suppressEnergy = true; energy = e; suppressEnergy = false }
        }
        if !followPlan && Date().timeIntervalSince(energyChangedAt) > 0.3 {
            energyChangedAt = .distantFuture
            // The score stays as written: the band plays it louder or softer, and the heavy parts drop out when it's low.
            board.setEnergy(Int(energy.rounded()))
        }
        tickCues(planBar)
        let slow = conductor.usesModel && conductor.slow
            ? String(format: "The AI answers in about %.0f s, so a player you cue plays its built-in part until its new phrases are written.", conductor.recentSeconds)
            : nil
        if slow != slowLine { slowLine = slow }
        let live = board.band.map { conductor.stats($0) }
        let rewritten = max(0, live.map(\.written).reduce(0, +) - writtenBase)
        let text: String
        if composeTask != nil {
            text = "Still writing ahead · \(composeDone) of \(composeTotal) phrases · written to bar \(min(board.plan.totalBars, rowsWritten * board.phraseBars)), the band is on bar \(max(1, planBar))"
        } else {
            text = rewritten == 0 ? composeSummary : composeSummary + " · \(rewritten) rewritten live after your cues"
        }
        if text != agentsText { agentsText = text }
    }

    /// The person turned the knob.
    func energyTurned(_ v: Double) {
        guard !suppressEnergy else { return }
        energy = v
        if followPlan { followPlan = false }
        energyChangedAt = Date()
    }

    private func followChanged() {
        guard let board, !suppressEnergy, phase == .playing else { return }
        board.setEnergy(followPlan ? nil : Int(energy.rounded()))
    }

    /// At each phrase edge, a bar ahead, the Maestro calls what changes in the score: the section, who comes in,
    /// who rests, and who takes the motif. The cards it calls light up.
    private func tickMaestro(_ board: ScoreBoard, _ band: OrchestraBand) {
        let next = band.nextPlanBar
        guard next <= board.plan.totalBars, (next - 1) % board.phraseBars == 0, next != lastCall else { return }
        lastCall = next
        let palette = board.plan.brief.palette
        let (section, _, inSection) = board.plan.at(next)
        var calls: [String] = []
        if inSection < board.phraseBars { calls.append("\(section.name), energy \(board.energyAt(next))") }
        var enter: [Instrument] = [], rest: [Instrument] = []
        for i in board.band where !board.isMuted(i) {
            let now = (board.phraseAt(i, next)?.checked.hits ?? 0) > 0
            let before = next > 1 && (board.phraseAt(i, next - 1)?.checked.hits ?? 0) > 0
            if now && !before { enter.append(i) } else if !now && before { rest.append(i) }
        }
        let holder = board.motifAt(next)
        let handoff = holder != nil && (next == 1 || holder != board.motifAt(next - 1))
        if !enter.isEmpty { calls.append(Self.names(enter, palette) + (next == 1 ? ", begin" : ", come in")) }
        if !rest.isEmpty { calls.append(Self.names(rest, palette) + ", rest") }
        if handoff, let h = holder { calls.append("\(palette.title(h)), the motif is yours") }
        guard !calls.isEmpty else { return }
        maestroLine = "Maestro: " + calls.joined(separator: ". ") + "."
        let clear = Date().addingTimeInterval(2.5)
        for k in players.indices where players[k].pendingCue == nil {
            let i = players[k].instrument
            let call = handoff && holder == i ? "Maestro: the motif" : enter.contains(i) ? "Maestro: come in" : rest.contains(i) ? "Maestro: rest" : nil
            guard let call else { continue }
            players[k].cueText = call
            players[k].cueLanded = true
            players[k].clearAt = clear
            lights.glow[i.rawValue] = max(lights.glow[i.rawValue], 0.8)
        }
    }

    /// "Strings, brass and choir".
    static func names(_ list: [Instrument], _ palette: OrchestraPalette) -> String {
        let t = list.map { palette.title($0) }
        let joined = t.count <= 1 ? (t.first ?? "") : t.dropLast().joined(separator: ", ") + " and " + t.last!
        return joined.prefix(1).uppercased() + joined.dropFirst().lowercased()
    }

    // MARK: - The person's controls

    func toggleMute(_ i: Instrument) {
        guard let k = players.firstIndex(where: { $0.instrument == i }) else { return }
        players[k].muted.toggle()
        board?.setMuted(i, players[k].muted)
    }

    func toggleSolo(_ i: Instrument) {
        guard let k = players.firstIndex(where: { $0.instrument == i }) else { return }
        let on = !players[k].soloed
        for j in players.indices { players[j].soloed = on && j == k }
        board?.setSolo(on ? i : nil)
    }

    func setDynamic(_ i: Instrument, _ v: Double) {
        guard let k = players.firstIndex(where: { $0.instrument == i }) else { return }
        players[k].dynamic = v
        board?.setDynamic(i, v)
    }

    func give(_ i: Instrument, _ cue: Cue) {
        guard let k = players.firstIndex(where: { $0.instrument == i }) else { return }
        guard let board, let band, phase == .playing else {
            players[k].cueText = "Cues work while the band plays"; players[k].cueLanded = false; players[k].clearAt = Date().addingTimeInterval(3)
            return
        }
        let now = max(1, band.currentPlanBar)
        board.give(i, cue, nowBar: now)
        let lands = band.nextPlanBar
        // Enter and the motif take over the player's part to the end of this section: its built-in phrase plays at once,
        // its agent writes what follows, and from the next section the composed score carries on.
        if cue == .enter || cue == .takeMotif {
            let (s, index, _) = board.plan.at(min(lands, board.plan.totalBars))
            conductor?.rewrite(from: lands, through: board.plan.startBar(index) + s.bars - 1, only: i)
        }
        if cue == .enter { players[k].muted = false; board.setMuted(i, false) }
        if cue != .rest && board.roleOverrideOf(i) == .rest { board.clearRole(i) }
        players[k].activeCue = cue
        players[k].pendingCue = cue
        players[k].cueBar = lands
        players[k].cueLanded = false
        players[k].clearAt = .distantFuture
        players[k].cueText = "\(cue.name) from bar \(lands)"
        cueLine = "Heard: \(players[k].title.lowercased()), \(cue.name.lowercased()) from bar \(lands)."
    }

    /// Confirms each cue on the bar it lands on, then clears it a few seconds later.
    private func tickCues(_ planBar: Int) {
        for k in players.indices {
            if let cue = players[k].pendingCue, !players[k].cueLanded, planBar >= players[k].cueBar {
                players[k].cueLanded = true
                players[k].cueText = cue.landed
                lights.glow[players[k].instrument.rawValue] = 1
                // A rest stays shown while the player rests; the others clear after a moment.
                players[k].clearAt = cue == .rest ? .distantFuture : Date().addingTimeInterval(cue == .swell ? 8 : 3)
                cueLine = "\(players[k].title): \(cue.landed.replacingOccurrences(of: " ✓", with: "").lowercased()), from bar \(players[k].cueBar)."
            }
            if Date() >= players[k].clearAt {
                players[k].cueText = nil
                players[k].pendingCue = nil
                players[k].activeCue = nil
                players[k].clearAt = .distantFuture
            }
        }
    }

    func goTo(section index: Int) {
        guard let band, let board, phase == .playing else { return }
        band.jump(to: board.plan.startBar(index))
    }

    func nextSection() {
        guard let band, let board else { return }
        goTo(section: min(board.plan.sections.count - 1, board.plan.at(max(1, band.currentPlanBar)).index + 1))
    }

    func climax() {
        guard let board else { return }
        let peak = board.plan.sections.enumerated().max { ($0.element.energy, $0.offset) < ($1.element.energy, $1.offset) }?.offset ?? 0
        goTo(section: peak)
    }

    func hit() {
        guard let board, let band else { return }
        for i in board.band { board.give(i, .accent, nowBar: max(1, band.currentPlanBar)) }
    }

    // MARK: - Saving

    enum SaveKind { case wav, m4a, midi }

    func save(_ kind: SaveKind) {
        guard let plan, !isBusy else { return }
        let notes = band?.playedNotes ?? []
        if notes.isEmpty { error = "Nothing has played yet, so there's nothing to save."; return }
        let name = "Orchestra \(plan.brief.style.title) \(Self.stamp())"
        let brief = plan.brief
        let partial = phase == .playing ? " (what has played so far)" : ""
        let ext: String
        switch kind { case .wav: ext = "wav"; case .m4a: ext = "m4a"; case .midi: ext = "mid" }
        let url = OrchestraFiles.folder.appendingPathComponent(name + "." + ext)
        switch kind {
        case .wav: busy = "Saving the WAV" + partial
        case .m4a: busy = "Making the M4A" + partial
        case .midi: busy = "Saving the MIDI" + partial
        }
        error = nil
        work = Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.createDirectory(at: OrchestraFiles.folder, withIntermediateDirectories: true)
                    switch kind {
                    case .midi: try OrchestraExport.saveMidi(url, title: name, notes, brief: brief)
                    case .wav: try OrchestraExport.saveWav(url, notes, bpm: brief.bpm, palette: brief.palette)
                    case .m4a: try OrchestraFiles.writeM4a(url, OrchestraBand.renderOffline(notes, bpm: brief.bpm, sampleRate: 48000, palette: brief.palette))
                    }
                }.value
                self?.savedText = "Saved \(url.lastPathComponent)\(partial)." + (kind == .midi ? " Open it in Logic or GarageBand to play it with your own instruments." : "")
                self?.lastSaved = url
                ActivityCenter.shared.saved(url, what: kind == .midi ? "MIDI" : kind == .m4a ? "M4A" : "WAV")
            } catch {
                self?.error = "Booth couldn't save the file: \(error.localizedDescription)"
            }
            self?.busy = nil
        }
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HHmm"
        return f.string(from: Date())
    }

    func openSaved() { if let u = lastSaved { NSWorkspace.shared.open(u) } }
    func showSaved() { if let u = lastSaved { NSWorkspace.shared.activateFileViewerSelecting([u]) } }

    // MARK: - A short for social media

    private func fillShortChoices() {
        shortChoices = []
        guard let band, let plan else { return }
        let played = Set(band.bars.values)
        for k in plan.sections.indices {
            let start = plan.startBar(k)
            guard (start..<(start + plan.sections[k].bars)).contains(where: played.contains) else { continue }
            let secs = min(60, Double(plan.sections[k].bars) * plan.brief.barSeconds)
            shortChoices.append(ShortChoice(index: k, label: "\(plan.sections[k].name) · \(timeString(secs))", energy: plan.sections[k].energy))
        }
        // The loudest section makes the best short.
        shortSection = shortChoices.max { $0.energy < $1.energy }?.index
    }

    func makeShort(video: Bool) {
        guard let band, let plan, let pick = shortSection, !isBusy else { return }
        let notes = OrchestraExport.section(band.playedNotes, barMap: band.bars, plan: plan, section: pick)
        if notes.isEmpty { error = "That section wasn't played, so it can't go into a short."; return }
        let section = plan.sections[pick]
        let name = "Orchestra short \(section.name) \(Self.stamp())"
        error = nil
        busy = "Rendering the section"
        makingShort = true
        shortProgress = 0
        let brief = plan.brief
        let players = Instrument.allCases.filter { i in notes.contains { $0.instrument == i } }.prefix(9).map { (name: brief.palette.title($0), instrument: $0) }
        let card = OrchestraFiles.Card(title: brief.style.title, subtitle: "\(section.name) · \(brief.key.longName) · \(brief.bpm) BPM", players: Array(players))
        work = Task { [weak self] in
            do {
                var render = await Task.detached(priority: .userInitiated) {
                    OrchestraBand.renderOffline(notes, bpm: brief.bpm, sampleRate: 48000, tailSeconds: 2, palette: brief.palette, fps: OrchestraFiles.fps)
                }.value
                render.fade(in: 0.3, out: 1.5)
                let r = render
                if video {
                    self?.busy = "Drawing the video"
                    let url = OrchestraFiles.folder.appendingPathComponent(name + ".mp4")
                    do {
                        try await OrchestraFiles.writeShort(url, r, card: card) { p in Task { @MainActor in self?.shortProgress = p } }
                        self?.savedText = "Made \(url.lastPathComponent): a \(timeString(r.seconds)) vertical video ready for Reels, Shorts or TikTok."
                        self?.lastSaved = url
                        ActivityCenter.shared.saved(url, what: "Video short")
                        self?.busy = nil
                        self?.makingShort = false
                        return
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try? FileManager.default.removeItem(at: url)
                        self?.error = "This Mac couldn't write the video (\(error.localizedDescription)), so Booth made the short as audio instead."
                    }
                }
                self?.busy = "Making the M4A"
                let url = OrchestraFiles.folder.appendingPathComponent(name + ".m4a")
                try await Task.detached(priority: .userInitiated) { try OrchestraFiles.writeM4a(url, r) }.value
                self?.savedText = "Made \(url.lastPathComponent), \(timeString(r.seconds)) long."
                self?.lastSaved = url
                ActivityCenter.shared.saved(url, what: "Audio short")
            } catch is CancellationError {
            } catch {
                self?.error = "Booth couldn't make the short: \(error.localizedDescription)"
            }
            self?.busy = nil
            self?.makingShort = false
        }
    }
}
