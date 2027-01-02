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
    var resting = true
    var writing = false
    var live = false
    var meter = 0                 // 0..6
    var glow = 0.0                // 0..1, flashes on each note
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
        !live ? "ready" : resting ? (writing ? "resting · writing" : "resting") : writing ? "playing · writing next" : "playing"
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

/// Realtime Orchestra: the person decides what to compose, the agents plan and play it, and the person conducts while
/// it plays. Brief → plan → play → save. Same flow as the Windows app's OrchestraViewModel.
@MainActor
final class OrchestraModel: ObservableObject {
    enum Phase { case brief, planned, playing, done }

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

    init() {
        players = Instrument.stage.map { PlayerState(instrument: $0, title: $0.title, job: OrchestraPalette.hybrid.short($0)) }
    }

    var isBusy: Bool { busy != nil }
    var showsStage: Bool { phase != .brief }
    /// The waveform has something to show only once the band has played.
    var showsWave: Bool { phase == .playing || phase == .done }
    var canSave: Bool { phase == .playing || phase == .done }
    var eyebrow: String {
        switch phase {
        case .brief: return "What shall we compose?"
        case .planned: return "The Maestro's plan · ready to play"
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
        guard var p = plan, phase != .playing, p.sections.indices.contains(index) else { return }
        p.sections[index].energy = min(max(p.sections[index].energy + by, 0), 10)
        show(p)
    }

    // MARK: - Playing

    func play() {
        guard let plan, !isBusy else { return }
        stop()
        error = nil
        savedText = nil
        let board = ScoreBoard(plan, phraseBars: 4)
        let conductor = Conductor(board, writer: agents)
        let band = OrchestraBand(board, sampleRate: OrchestraAudio.deviceRate())
        self.board = board
        self.conductor = conductor
        self.band = band
        for k in players.indices {
            players[k].muted = false; players[k].soloed = false; players[k].dynamic = 1; players[k].status = "tuning up"
            players[k].cueText = nil; players[k].pendingCue = nil; players[k].activeCue = nil
        }
        suppressEnergy = true
        followPlan = true
        energy = Double(board.energyAt(1))
        suppressEnergy = false
        for k in sections.indices { sections[k].progress = 0; sections[k].isPast = false; sections[k].isNow = false }
        upcoming.removeAll()
        do { try audio.start(band) } catch {
            self.error = "Booth couldn't play through this Mac's speakers: \(error.localizedDescription)"
            self.band = nil; self.board = nil; self.conductor = nil
            return
        }
        phase = .playing
        paused = false
        startTimer()
        // The agents write their first phrases during the two-bar count-in.
        let limit = Double(OrchestraBand.countInBars) * plan.brief.barSeconds * 0.75
        runTask = Task.detached {
            await conductor.rehearse(limit: limit)
            await conductor.run { band.nextPlanBar }
        }
    }

    /// The big round button over the stage: play, pause, carry on, play again.
    func togglePlay() {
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
        for k in players.indices { players[k].glow = 0; players[k].meter = 0; players[k].writing = false; players[k].live = false }
    }

    func leave() { stop(); work?.cancel(); busy = nil }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let band, let board, let conductor else { return }
        let nowBar = band.currentBar, planBar = band.currentPlanBar
        if band.isFinished && band.seconds > 0 && !band.playedNotes.contains(where: { $0.bar >= nowBar }) { stop(); return }

        // Notes flash their instrument when they sound, not when they're planned.
        upcoming += band.drainStarted()
        let beat = band.beat
        let nowStep = nowBar == 0 ? -1 : Double((nowBar - 1) * 16) + beat * 4
        var glow = [Double](repeating: 0, count: Instrument.allCases.count)
        for p in players { glow[p.instrument.rawValue] = p.glow * 0.82 }
        upcoming.removeAll { n in
            guard Double((n.bar - 1) * 16 + n.step) <= nowStep else { return false }
            glow[n.instrument.rawValue] = max(glow[n.instrument.rawValue], Double(n.velocity) / 127)
            return true
        }
        let bar = max(1, planBar)
        let holder = board.motif
        for k in players.indices {
            let i = players[k].instrument
            var p = players[k]
            p.glow = glow[i.rawValue] < 0.01 ? 0 : glow[i.rawValue]
            p.meter = Int((6 * band.level(i)).rounded())
            let st = conductor.stats(i).status
            p.status = st
            p.holdsMotif = holder == i
            p.live = nowBar > 0
            let now = board.phraseAt(i, bar)
            p.resting = p.muted || now == nil || now!.checked.hits == 0
            p.writing = st == "writing"
            if p != players[k] { players[k] = p }
        }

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
            board.setEnergy(Int(energy.rounded()))
            conductor.rewrite(from: band.nextPlanBar + 1)
        }
        tickCues(planBar)
        let phraseSecs = board.plan.brief.barSeconds * Double(board.phraseBars)
        let slow = conductor.usesModel && conductor.slow
            ? String(format: "The AI answers in about %.0f s, slower than a phrase lasts (%.0f s), so only the lead and the motif keep writing and the others repeat their figures. A smaller model keeps everyone writing.", conductor.recentSeconds, phraseSecs)
            : nil
        if slow != slowLine { slowLine = slow }
        let stats = board.band.map { conductor.stats($0) }
        let text: String
        if conductor.usesModel {
            let answered = stats.filter { $0.calls > 0 }
            let mean = answered.isEmpty ? 0 : answered.map(\.meanSeconds).reduce(0, +) / Double(answered.count)
            text = String(format: "AI phrases %ld · repeats %ld · covered by reflex %ld · mean answer %.1f s",
                          stats.map(\.written).reduce(0, +), stats.map(\.repeats).reduce(0, +), stats.map(\.fallbacks).reduce(0, +), mean)
        } else {
            text = "Built-in parts · \(stats.map(\.fallbacks).reduce(0, +)) phrases"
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
        guard let board, !suppressEnergy else { return }
        board.setEnergy(followPlan ? nil : Int(energy.rounded()))
        if let band { conductor?.rewrite(from: band.nextPlanBar + 1) }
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
        // Enter and the motif take over the phrase the player is in: the reflex plays at once, the agent writes what follows.
        if cue == .enter || cue == .takeMotif { conductor?.rewrite(from: max(1, lands - (lands - 1) % board.phraseBars), only: i) } else if cue == .rest { conductor?.rewrite(from: lands + 1, only: i) }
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
                players[k].glow = 1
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
