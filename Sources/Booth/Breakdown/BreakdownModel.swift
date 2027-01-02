import AppKit
import AVFoundation
import BoothSound
import Foundation

/// "Break down a track": drop in a finished song, see it the way a DJ hears it, and get a new instrumental shaped like it.
/// It asks no AI anything. Only the last step needs the studio (the band plays in Ardour). A port of the Windows app's
/// BreakdownViewModel.
@MainActor
final class BreakdownModel: ObservableObject {
    @Published var track: TrackProfile?
    /// The track as the singer gave it, copied beside the breakdown, for playing it and its parts. Never part of a new song.
    @Published var audio: URL?
    @Published var layerFiles: [URL] = []
    @Published var busy: String?
    @Published var error: String?
    @Published var position = 0.0
    /// What plays: "track", a part's start bar as "part:N", or a layer's name.
    @Published var playing: String?
    @Published var distance: InspirationDistance = .close { didSet { plan() } }
    @Published var genre: Genre? { didSet { plan() } }
    @Published var length: InspirationLength = .full { didSet { plan() } }
    @Published var newTitle = ""
    @Published private(set) var taken: [String] = []
    @Published private(set) var own: [String] = []

    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private var until = Double.infinity
    private var work: Task<Void, Never>?

    static var folder: URL { Library.root.appendingPathComponent("Track breakdowns", isDirectory: true) }
    func folder(_ name: String) -> URL { BreakdownModel.folder.appendingPathComponent(ProducerPack.fileSafe(name), isDirectory: true) }

    var isBusy: Bool { busy != nil }
    var title: String { track?.name ?? "Break down a track" }
    var facts: String {
        guard let t = track else { return "" }
        return ["\(String(format: "%g", t.bpm)) BPM", t.key.map { "\($0.longName) (\(TrackProfile.camelot($0)))" } ?? "No clear key",
                TrackNotes.time(t.seconds), "\(t.bars) bars"].joined(separator: " · ")
    }
    var styleLine: String {
        guard let s = track?.bestStyle else { return "" }
        return "Sounds most like \(s.genre.title.lowercased()): \(s.why.prefix(1).lowercased() + s.why.dropFirst())."
    }
    var grooveLine: String { track.map { "Groove: \($0.groove.summary)." } ?? "" }
    var notes: [String] { track.map(TrackNotes.lines) ?? [] }
    var shape: String { track.map(TrackNotes.shape) ?? "" }
    var timeText: String { "\(TrackNotes.time(position)) / \(TrackNotes.time(track?.seconds ?? 0))" }
    var pickLabel: String { track?.bestStyle.map { "Let Booth pick (\($0.genre.title))" } ?? "Let Booth pick" }

    private func plan() {
        guard let t = track else { taken = []; own = []; return }
        let p = InspirationPlan.from(t, choice)
        taken = p.taken
        own = p.own
    }

    var choice: InspirationChoice { InspirationChoice(distance: distance, genre: genre, length: length) }

    // MARK: - The track

    /// A file dropped in or picked: Booth reads it and breaks it down.
    func use(_ url: URL) {
        guard !isBusy else { return }
        guard QuickAudio.isAudio(url) else { error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return }
        stop()
        let name = url.deletingPathExtension().lastPathComponent
        let dir = folder(name)
        run("Listening to the track") {
            let (profile, copy) = try await Task.detached(priority: .userInitiated) { () throws -> (TrackProfile, URL) in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let buffer = try QuickAudio.read(url)
                let profile = try TrackAnalyzer.analyze(buffer, name: name, cancelled: { Task.isCancelled })
                let fm = FileManager.default
                let trackDir = dir.appendingPathComponent("Track", isDirectory: true)
                try fm.createDirectory(at: trackDir, withIntermediateDirectories: true)
                let copy = trackDir.appendingPathComponent(url.lastPathComponent)
                if copy.standardizedFileURL != url.standardizedFileURL {
                    if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
                    try fm.copyItem(at: url, to: copy)
                }
                let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
                try e.encode(profile).write(to: dir.appendingPathComponent("breakdown.json"), options: .atomic)
                return (profile, copy)
            }.value
            self.track = profile
            self.audio = copy
            self.layerFiles = []
            self.genre = nil
            self.newTitle = ""
            self.plan()
        }
    }

    func splitLayers() {
        guard let t = track, let a = audio, layerFiles.isEmpty else { return }
        stop()
        let dir = folder(t.name).appendingPathComponent("Layers", isDirectory: true)
        run("Splitting the drums, bass and music") {
            let files = try await Task.detached(priority: .userInitiated) { () throws -> [URL] in
                let stems = try StemSplitter.split(try QuickAudio.read(a), cancelled: { Task.isCancelled })
                return try StemSplitter.save(stems, to: dir, trackName: t.name)
            }.value
            self.layerFiles = files
            if let first = files.first { ActivityCenter.shared.saved(first, what: "Layers") }
        }
    }

    func showLayers() {
        guard let f = layerFiles.first else { return }
        NSWorkspace.shared.activateFileViewerSelecting([f])
    }

    func makeInstrumental(_ studio: Studio) {
        guard let t = track, !isBusy else { return }
        stop()
        studio.startFromTrack(t, choice: choice, title: newTitle)
    }

    private func run(_ label: String, _ body: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        busy = label
        error = nil
        work = Task {
            do { try await body() } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
            self.busy = nil
        }
    }

    // MARK: - Listening

    func togglePlayTrack() {
        if playing == "track" || playing?.hasPrefix("part:") == true { stop(); return }
        if let a = audio { play(a, from: 0, until: .infinity, what: "track") }
    }

    func togglePart(_ s: TrackSection) {
        let id = "part:\(s.startBar)"
        if playing == id { stop(); return }
        if let a = audio { play(a, from: s.startSeconds, until: s.startSeconds + s.seconds, what: id) }
    }

    func toggleLayer(_ i: Int) {
        let name = StemSplitter.names[i]
        if playing == name { stop(); return }
        guard i < layerFiles.count else { return }
        let from = position > 0 && position < (track?.seconds ?? 0) - 1 ? position : 0
        play(layerFiles[i], from: from, until: .infinity, what: name)
    }

    private func play(_ url: URL, from: Double, until: Double, what: String) {
        stop()
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.currentTime = from
            p.play()
            player = p
            self.until = until
            position = from
            playing = what
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let p = self.player else { return }
                    self.position = p.currentTime
                    if !p.isPlaying || p.currentTime >= self.until { self.stop() }
                }
            }
        } catch { self.error = "Booth couldn't play that: \(error.localizedDescription)" }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        player?.stop()
        player = nil
        playing = nil
        until = .infinity
    }

    func leave() {
        stop()
        work?.cancel()
    }
}
