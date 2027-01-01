import AppKit
import AVFoundation
import BoothSound
import Foundation

/// Quick Vocal: drop a beat, sing, pick a sound, listen, save, all on one screen. It needs no music program and asks no AI
/// anything. Songs live in Booth's songs folder beside studio songs, each with a quick.json.
@MainActor
final class QuickVocalModel: ObservableObject {
    let producer: QuickProducer
    private let recorder = QuickRecorder()
    private let player = QuickPlayer()
    private var recordingFile: URL?
    private var remix: Task<Void, Never>?
    private var ticker: Timer?
    private var wantsMix = false

    @Published var songs: [QuickSong] = []
    @Published var song: QuickSong?
    @Published var busy: String?
    @Published var error: String?
    @Published var recording = false
    @Published var playing = false
    @Published var position = 0.0
    @Published var micLevel: Float = 0
    /// Listening to the voice as it was sung, to compare. What is saved always has the sound on it.
    @Published var plain = false
    @Published var speakers: Speakers = .full
    @Published var exported: URL?

    init(root: URL = Library.root) {
        producer = QuickProducer(root: root)
        recorder.onLevel = { [weak self] v in self?.micLevel = v }
        recorder.onBeatEnded = { [weak self] in
            guard let self, self.recording else { return }
            self.finishTake()
        }
        player.onEnded = { [weak self] in
            guard let self else { return }
            self.wantsMix = false
            self.playing = false
            self.position = 0
            self.stopTicker()
        }
        reload()
    }

    func reload() { songs = producer.songs() }

    // MARK: - What's on screen

    var hasTakes: Bool { !(song?.takes.isEmpty ?? true) }
    var isBusy: Bool { busy != nil }
    var canUse: Bool { !isBusy && !recording }
    var canRecord: Bool { song != nil && !isBusy }
    var canShape: Bool { hasTakes && !recording }
    var canMix: Bool { hasTakes && canUse }
    var beatSeconds: Double { song?.beatSeconds ?? 0 }
    var beatLine: String {
        guard let s = song else { return "" }
        return timeString(s.beatSeconds) + (s.beatKey.map { " · sounds like \($0)" } ?? "")
    }
    var recordLabel: String { recording ? "Stop" : hasTakes ? "Record another take" : "Record" }
    var recordHint: String {
        if recording { return "Recording. Sing through to the end, or press Stop." }
        if song == nil { return "Add a beat first." }
        return "Put headphones on, so the beat stays out of your mic. Recording starts with the beat."
    }
    var timeText: String { "\(timeString(position)) / \(timeString(beatSeconds))" }
    var balanceText: String {
        let b = song?.balanceDb ?? 0
        return abs(b) < 0.5 ? "Even" : b > 0 ? "Voice up" : "Beat up"
    }
    var timingMs: Double { (song?.currentTake?.nudge ?? 0) * 1000 }
    var timingText: String {
        let t = timingMs
        return abs(t) < 0.5 ? "As recorded" : "\(Int(abs(t).rounded())) ms \(t > 0 ? "later" : "earlier")"
    }

    // MARK: - Songs

    func open(_ s: QuickSong?) {
        stop()
        song = s
        position = 0
        exported = nil
        plain = false
    }

    func delete(_ s: QuickSong) {
        if song?.id == s.id { open(nil) }
        do { try producer.delete(s) } catch { self.error = "Booth couldn't delete \(s.title): \(error.localizedDescription)" }
        reload()
    }

    func rename(_ s: QuickSong, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var copy = s
        copy.title = t
        try? producer.save(copy)
        if song?.id == s.id { song = copy }
        reload()
    }

    /// Stops listening and recording, keeping a take that is being recorded.
    func stop() {
        if recording { finishTake() }
        wantsMix = false
        remix?.cancel()
        player.stop()
        playing = false
        stopTicker()
    }

    private func save() {
        guard let s = song else { return }
        try? producer.save(s)
        if let i = songs.firstIndex(where: { $0.id == s.id }) { songs[i] = s } else { reload() }
    }

    // MARK: - 1. The beat

    /// A file dropped in or picked. A beat for a song that already has takes starts a new song: they were sung to the old one.
    func useBeat(_ url: URL) {
        guard canUse else { return }
        guard QuickAudio.isAudio(url) else { error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return }
        stop()
        let old = hasTakes ? nil : song
        let producer = self.producer
        work("Getting your beat ready") {
            let made = try await Task.detached { () throws -> QuickSong in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let beat = try QuickAudio.read(url)
                var s = try producer.newSong(beat: beat, beatName: url.lastPathComponent)
                let heard = QuickAudio.hear(beat)
                if let bpm = heard.bpm { s.bpm = (min(200, max(50, bpm)) * 10).rounded() / 10 }
                s.beatKey = heard.key?.longName
                if let o = old { s.sound = o.sound; s.cleanRoom = o.cleanRoom }
                try producer.save(s)
                return s
            }.value
            // The beat was changed before anything was sung: the first song was only a start.
            if let o = old { try? producer.delete(o) }
            self.reload()
            self.open(made)
        }
    }

    func setBpm(_ bpm: Double) {
        guard var s = song, abs(bpm - s.bpm) >= 0.05 else { return }
        s.bpm = min(200, max(50, bpm))
        song = s
        changed()
    }

    // MARK: - 2. Takes

    func toggleRecord() {
        if recording { finishTake(); return }
        guard canRecord, let s = song else { return }
        stop()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: startTake(s)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                Task { @MainActor in
                    if ok { self.startTake(s) } else { self.error = Self.micOff }
                }
            }
        default: error = Self.micOff
        }
    }

    static let micOff = "Booth can't hear your mic. Turn on Booth Studio under Microphone in System Settings › Privacy & Security."

    private func startTake(_ s: QuickSong) {
        let file = producer.nextRecording(s)
        do {
            try recorder.start(beat: producer.beatFile(s), to: file)
        } catch {
            recorder.stop()
            self.error = error.localizedDescription
            return
        }
        recordingFile = file
        position = 0
        exported = nil
        recording = true
        startTicker { [weak self] in self?.recorder.seconds ?? 0 }
    }

    func finishTake() {
        let lag = recorder.lag.seconds ?? 0
        recorder.stop()
        recording = false
        position = 0
        micLevel = 0
        stopTicker()
        guard var s = song, let file = recordingFile else { return }
        recordingFile = nil
        do {
            if (try? WAVFile.read(file).seconds) ?? 0 < 1 {   // pressed twice by mistake
                try? FileManager.default.removeItem(at: file)
                return
            }
            let nudge = UserDefaults.standard.double(forKey: "quickNudgeMs") / 1000
            try producer.addTake(&s, recording: file, lag: lag, nudge: nudge)
            song = s
            save()
        } catch {
            self.error = "Booth couldn't save that take: \(error.localizedDescription)"
        }
    }

    func choose(_ t: QuickTake) {
        guard canUse, var s = song else { return }
        s.chosenTake = t.number
        song = s
        changed()
    }

    /// Milliseconds the voice is moved: more than 0 is later. Bluetooth headphones play late, and the same setup is as late
    /// every time, so new takes start from the last one set.
    func setTiming(_ ms: Double) {
        guard var s = song, let t = s.currentTake, let i = s.takes.firstIndex(of: t), abs(ms - timingMs) >= 0.5 else { return }
        s.takes[i].nudge = ms / 1000
        song = s
        UserDefaults.standard.set(ms, forKey: "quickNudgeMs")
        changed()
    }

    // MARK: - 3. The sound

    func pick(_ preset: QuickSound) {
        guard canShape, var s = song else { return }
        s.sound = preset
        song = s
        plain = false
        changed()
    }

    /// One of the five controls, 0...1.
    func shape(_ change: (inout QuickSound) -> Void) {
        guard var s = song else { return }
        var v = s.sound
        change(&v)
        guard !v.sameSound(as: s.sound) else { return }
        v.name = "Custom"
        s.sound = v
        song = s
        plain = false   // or the change couldn't be heard
        changed()
    }

    func setCleanRoom(_ on: Bool) {
        guard var s = song, s.cleanRoom != on else { return }
        s.cleanRoom = on
        song = s
        changed()
    }

    func setBalance(_ db: Double) {
        guard var s = song, abs(db - s.balanceDb) >= 0.05 else { return }
        s.balanceDb = min(QuickSong.balanceRange, max(-QuickSong.balanceRange, db))
        song = s
        changed()
    }

    /// Something that changes the mix: once the sliders rest, the song is kept and, if the singer is listening, the mix
    /// carries on from the same spot with the change in.
    private func changed() {
        exported = nil
        remix?.cancel()
        remix = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled, !self.recording else { return }
            self.save()
            if self.playing { await self.playMix(carryOn: true) }
        }
    }

    // MARK: - 4. Listen

    func togglePlay() {
        if playing { stop(); position = 0; return }
        guard canMix else { return }
        Task { await playMix(carryOn: false) }
    }

    func compare(plain toPlain: Bool) {
        guard canMix else { return }
        let was = plain
        plain = toPlain
        if !playing || was != toPlain { Task { await playMix(carryOn: playing) } }
    }

    func hear(on s: Speakers) {
        speakers = s
        guard canMix else { return }
        Task { await playMix(carryOn: playing) }
    }

    private func playMix(carryOn: Bool) async {
        guard let s = song else { return }
        wantsMix = true
        let plain = self.plain, speakers = self.speakers, producer = self.producer
        var file: URL?
        await run("Mixing your song") {
            file = try await Task.detached { try producer.listening(s, plain: plain, on: speakers) }.value
        }
        guard wantsMix, song?.id == s.id, let file else { return }
        // Listening goes on while the new mix is made, so carry on from where it is by now.
        let from = carryOn ? player.position : 0
        do { try player.play(file, from: from) } catch { self.error = error.localizedDescription; return }
        playing = true
        startTicker { [weak self] in self?.player.position ?? 0 }
        // The mix to compare with is made while the singer listens, so switching to it doesn't take a wait.
        Task.detached(priority: .utility) { _ = try? producer.mix(s, plain: !plain) }
    }

    // MARK: - 5. Save

    func saveWAV() { save("Saving your song") { p, s in try p.exportWAV(s) } }
    func saveM4A() {
        save("Saving your M4A") { p, s in
            let wav = try p.mix(s)
            let out = try p.newExport(s, "", ext: ".m4a")
            try QuickAudio.writeM4A(from: wav, to: out)
            return out
        }
    }
    func saveStems() { save("Saving your stems") { p, s in try p.exportStems(s) } }

    private func save(_ label: String, _ make: @escaping @Sendable (QuickProducer, QuickSong) throws -> URL) {
        guard canMix, let s = song else { return }
        stop()
        let producer = self.producer
        work(label) {
            let url = try await Task.detached { try make(producer, s) }.value
            if self.song?.id == s.id { self.exported = url }
        }
    }

    func showExport() {
        if let f = exported { NSWorkspace.shared.activateFileViewerSelecting([f]) }
    }

    // MARK: - Helpers

    private func work(_ label: String, _ body: @escaping @MainActor () async throws -> Void) {
        Task { await run(label, body) }
    }

    private func run(_ label: String, _ body: @MainActor () async throws -> Void) async {
        guard busy == nil else { return }
        busy = label
        error = nil
        defer { busy = nil }
        do { try await body() } catch { self.error = error.localizedDescription }
    }

    private func startTicker(_ read: @escaping @MainActor () -> Double) {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.position = read() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }
}
