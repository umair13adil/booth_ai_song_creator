import AVFoundation
import BoothSound
import BoothTune
import Foundation
import SwiftUI

/// Everything the pitch map draws: the voice as sung and as tuned (a note per 5 ms, NaN for silence) and the notes in it.
struct PitchPicture: Equatable {
    var sung: [Float]
    var tuned: [Float]
    var notes: [SungNote]
    var fixes: [Int: NoteFix]
    var allowed: [Bool]
    var seconds: Double
}

/// "Tune a vocal": drop in any recording of a voice, put it in tune, from hardly noticeable to robotic, and save it. It
/// needs no music program and asks no AI anything. The same screen as the Windows app's TuneViewModel.
@MainActor
final class TuneModel: ObservableObject {
    @Published var take: VocalTake?
    @Published var name = ""
    @Published private(set) var settings = TuneSettings()
    @Published var picture: PitchPicture?
    @Published var busy: String?
    @Published var error: String?
    /// Listening to the recording as it was sung, to compare. What is saved is always tuned.
    @Published var plain = false
    @Published var playing = false
    @Published var position = 0.0
    @Published var saved: URL?
    @Published var selected: Int?
    @Published var viewFrom = 0.0
    @Published var viewSpan = 8.0
    /// Singing through the live tuner, instead of working on a recording.
    @Published var isLive = false

    let live = LiveTuneModel()
    private var player: AVAudioPlayer?
    private var clock: Timer?
    private var rest: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var unkept = false

    static let ownNotes = "My own notes"
    var scales: [String] { VoiceScale.all.map(\.name) + [Self.ownNotes] }

    var isBusy: Bool { busy != nil }
    var seconds: Double { take?.audio.seconds ?? 0 }
    var viewMax: Double { max(0, seconds - viewSpan) }
    var facts: String {
        guard let t = take else { return "" }
        return [timeString(t.audio.seconds), t.key.map { "sounds like \($0.longName)" } ?? "no clear key", "\(picture?.notes.count ?? 0) notes"].joined(separator: " · ")
    }
    var inTune: String {
        guard let p = picture, let off = VoiceTuner.centsOff(p.notes) else { return "" }
        return off < 8 ? String(format: "Your held notes are already very close: %.0f cents off on average. A semitone is 100.", off)
            : String(format: "Your held notes are %.0f cents off on average. A semitone is 100.", off)
    }
    /// More than a voice in the file: tuning would grab the wrong notes.
    var notAlone: Bool { (take?.clear ?? 1) < VocalTake.clearEnough }
    var allowed: [Bool] { settings.allowed }
    var scaleName: String { VoiceScale.find(settings.key.root, allowed)?.name ?? Self.ownNotes }

    // MARK: - Opening a recording

    func stop() {
        work?.cancel()
        rest?.cancel()
        keep()
        player?.stop()
        stoppedPlaying()
    }

    func leave() { stop(); live.stop() }

    /// A file dropped in or picked.
    func use(_ url: URL, name: String? = nil) {
        guard !isBusy else { return }
        guard QuickAudio.isAudio(url) else { error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return }
        stop()
        isLive = false
        let called = name ?? url.deletingPathExtension().lastPathComponent
        run("Listening to your vocal") {
            let audio = try QuickAudio.read(url)
            let x = Resampler.convert(audio.mono(), from: audio.sampleRate, to: Int(VocalAnalyzer.rate))
            let bpm = VocalAnalyzer.analyze(samples: x).tempos.first?.bpm ?? 100
            let heard = try VocalTake.listen(audio, bpm: bpm)
            let before = TuneStore.kept(called, heard)
            return (heard, before)
        } done: { [weak self] (r: (VocalTake, TuneSettings?)) in
            guard let self else { return }
            let (heard, before) = r
            self.take = heard
            self.name = called
            self.plain = false; self.position = 0; self.saved = nil; self.selected = nil; self.viewFrom = 0; self.unkept = false
            self.viewSpan = min(8, heard.audio.seconds)
            var s = TuneSettings(key: heard.key ?? TuneKey(root: 0, minor: false),
                                 notes: heard.key == nil ? VoiceScale.all[VoiceScale.all.count - 1].from(0) : nil)
            s = TuneLook.all[0].on(s)
            self.settings = before ?? s
            self.draw()
        }
    }

    /// Runs slow work off the main thread, with the loader showing, and hands the result back.
    private func run<T: Sendable>(_ label: String, _ job: @escaping @Sendable () throws -> T, done: @escaping (T) -> Void) {
        guard busy == nil else { return }
        busy = label
        error = nil
        let started = Date()
        work = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Result<T, Error>(catching: { try job() }) }.value
            guard let self else { return }
            self.busy = nil
            if Task.isCancelled { return }
            switch result {
            case .success(let v):
                ActivityCenter.shared.finished(label, seconds: Date().timeIntervalSince(started))
                done(v)
            case .failure(let e):
                self.error = e.localizedDescription
                ActivityCenter.shared.failed(label, e.localizedDescription, seconds: Date().timeIntervalSince(started))
            }
        }
    }

    // MARK: - The settings

    private func set(_ s: TuneSettings) {
        guard take != nil else { return }
        settings = s
        saved = nil
        unkept = true
        draw()
        // The sound is made again once the sliders rest.
        rest?.cancel()
        rest = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.rested()
        }
    }

    private func draw() {
        guard let t = take else { return }
        picture = PitchPicture(sung: t.sung(settings), tuned: t.tunedPitch(settings), notes: t.notes(settings), fixes: settings.fixes, allowed: allowed, seconds: t.audio.seconds)
    }

    func pick(_ l: TuneLook) { set(l.on(settings)) }
    /// The slider goes from slow on the left to instant on the right.
    var speed: Double { get { TuneSettings.maxSpeedMs - settings.speedMs } set { var s = settings; s.speedMs = (TuneSettings.maxSpeedMs - newValue).rounded(); set(s) } }
    var speedText: String { settings.speedMs < 1 ? "Instant" : String(format: "%.0f ms", settings.speedMs) }
    var amount: Double { get { settings.amount * 100 } set { var s = settings; s.amount = newValue / 100; set(s) } }
    var vibrato: Double { get { settings.vibrato * 100 } set { var s = settings; s.vibrato = newValue / 100; set(s) } }
    var strict: Bool { get { settings.strict } set { var s = settings; s.strict = newValue; set(s) } }
    var clean: Bool { get { settings.clean } set { var s = settings; s.clean = newValue; set(s) } }
    var a4: Double { get { settings.a4 } set { var s = settings; s.a4 = min(max(newValue, TuneSettings.minA4), TuneSettings.maxA4); set(s) } }
    var harmonyLevel: Double { get { settings.harmonyLevel * 100 } set { var s = settings; s.harmonyLevel = newValue / 100; set(s) } }
    func pickHarmony(_ h: HarmonyStyle) { var s = settings; s.harmony = h; set(s) }
    func pickFinish(_ f: String?) { var s = settings; s.finish = f; set(s) }

    func setRoot(_ root: Int) { setScale(root, VoiceScale.find(settings.key.root, allowed) ?? VoiceScale.of(settings.key)) }
    func setScale(named name: String) { if let sc = VoiceScale.all.first(where: { $0.name == name }) { setScale(settings.key.root, sc) } }
    private func setScale(_ root: Int, _ sc: VoiceScale) {
        let key = TuneKey(root: root, minor: sc.isMinor)
        var s = settings
        s.key = key
        s.notes = sc == VoiceScale.of(key) ? nil : sc.from(root)
        set(s)
    }

    func toggleNote(_ n: Int) {
        var notes = allowed
        notes[n].toggle()
        // The last one stays: a voice has to land somewhere.
        if notes.contains(true) { var s = settings; s.notes = notes; set(s) }
    }

    // MARK: - One note

    var note: SungNote? { picture?.notes.first { $0.from == selected } }
    var fix: NoteFix? { selected.flatMap { settings.fixes[$0] } }
    var noteText: String {
        guard let n = note else { return "" }
        if fix?.asSung == true { return "\(Self.sungName(n)), left as you sang it" }
        if let to = fix?.note { return "\(Self.sungName(n)), moved to \(SungNote.name(to)) by you" }
        return "\(Self.sungName(n)), going to \(SungNote.name(n.target))"
    }
    /// "You sang C#4 +18 cents": the note it's nearest to, and how far from it.
    static func sungName(_ n: SungNote) -> String {
        let near = Int(n.centre.rounded())
        let cents = Int((100 * (n.centre - Double(near))).rounded())
        return "You sang \(SungNote.name(near))" + (cents == 0 ? "" : " \(cents > 0 ? "+" : "−")\(abs(cents)) cents")
    }

    private func setFix(_ from: Int, _ f: NoteFix?) {
        var s = settings
        s.fixes[from] = f
        set(s)
    }
    func select(_ n: SungNote) { selected = n.from }
    func move(_ n: SungNote, to: Int) { selected = n.from; setFix(n.from, NoteFix(note: to)) }
    func noteUp() { if let n = note { setFix(n.from, NoteFix(note: n.target + 1)) } }
    func noteDown() { if let n = note { setFix(n.from, NoteFix(note: n.target - 1)) } }
    func noteAsSung() { if let n = note { setFix(n.from, NoteFix(asSung: true)) } }
    func noteReset() { if let n = note { setFix(n.from, nil) } }
    func resetNotes() { var s = settings; s.fixes = [:]; set(s) }
    func zoom(_ by: Double) {
        let middle = viewFrom + viewSpan / 2
        viewSpan = min(max(viewSpan * by, 1), max(1, min(60, seconds)))
        viewFrom = min(max(middle - viewSpan / 2, 0), viewMax)
    }

    // MARK: - Listening

    func togglePlay() {
        if playing { player?.stop(); stoppedPlaying(); return }
        listen(from: position >= seconds - 0.2 ? 0 : position)
    }

    /// Switches between tuned and as sung at the same spot.
    func compare(plain p: Bool) {
        guard take != nil, !isBusy else { return }
        plain = p
        listen(from: nil)
    }

    func seek(_ t: Double) {
        position = min(max(t, 0), seconds)
        if playing { listen(from: position) }
    }

    /// Plays from a moment, or from where it is by the time the sound is ready.
    private func listen(from: Double?) {
        guard let t = take else { return }
        let s = settings, n = name
        run("Tuning") { try TuneStore.preview(n, t, s) } done: { [weak self] (files: TuneStore.Preview) in
            guard let self, self.take === t else { return }
            let at = from ?? (self.playing ? (self.player?.currentTime ?? self.position) : self.position)
            do {
                self.player?.stop()
                let p = try AVAudioPlayer(contentsOf: self.plain ? files.sung : files.tuned)
                p.currentTime = min(at, max(0, p.duration - 0.05))
                p.play()
                self.player = p
                self.playing = true
                self.startClock()
            } catch { self.error = "Booth couldn't play your vocal: \(error.localizedDescription)" }
            // A slider moved while this was being made.
            if s != self.settings { self.rest?.cancel(); self.rested() }
        }
    }

    private func rested() {
        if isBusy {
            rest = Task { [weak self] in try? await Task.sleep(nanoseconds: 300_000_000); self?.rested() }
            return
        }
        keep()
        if playing { listen(from: nil) }
    }

    private func startClock() {
        clock?.invalidate()
        let c = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(c, forMode: .common)
        clock = c
    }

    private func tick() {
        guard let p = player else { return }
        if !p.isPlaying { stoppedPlaying(); return }
        position = min(seconds, p.currentTime)
        // The picture turns its page when the playhead leaves it.
        if position > viewFrom + viewSpan * 0.95 || position < viewFrom { viewFrom = min(max(position - viewSpan * 0.05, 0), viewMax) }
    }

    private func stoppedPlaying() {
        clock?.invalidate()
        clock = nil
        playing = false
        if position >= seconds - 0.3 { position = 0 }
    }

    // MARK: - Keeping and saving

    /// Changes are kept as they're made, so the same recording can be dropped in again another day.
    private func keep() {
        guard let t = take, unkept else { return }
        do { try TuneStore.keep(name, t, settings); unkept = false } catch { self.error = "Booth couldn't keep these settings: \(error.localizedDescription)" }
    }

    func save(m4a: Bool) {
        guard let t = take, !isBusy else { return }
        stop()
        let s = settings, n = name
        run(m4a ? "Saving your M4A" : "Saving your vocal") { try TuneStore.save(n, t, s, m4a: m4a) } done: { [weak self] (file: URL) in
            self?.unkept = false
            self?.saved = file
            ActivityCenter.shared.saved(file, what: "Tuned vocal")
        }
    }
}

/// Where tuned vocals live: Library/Tuned vocals/<recording>/, with the settings beside what's saved, so dropping the
/// same file in again carries on where it was left.
enum TuneStore {
    struct Note: Codable { var samples: Int; var rate: Int; var settings: TuneSettings }
    struct Preview: Sendable { var tuned: URL; var sung: URL }

    static func folder(_ name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return Library.root.appendingPathComponent("Tuned vocals").appendingPathComponent(safe.isEmpty ? "Vocal" : safe)
    }

    static func keep(_ name: String, _ t: VocalTake, _ s: TuneSettings) throws {
        let dir = folder(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(Note(samples: t.audio.length, rate: t.audio.sampleRate, settings: s)).write(to: dir.appendingPathComponent("tuning.json"), options: .atomic)
    }

    /// The settings kept for this recording. Nil for a new one, or another recording with the same name.
    static func kept(_ name: String, _ t: VocalTake) -> TuneSettings? {
        guard let d = try? Data(contentsOf: folder(name).appendingPathComponent("tuning.json")),
              let n = try? JSONDecoder().decode(Note.self, from: d), n.samples == t.audio.length, n.rate == t.audio.sampleRate else { return nil }
        return n.settings
    }

    /// The two files to listen to and compare: tuned, and as it was sung, just as loud.
    static func preview(_ name: String, _ t: VocalTake, _ s: TuneSettings) throws -> Preview {
        let dir = folder(name).appendingPathComponent("Listen")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var h: UInt64 = 1469598103934665603
        for b in "\(VoiceTuner.revision)|\(t.audio.length)|\(s.soundKey)".utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let key = String(h, radix: 36)
        let tuned = dir.appendingPathComponent("tuned \(key).wav"), sung = dir.appendingPathComponent("sung \(key).wav")
        let fm = FileManager.default
        if fm.fileExists(atPath: tuned.path) && fm.fileExists(atPath: sung.path) { return Preview(tuned: tuned, sung: sung) }
        let audio = try t.render(s)
        let plain = t.asSung(audio)
        try WAVFile.write(sung, plain, bits: 16)
        try WAVFile.write(tuned, audio, bits: 16)
        // Only the latest few previews are kept.
        if let all = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let old = all.sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            for u in old.dropFirst(8) where u != tuned && u != sung { try? fm.removeItem(at: u) }
        }
        return Preview(tuned: tuned, sung: sung)
    }

    /// Saves the tuned vocal as a 24-bit WAV, or an M4A. Earlier ones stay.
    static func save(_ name: String, _ t: VocalTake, _ s: TuneSettings, m4a: Bool) throws -> URL {
        let dir = folder(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = m4a ? "m4a" : "wav"
        var file = dir.appendingPathComponent("\(dir.lastPathComponent) tuned.\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: file.path) { file = dir.appendingPathComponent("\(dir.lastPathComponent) tuned \(n).\(ext)"); n += 1 }
        let audio = try t.render(s)
        if m4a {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("booth-tuned-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try WAVFile.write(tmp, audio, bits: 16)
            try QuickAudio.writeM4A(from: tmp, to: file)
        } else {
            try WAVFile.write(file, audio, bits: 24)
        }
        try keep(name, t, s)
        return file
    }
}
