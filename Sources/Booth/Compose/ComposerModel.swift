import AppKit
import BoothSound
import Foundation

/// Compose first: a singer with no DAW skills builds a whole song before they sing, one plain step at a time.
/// Every change is heard at once on Booth's own band, with no music program, and the song then goes three ways:
/// sing on it now (Quick Vocal), take it to the studio (Ardour, the band already built), or a producer pack.
/// A port of the Windows app's ComposerViewModel.
@MainActor
final class ComposerModel: ObservableObject {
    @Published private(set) var c: Composition
    @Published var drafts: [Composition] = []
    @Published var busy: String?
    @Published var error: String?
    @Published var playing = false
    @Published var playingSection: Int?   // start bar of the section that plays on its own
    @Published var position = 0.0
    @Published var exported: URL?
    /// Play the song without the guide tune, as the producer's instrumental.
    @Published var withTune = true { didSet { if playing { replaySoon() } } }

    private let player = ComposePlayer()
    private var ticker: Timer?
    private var settle: Timer?
    private var playingStartBar = 1
    private var playingTo: Int?
    private var work: Task<Void, Never>?
    let root: URL

    static let voices: [(title: String, low: Int, high: Int)] = [("Low voice", 45, 62), ("Middle voice", 55, 72), ("High voice", 60, 77)]

    init(root: URL = Library.root) {
        self.root = root
        let all = Composition.drafts(root)
        c = all.first ?? Composition.from(ComposerTemplates.all[0])
        drafts = Array(all.prefix(12))
        if all.isEmpty { save() }
        player.onEnded = { [weak self] in self?.ended() }
        player.onError = { [weak self] e in self?.ended(); self?.error = e }
    }

    // MARK: - What's on screen

    var arrangement: Arrangement { c.arrangement() }
    var title: String { c.title.isEmpty ? "Compose a song" : c.title }
    var isBusy: Bool { busy != nil }
    var styleLine: String { "\(c.genre.title) · \(c.genre.recipe.family.title)" }
    var lengthText: String {
        let a = arrangement
        return "\(clock(Double(a.totalBars) * a.barSeconds)) · \(a.totalBars) bars · \(a.sections.count) sections"
    }
    var targetText: String { "About \(clock(c.targetSeconds))" }
    var tempoText: String {
        let r = c.genre.recipe.tempo
        return "\(c.bpm) BPM · \(c.genre.title) usually sits between \(Int(r.low)) and \(Int(r.high))"
    }
    var chordLine: String {
        let a = arrangement
        var seen: Set<Section.Kind> = []
        return a.sections.filter { ($0.kind == .verse || $0.kind == .chorus) && seen.insert($0.kind).inserted }
            .map { s in "\(s.kind == .chorus ? "Chorus" : "Verse"): " + a.chords(for: s).map { $0.name(in: a.key) }.joined(separator: " ") }
            .joined(separator: "   ")
    }
    var tuneHint: String {
        c.guideTune
            ? "A simple tune Booth wrote over your chords, in your range. Hum it, change it, or put your own words to it. It isn't in the beat you sing over."
            : "No guide tune. Turn it on for a melody idea to learn."
    }
    var grooves: [DrumStyle] {
        let g = c.genre.recipe.grooves
        return g.contains(c.drums) ? g : [c.drums] + g
    }
    var kits: [DrumKit] {
        var out: [DrumKit] = []
        for k in [c.genre.recipe.kit, c.genre.recipe.otherKit, c.kit] where !out.contains(k) { out.append(k) }
        return out
    }
    var nowPlaying: String {
        guard playing else { return "" }
        let a = arrangement
        let bar = max(1, min(a.totalBars, playingStartBar + Int(max(0, position) / a.barSeconds)))
        let sec = Arranger.sectionAt(bar, a)
        return "\(sec.name) · bar \(bar) · \(clock(Double(playingStartBar - 1) * a.barSeconds + position))"
    }
    func sectionRow(_ s: Section) -> (bars: String, start: String, chords: String) {
        let a = arrangement
        let chords = a.chordPerBar
        let row = (s.startBar..<s.endBar).filter { $0 - 1 < chords.count }.prefix(8).map { chords[$0 - 1].name(in: a.key) }.joined(separator: " ")
        return (s.bars == 1 ? "1 bar" : "\(s.bars) bars", clock(Double(s.startBar - 1) * a.barSeconds), row + (s.bars > 8 ? " …" : ""))
    }

    func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    // MARK: - Changing the song

    /// Something changed: save it, and, while the song plays, hear it once the singer stops moving things.
    private func change(_ edit: (inout Composition) -> Void) {
        var next = c
        edit(&next)
        guard next != c else { return }
        c = next
        exported = nil
        save()
        if playing { replaySoon() }
    }

    private func save() {
        do { try c.save(Composition.draftsFolder(root)) } catch { self.error = "Booth couldn't save your composition: \(error.localizedDescription)" }
        let all = Composition.drafts(root)
        drafts = Array(all.prefix(12))
    }

    func pick(_ t: ComposerTemplate) {
        guard !isBusy else { return }
        var next = Composition.from(t)
        // A new starting point keeps the singer's name and voice.
        next.id = c.id; next.title = c.title; next.lowNote = c.lowNote; next.highNote = c.highNote; next.created = c.created
        change { $0 = next }
    }

    func pick(_ g: Genre) {
        guard !isBusy, g != c.genre else { return }
        change { $0.useStyle(g); $0.templateId = ""; $0.templateTitle = "" }
    }

    func newComposition() {
        guard !isBusy else { return }
        stop()
        var next = Composition.from(ComposerTemplates.all[0])
        next.lowNote = c.lowNote; next.highNote = c.highNote
        c = next
        exported = nil
        save()
    }

    func open(_ d: Composition) {
        guard !isBusy, d.id != c.id else { return }
        stop()
        c = Composition.load(Composition.draftsFolder(root).appendingPathComponent(d.id.uuidString.replacingOccurrences(of: "-", with: "").lowercased() + ".json")) ?? d
        exported = nil
    }

    /// The name changes nothing that is heard, so it is saved without playing the song again.
    func setTitle(_ t: String) {
        let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean != c.title else { return }
        c.title = clean
        save()
    }
    func pickForm(_ id: String) { change { $0.form = id } }
    func setLength(_ s: Double) { change { $0.targetSeconds = (s / 15).rounded() * 15 } }
    func setBpm(_ b: Double) { change { $0.bpm = max(50, min(180, Int(b.rounded()))) } }
    func setKey(_ k: MusicalKey) { change { $0.key = k } }
    func pickGroove(_ d: DrumStyle) { change { $0.groove = nil; $0.drums = d } }
    func pickKit(_ k: DrumKit) { change { $0.kit = k } }
    func pickChords(_ v: Int) { change { $0.chords = v } }
    func set(_ path: WritableKeyPath<Composition, Bool>, _ on: Bool) { change { $0[keyPath: path] = on } }
    func setHoldEnding(_ on: Bool) { change { $0.ending = on ? .hold : .groove } }
    func setFills(_ v: Double) { change { $0.fills = max(0, min(1, v)) } }
    func anotherTune() { change { $0.tuneVariant += 1; $0.guideTune = true } }
    func pickVoice(low: Int, high: Int) { change { $0.lowNote = low; $0.highNote = high } }
    func setLevel(_ p: ComposerPart, _ db: Double) { change { $0.levels[p.rawValue] = (db * 10).rounded() / 10 } }
    func setOn(_ p: ComposerPart, _ on: Bool) { change { if on { $0.muted.remove(p.rawValue) } else { $0.muted.insert(p.rawValue) } } }
    func pickMaster(_ m: String) { change { $0.master = m } }
    func resetMix() {
        change {
            $0.levels = Dictionary(uniqueKeysWithValues: ComposerPart.allCases.map { ($0.rawValue, $0.defaultLevel) })
            $0.muted = []
        }
    }
    func available(_ p: ComposerPart) -> Bool { p == .strings ? c.strings : p == .melody ? c.guideTune : true }

    // MARK: - Listening

    func togglePlay() {
        if playing && playingSection == nil { stop(); return }
        play(from: 1, to: nil, section: nil)
    }

    func toggleSection(_ s: Section) {
        if playing && playingSection == s.startBar { stop(); return }
        play(from: s.startBar, to: s.endBar, section: s.startBar)
    }

    private func play(from: Int, to: Int?, section: Int?) {
        settle?.invalidate()
        do { try player.play(c, fromBar: from, toBar: to, withTune: withTune && c.guideTune) } catch {
            self.error = "Booth couldn't play through this Mac's output: \(error.localizedDescription)"
            return
        }
        playingStartBar = from
        playingTo = to
        playingSection = section
        playing = true
        position = 0
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.position = self.player.position }
        }
    }

    /// The song changed while it played: carry on from the bar it had got to, with the change in.
    private func replaySoon() {
        settle?.invalidate()
        settle = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                let a = self.arrangement
                if let s = self.playingSection, let sec = a.sections.first(where: { $0.startBar == s }) ?? a.sections.first(where: { s >= $0.startBar && s < $0.endBar }) {
                    self.play(from: sec.startBar, to: sec.endBar, section: sec.startBar)
                } else {
                    let bar = max(1, min(a.totalBars, self.playingStartBar + Int(self.player.position / a.barSeconds)))
                    self.play(from: bar, to: nil, section: nil)
                }
            }
        }
    }

    private func ended() {
        ticker?.invalidate()
        playing = false
        playingSection = nil
        position = 0
    }

    func stop() {
        settle?.invalidate()
        player.stop()
        ended()
    }

    func leave() {
        stop()
        work?.cancel()
    }

    // MARK: - Finishing

    private func run(_ label: String, _ body: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        stop()
        busy = label
        error = nil
        work = Task {
            do { try await body() } catch is RenderCancelled {
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
            self.busy = nil
        }
    }

    /// Sing on it now: the instrumental becomes the beat of a new Quick Vocal song.
    func singOnIt(quick: QuickVocalModel, studio: Studio) {
        let snapshot = c
        let producer = quick.producer
        run("Making your beat") {
            let made = try await Task.detached(priority: .userInitiated) { () throws -> QuickSong in
                let beat = try SketchSynth.bounce(snapshot, withTune: false, master: true, cancelled: { Task.isCancelled })
                let title = snapshot.title.isEmpty ? "My composed song" : snapshot.title
                var s = try producer.newSong(beat: beat, beatName: "\(title) (instrumental).wav", title: title)
                s.bpm = Double(snapshot.bpm)
                s.beatKey = snapshot.key.longName
                try producer.save(s)
                return s
            }.value
            quick.reload()
            quick.open(made)
            studio.screen = .quick
        }
    }

    /// Take it to the studio: an ordinary Booth song with the composed band already built in Ardour.
    func toStudio(_ studio: Studio) {
        guard !isBusy else { return }
        stop()
        studio.startComposed(c)
    }

    /// The producer pack: mastered mixes, stems, MIDI, a song sheet and a page that explains them, in one ZIP.
    func exportPack() {
        let snapshot = c
        let folder = root.appendingPathComponent("Producer packs", isDirectory: true)
        run("Making the producer pack") {
            let zip = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                try ProducerPack.write(snapshot, to: folder, progress: { step in
                    Task { @MainActor [weak self] in
                        if let self, self.busy != nil, step != "Done" { self.busy = "Producer pack: \(step.lowercased())" }
                    }
                }, cancelled: { Task.isCancelled })
            }.value
            self.exported = zip
            ActivityCenter.shared.saved(zip, what: "Producer pack")
        }
    }

    func showExport() {
        guard let f = exported else { return }
        NSWorkspace.shared.activateFileViewerSelecting([f])
    }
}
