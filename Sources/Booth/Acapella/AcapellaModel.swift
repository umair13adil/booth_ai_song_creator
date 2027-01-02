import AppKit
import AVFoundation
import BoothSound
import Foundation

enum SongPart: String, CaseIterable {
    case voice = "Vocal", music = "Music", song = "Whole song"
}

/// Set from a worker, read by it: true once the singer pressed Cancel.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func stop() { lock.lock(); value = true; lock.unlock() }
}

/// "Extract a vocal": drop in a finished song and get the singing on its own. It has its own screen, needs no studio, and
/// after one download, which the singer says yes to first, it needs no internet either. A port of the Windows app's
/// AcapellaViewModel.
@MainActor
final class AcapellaModel: ObservableObject {
    static let name = "Extract a vocal"
    /// One for the app, so a song being taken apart carries on while the singer is elsewhere in Booth.
    static let shared = AcapellaModel()

    @Published var split: SplitSong?
    @Published var picture: WavePicture?
    /// A song waiting for the singer's yes to the download.
    @Published var waiting: URL?
    @Published var busy: String?
    @Published var busyDetail: String?
    /// 0 to 100, or below 0 when there's nothing to count yet.
    @Published var percent = -1.0
    @Published var error: String?
    @Published var playing = false
    @Published var position = 0.0
    @Published var saved: URL?
    @Published var hearing: SongPart = .voice

    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private var work: Task<Void, Never>?
    private var flag: StopFlag?

    var title: String { split?.name ?? AcapellaModel.name }
    var isBusy: Bool { busy != nil }
    var hasSplit: Bool { split != nil && !isBusy }
    var asksDownload: Bool { waiting != nil && !isBusy }
    var asksSong: Bool { split == nil && waiting == nil && !isBusy }
    var noVoice: Bool { split.map { !$0.hasVoice } ?? false }
    var seconds: Double { split?.song.seconds ?? 0 }
    var facts: String { split.map { "\(AcapellaModel.time($0.song.seconds)) · 44.1 kHz stereo" } ?? "" }
    var timeText: String { "\(AcapellaModel.time(position)) / \(AcapellaModel.time(seconds))" }
    var percentText: String { percent >= 0 ? String(format: "%.0f%%", percent) : "" }
    var downloadText: String {
        "Booth needs one extra download to hear voices inside a song: \(LocalCatalog.size(VoiceModel.bytes)), once. "
            + "After that this works without internet, and your songs never leave this Mac."
    }

    static func time(_ s: Double) -> String {
        let t = max(0, Int(s.rounded(.down)))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    // MARK: - The song

    /// A file dropped in or picked.
    func use(_ url: URL) {
        guard !isBusy else { return }
        guard QuickAudio.isAudio(url) else { error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return }
        stop()
        error = nil
        if !VoiceModel.isReady { waiting = url; return }
        takeApart(url)
    }

    func notNow() { waiting = nil }

    /// Only after the singer's yes on the screen.
    func download() {
        guard let url = waiting, !isBusy else { return }
        run("Downloading") {
            _ = try await VoiceModel.get { [weak self] text, fraction in
                self?.busyDetail = text
                self?.percent = fraction < 0 ? -1 : fraction * 100
            }
            self.waiting = nil
            self.busy = nil
            self.takeApart(url)
        }
    }

    private func takeApart(_ url: URL) {
        let called = url.deletingPathExtension().lastPathComponent
        let flag = StopFlag()
        self.flag = flag
        run("Taking the vocal out") {
            self.busyDetail = "Getting ready"
            let report: (Double, Double?) -> Void = { [weak self] fraction, left in
                Task { @MainActor in
                    guard let self, !flag.stopped else { return }
                    self.percent = fraction * 100
                    self.busyDetail = AcapellaModel.timeLeft(left)
                }
            }
            let (made, drawn) = try await Task.detached(priority: .userInitiated) { () throws -> (SplitSong, WavePicture) in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let raw = try QuickAudio.read(url)
                let s = try Acapellas.takeApart(called, raw, open: { try VoiceNet(model: VoiceModel.file) },
                                                progress: report, cancelled: { flag.stopped })
                return (s, WavePicture.of(s.song, s.voice))
            }.value
            if flag.stopped { throw CancellationError() }
            self.split = made
            self.picture = drawn
            self.position = 0
            self.saved = nil
            self.hearing = .voice
        }
    }

    static func timeLeft(_ left: Double?) -> String {
        guard let t = left else { return "Listening to the song" }
        if t < 50 { return "Less than a minute left" }
        let m = (t / 60).rounded(.up)
        return m <= 1 ? "About a minute left" : String(format: "About %.0f minutes left", m)
    }

    func cancel() {
        flag?.stop()
        work?.cancel()
    }

    private func run(_ label: String, _ body: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        percent = -1
        busyDetail = nil
        error = nil
        busy = label
        let started = Date()
        work = Task {
            do {
                try await body()
                ActivityCenter.shared.finished(label, seconds: Date().timeIntervalSince(started))
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled && !(self.flag?.stopped ?? false) {
                    self.error = error.localizedDescription
                    ActivityCenter.shared.failed(label, error.localizedDescription, seconds: Date().timeIntervalSince(started))
                }
            }
            if self.busy == label { self.busy = nil }
        }
    }

    // MARK: - Listening

    func togglePlay() {
        if playing { stop(); return }
        listen(from: position >= seconds - 0.2 ? 0 : position)
    }

    /// Switches between the vocal, the music and the song at the same spot.
    func pick(_ p: SongPart) {
        guard hasSplit else { return }
        let at = playing ? (player?.currentTime ?? position) : position
        hearing = p
        if playing { listen(from: at) }
    }

    func seek(_ t: Double) {
        position = max(0, min(seconds, t))
        if playing { listen(from: position) }
    }

    private func listen(from: Double) {
        guard let s = split, hasSplit else { return }
        let file: URL
        switch hearing {
        case .voice: file = s.voiceFile
        case .music: file = s.musicFile
        case .song: file = s.songFile
        }
        ticker?.invalidate()
        player?.stop()
        do {
            let p = try AVAudioPlayer(contentsOf: file)
            p.currentTime = from
            p.play()
            player = p
            position = from
            playing = true
            ticker = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let p = self.player else { return }
                    if p.isPlaying { self.position = min(self.seconds, p.currentTime) } else { self.stop() }
                }
            }
        } catch { self.error = "Booth couldn't play that: \(error.localizedDescription)" }
    }

    /// Leaving the screen stops the sound. A song being worked on carries on: it can take minutes.
    func stop() {
        ticker?.invalidate()
        ticker = nil
        player?.stop()
        player = nil
        playing = false
        if position >= seconds - 0.3 { position = 0 }
    }

    // MARK: - Saving

    func saveVocal() { save("acapella") { $0.voice } }
    func saveM4a() { save("acapella", m4a: true) { $0.voice } }
    func saveMusic() { save("without vocal") { $0.music } }

    private func save(_ what: String, m4a: Bool = false, then: ((URL) -> Void)? = nil, _ part: @escaping (SplitSong) -> AudioBuffer) {
        guard let s = split, hasSplit else { return }
        stop()
        let name = s.name, audio = part(s)
        run("Saving") {
            let file = try await Task.detached(priority: .userInitiated) { try Acapellas.savePart(name, audio, what: what, m4a: m4a) }.value
            self.saved = file
            ActivityCenter.shared.saved(file, what: "Acapella")
            then?(file)
        }
    }

    func showSaved() {
        if let f = saved { NSWorkspace.shared.activateFileViewerSelecting([f]) }
    }

    /// The vocal goes on to "Tune a vocal".
    func tune(_ studio: Studio) {
        guard let s = split, hasSplit else { return }
        stop()
        studio.tuneFile = TuneHandoff(url: s.voiceFile, name: "\(s.name) acapella")
        studio.screen = .tune
    }

    /// The vocal becomes the first take of a new song.
    func build(_ studio: Studio) {
        guard let s = split, hasSplit, studio.busy == nil else { return }
        save("acapella", then: { file in studio.startWithVocal(file, title: s.name) }) { $0.voice }
    }

    func leave() { stop() }
}

/// A vocal that another screen hands to "Tune a vocal".
struct TuneHandoff: Equatable {
    var url: URL
    var name: String
}
