import AppKit
import AVFoundation
import BoothSound
import Foundation
import SwiftUI

/// "Score a story or game": drop in a script, a book, a story, a game design document or a level sheet. Booth reads
/// its scenes and feelings on this Mac, writes a theme for the story and one for each main character, scores every
/// scene or level, plays any cue on its own band, and exports the whole score as a production kit. Asks no AI anything
/// and needs no music program. A port of the Windows app's SoundtrackViewModel.
@MainActor
final class SoundtrackModel: ObservableObject {
    @Published var score: Soundtrack?
    @Published var busy: String?
    @Published var error: String?
    @Published var progress = 0.0
    @Published var pasted = ""
    @Published var scoreTitle = ""
    @Published var medium: StoryMedium = .book
    @Published var palette: ScorePalette = .auto
    @Published var length: CueLength = .standard
    @Published var layers = true
    @Published var withStems = true
    @Published var exported: URL?
    /// The cue playing, by its id.
    @Published var playing: String?
    @Published private(set) var drafts: [Soundtrack] = []

    private(set) var story: StoryDocument?
    private(set) var reading: StoryReading?
    private var player: AVAudioPlayer?
    private var playingFile: URL?
    private var ticker: Timer?
    private var work: Task<Void, Never>?
    private var cancelFlag = Flag()
    let root: URL

    /// A flag that a background job checks between steps.
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func set() { lock.lock(); on = true; lock.unlock() }
    }

    init(root: URL = Library.root) {
        self.root = root
        refreshDrafts()
    }

    static func color(_ m: Mood) -> Color {
        switch m {
        case .calm, .wonder: return BoothColor.mint
        case .joyful, .playful, .triumphant: return Color(hex: 0xE8C27A)
        case .romantic: return Color(hex: 0xF29BC2)
        case .sad: return Color(hex: 0x7FA7E8)
        case .mystery: return BoothColor.lilac
        case .tense, .dark: return BoothColor.haze
        case .action, .epic: return BoothColor.coral
        }
    }

    // MARK: - What's on screen

    var isBusy: Bool { busy != nil }
    var isGame: Bool { score?.medium == .game }
    var title: String { (score?.title).flatMap { $0.isEmpty ? nil : $0 } ?? "Score a story or game" }

    var readLine: String {
        guard let d = story, let s = score else {
            guard let s = score else { return "" }
            return "\(s.medium.title) · \(s.cues.count) cues · about \(SoundtrackKit.time(s.seconds)) of music"
        }
        let words = NumberFormatter.localizedString(from: NSNumber(value: d.words), number: .decimal)
        return "\(d.sourceKind)\(d.sourceName.isEmpty ? "" : " · \(d.sourceName)") · \(words) words · \(d.parts.count) \(partsWord(d)) · \(s.cues.count) cues · about \(SoundtrackKit.time(s.seconds)) of music"
    }

    var feelLine: String {
        guard let s = score, let r = reading else { return "" }
        let share = r.share.filter { $0.value >= 0.08 }.sorted { ($0.value, -$0.key.order) > ($1.value, -$1.key.order) }
            .map { "\($0.key.title.lowercased()) \(Int(($0.value * 100).rounded()))%" }.joined(separator: ", ")
        return "Main feeling: \(s.main.title.lowercased()). Home key: \(s.homeKey.longName). \(share)"
            + (s.southAsian ? ". It's set in South Asia, so \"Let Booth pick\" uses South Asian styles." : ".")
    }

    var castLine: String {
        guard let r = reading else { return "" }
        return r.characters.isEmpty ? "One theme for the story; Booth found no main characters to give their own."
            : "Themes for \(r.characters.prefix(3).joined(separator: ", ")), and one for the story."
    }

    var themeLines: [String] {
        (score?.themes ?? []).map { t in
            t.name == "Main theme" ? "Main theme: the story itself. Opens and closes the score, and plays in every scene without a lead character."
                : "\(t.name)'s theme: plays when \(t.name) leads, answered by the main theme in the big moments."
        }
    }

    var exportHint: String {
        if isGame { return "Seamless loops at 48 kHz with loop points, explore and intense layers, stems and MIDI for every cue, the themes as MIDI, a cue sheet for Excel and a brief." }
        if score?.medium == .book { return "The score as an album at 44.1 kHz, stems and MIDI for every cue, the themes as MIDI, a cue sheet for Excel and a brief." }
        return "Every cue mastered at 48 kHz, stems and MIDI for every cue, the themes as MIDI, a cue sheet for Excel and a music brief."
    }

    var stemsLabel: String {
        guard let s = score else { return "Stems for every part of every cue" }
        return "Stems for every part of every cue (the kit is about \(size(SoundtrackKit.estimateBytes(s, stems: true))), or \(size(SoundtrackKit.estimateBytes(s, stems: false))) without)"
    }

    private func size(_ b: Int) -> String { b >= 1_000_000_000 ? String(format: "%.1f GB", Double(b) / 1e9) : "\(max(1, b / 1_000_000)) MB" }
    private func partsWord(_ d: StoryDocument) -> String { d.medium == .film ? "scenes" : d.medium == .game ? "levels" : "parts" }

    func facts(_ c: ScoreCue) -> String {
        let a = c.arrangement
        return "\(c.composition.genre.title) · \(c.composition.bpm) BPM · \(a.key.longName) · \(SoundtrackKit.time(c.seconds))\(c.loop ? " · loops" : "") · \(c.theme)"
    }

    struct MapBlock: Identifiable {
        var cue: ScoreCue
        var share: Double
        var id: String { cue.id }
    }

    /// The map: one block per cue (a game level once), as wide as it is long.
    var map: [MapBlock] {
        guard let s = score else { return [] }
        let cues = s.cues.filter { $0.layer != .intense }
        let total = max(1, cues.reduce(0) { $0 + $1.seconds })
        return cues.map { MapBlock(cue: $0, share: $0.seconds / total) }
    }

    // MARK: - Opening and leaving

    func refreshDrafts() { drafts = Array(Soundtrack.all(root).prefix(8)) }

    func newScore() {
        stop()
        story = nil
        reading = nil
        score = nil
        exported = nil
        pasted = ""
        refreshDrafts()
    }

    func openDraft(_ d: Soundtrack) {
        guard !isBusy else { return }
        stop()
        story = nil
        reading = nil
        exported = nil
        score = d
        scoreTitle = d.title
        medium = d.medium
        palette = d.palette
    }

    /// A file dropped in or picked: Booth reads it and writes the score.
    func use(_ url: URL) {
        guard !isBusy else { return }
        guard StoryReader.canRead(url) else {
            error = "Booth can't read that kind of file. Drop in a script, book or level list: PDF, EPUB, Word, Excel, CSV, JSON, Fountain, Final Draft or text."
            return
        }
        stop()
        run("Reading your story") {
            let (doc, r) = try await Task.detached(priority: .userInitiated) { () throws -> (StoryDocument, StoryReading) in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let d = try StoryReader.read(url)
                return (d, ThemeReader.read(d))
            }.value
            self.took(doc, r)
        }
    }

    func usePasted() {
        let text = pasted
        guard !isBusy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        stop()
        run("Reading your story") {
            let (doc, r) = await Task.detached(priority: .userInitiated) { () -> (StoryDocument, StoryReading) in
                let d = StoryReader.fromPasted(text)
                return (d, ThemeReader.read(d))
            }.value
            if doc.words < 3 || doc.parts.isEmpty { self.error = "There aren't enough words to score yet."; return }
            self.took(doc, r)
        }
    }

    private func took(_ doc: StoryDocument, _ r: StoryReading) {
        story = doc
        reading = r
        exported = nil
        medium = doc.medium
        layers = true
        scoreTitle = ""
        plan()
    }

    private var options: ScoreOptions {
        ScoreOptions(medium: medium, palette: palette, length: length, layers: layers, title: scoreTitle)
    }

    /// Writes the score again from the writing with the choices on screen. A score opened from the list has no
    /// writing behind it, so it keeps its cues and only takes a new name.
    func plan() {
        guard let doc = story, let r = reading else {
            let t = scoreTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if var s = score, !t.isEmpty, t != s.title { s.title = t; score = s; save() }
            return
        }
        stop()
        var s = Spotter.plan(doc, r, options)
        if let old = score { s.id = old.id; s.created = old.created }
        score = s
        exported = nil
        save()
        refreshDrafts()
    }

    func pick(medium m: StoryMedium) { guard !isBusy, story != nil else { return }; medium = m; plan() }
    func pick(palette p: ScorePalette) { guard !isBusy, story != nil else { return }; palette = p; plan() }
    func pick(length l: CueLength) { guard !isBusy, story != nil else { return }; length = l; plan() }
    func setLayers(_ on: Bool) { guard !isBusy, story != nil else { return }; layers = on; plan() }

    private func save() {
        guard let s = score else { return }
        do { try s.save(Soundtrack.folder(root)) } catch { self.error = "Booth couldn't save your score: \(error.localizedDescription)" }
    }

    func changeMood(_ cue: ScoreCue, to mood: Mood) {
        guard var s = score, !isBusy, mood != cue.mood, let i = s.cues.firstIndex(where: { $0.id == cue.id }) else { return }
        stop()
        Spotter.recompose(&s, cueAt: i, mood: mood)
        score = s
        exported = nil
        save()
    }

    /// Opens the cue in the composer, where every choice can be changed and the cue taken to Ardour.
    func compose(_ cue: ScoreCue, _ studio: Studio) {
        guard !isBusy else { return }
        stop()
        var c = cue.composition
        c.id = UUID()
        c.title = "\(score?.title ?? "") \(cue.number) \(cue.fullTitle)".trimmingCharacters(in: .whitespaces)
        c.changed = Date()
        do {
            _ = try c.save(Composition.draftsFolder(root))
            studio.screen = .compose
        } catch { self.error = "Booth couldn't open that cue in the composer: \(error.localizedDescription)" }
    }

    // MARK: - Listening

    func togglePlay(_ cue: ScoreCue) {
        if playing == cue.id { stop(); return }
        stop()
        let flag = Flag()
        cancelFlag = flag
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("booth-cue-\(UUID().uuidString).wav")
        run("Playing \(cue.number)", cancellable: false) {
            try await Task.detached(priority: .userInitiated) {
                let r = try SoundtrackKit.render(cue, rate: SketchSynth.rate, cancelled: { flag.isSet })
                // A loop plays round twice, so its seam can be heard.
                let mix = cue.loop ? AudioBuffer(sampleRate: r.mix.sampleRate, channels: r.mix.channels.map { $0 + $0 }) : r.mix
                try WAVFile.write(file, mix, bits: 16)
            }.value
            if flag.isSet { try? FileManager.default.removeItem(at: file); return }
            self.start(file, cue.id)
        }
    }

    private func start(_ file: URL, _ id: String) {
        forget()
        do {
            let p = try AVAudioPlayer(contentsOf: file)
            p.play()
            player = p
            playingFile = file
            playing = id
            ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let p = self.player else { return }
                    if !p.isPlaying { self.stop() }
                }
            }
        } catch { self.error = "Booth couldn't play that cue: \(error.localizedDescription)" }
    }

    func stop() {
        cancelFlag.set()
        ticker?.invalidate()
        ticker = nil
        player?.stop()
        player = nil
        playing = nil
        forget()
    }

    private func forget() {
        if let f = playingFile { try? FileManager.default.removeItem(at: f) }
        playingFile = nil
    }

    func leave() {
        stop()
        work?.cancel()
    }

    // MARK: - The kit

    func export() {
        guard let s = score, !isBusy else { return }
        stop()
        let folder = root.appendingPathComponent("Soundtrack kits", isDirectory: true)
        let stems = withStems
        let flag = Flag()
        cancelFlag = flag
        progress = 0
        run("Making the soundtrack kit", cancellable: false) {
            let zip = try await Task.detached(priority: .userInitiated) {
                try SoundtrackKit.write(s, to: folder, stems: stems, progress: { step, done in
                    Task { @MainActor [weak self] in
                        guard let self, self.isBusy, step != "Done" else { return }
                        self.busy = "Soundtrack kit: \(step)"
                        self.progress = done
                    }
                }, cancelled: { flag.isSet })
            }.value
            self.exported = zip
            ActivityCenter.shared.saved(zip, what: "Soundtrack kit")
        }
    }

    func cancelWork() { cancelFlag.set(); work?.cancel() }

    func showExport() {
        guard let f = exported else { return }
        NSWorkspace.shared.activateFileViewerSelecting([f])
    }

    private func run(_ label: String, cancellable: Bool = true, _ body: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        busy = label
        error = nil
        work = Task {
            do { try await body() } catch is CancellationError {
            } catch is RenderCancelled {
            } catch { self.error = error.localizedDescription }
            self.busy = nil
        }
    }
}
