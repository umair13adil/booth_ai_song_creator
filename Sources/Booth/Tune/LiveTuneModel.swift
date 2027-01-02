import AVFoundation
import BoothSound
import BoothTune
import Foundation

/// The live tuner: the singer picks a sound and a key, and hears themselves tuned in their headphones while they sing.
/// A take can be kept, as they heard it and as they sang it. The same as the Windows app's LiveVoiceViewModel.
@MainActor
final class LiveTuneModel: ObservableObject {
    @Published private(set) var settings: LiveSettings
    @Published var running = false
    @Published var recording = false
    @Published var level = 0.0
    @Published var error: String?
    @Published var sungNote = ""
    @Published var heardNote = ""
    @Published var delayText = ""
    @Published var delayHint = ""
    @Published var recordedTime = "0:00"
    /// The last take: as the singer heard it, and as they sang it.
    @Published var heardFile: URL?
    @Published var sungFile: URL?
    @Published var playing: URL?
    @Published var root: Int
    @Published var scale: String

    private let audio = LiveTuneAudio()
    private var clock: Timer?
    private var player: AVAudioPlayer?
    private var takeL: [Float] = [], takeR: [Float] = [], takeSung: [Float] = []
    private var quiet = 0.0
    /// Longest take kept in memory before it's saved, in seconds.
    static let longestTake = 10.0 * 60

    init() {
        let d = UserDefaults.standard
        let sound = LiveSound.find(d.string(forKey: "liveSound"))
        var s = LiveSettings(sound: sound)
        if d.object(forKey: "liveAmount") != nil { s.amount = min(max(d.double(forKey: "liveAmount"), 0), 1) }
        if d.object(forKey: "liveTune") != nil { s.tune = min(max(d.double(forKey: "liveTune"), 0), 1) }
        if d.object(forKey: "liveSpace") != nil { s.space = min(max(d.double(forKey: "liveSpace"), 0), 2) }
        root = ((d.integer(forKey: "liveRoot") % 12) + 12) % 12
        scale = VoiceScale.all.first { $0.name == d.string(forKey: "liveScale") }?.name ?? VoiceScale.all[0].name
        settings = s
        settings = inKey(s)
        audio.volume = d.object(forKey: "liveVolume") == nil ? 0.9 : Float(d.double(forKey: "liveVolume"))
    }

    private func inKey(_ s: LiveSettings) -> LiveSettings {
        let v = VoiceScale.all.first { $0.name == scale } ?? VoiceScale.all[0]
        var t = s
        t.key = TuneKey(root: root, minor: v.isMinor)
        t.notes = v.from(root)
        return t
    }

    private func set(_ s: LiveSettings) {
        settings = s
        audio.use(s)
        let d = UserDefaults.standard
        d.set(s.sound.name, forKey: "liveSound"); d.set(s.amount, forKey: "liveAmount"); d.set(s.tune, forKey: "liveTune"); d.set(s.space, forKey: "liveSpace")
        d.set(root, forKey: "liveRoot"); d.set(scale, forKey: "liveScale")
    }

    func pick(_ sound: LiveSound) { set(inKey(LiveSettings(sound: sound))) }
    /// "My own voice" has nothing to go towards.
    var canAmount: Bool { settings.sound != LiveSound.voices[0] }
    var canSpace: Bool { settings.sound.echo > 0 || settings.sound.room > 0 }
    var amount: Double { get { settings.amount * 100 } set { var s = settings; s.amount = newValue / 100; set(s) } }
    var tune: Double { get { settings.tune * 100 } set { var s = settings; s.tune = newValue / 100; set(s) } }
    var tuneText: String { settings.tune <= 0.01 ? "Off" : settings.tune < 0.5 ? "Gentle" : settings.tune < 0.9 ? "Tight" : "Hard" }
    var space: Double { get { settings.space * 100 } set { var s = settings; s.space = newValue / 100; set(s) } }
    var volume: Double {
        get { Double(audio.volume) * 100 }
        set { audio.volume = Float(newValue / 100); UserDefaults.standard.set(newValue / 100, forKey: "liveVolume"); objectWillChange.send() }
    }
    /// Tuning to every one of the twelve notes can land on a wrong one.
    var needsKey: Bool { settings.tune > 0.01 && scale == VoiceScale.all[VoiceScale.all.count - 1].name }
    func setRoot(_ r: Int) { root = r; set(inKey(settings)) }
    func setScale(_ name: String) { scale = name; set(inKey(settings)) }

    // MARK: - Singing

    func toggle() { running ? stop() : start() }

    func start() {
        error = nil
        stopPlaying()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in Task { @MainActor [weak self] in if ok { self?.start() } else { self?.error = Self.micBlocked } } }
            return
        default:
            error = Self.micBlocked
            return
        }
        do { try audio.start(settings) } catch {
            self.error = error.localizedDescription
            return
        }
        running = true
        delayText = "Measuring the delay"
        delayHint = ""
        quiet = 0
        clock?.invalidate()
        let c = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(c, forMode: .common)
        clock = c
    }

    static let micBlocked = "Booth isn't allowed to use the microphone. Turn it on in System Settings › Privacy & Security › Microphone."

    /// Also when the singer leaves the screen.
    func stop() {
        endTake()
        clock?.invalidate()
        clock = nil
        audio.stop()
        running = false
        level = 0
        sungNote = ""; heardNote = ""
    }

    private func tick() {
        let peak = Double(audio.takePeak())
        level = max(min(1, peak * 1.4), level * 0.8)
        quiet = peak < 0.002 ? quiet + 0.05 : 0
        sungNote = Self.name(audio.sung)
        heardNote = Self.name(audio.heard)
        if recording {
            audio.drainTake(&takeL, &takeR, &takeSung)
            let secs = Double(takeL.count) / Double(audio.rate)
            recordedTime = timeString(secs)
            if secs >= Self.longestTake { endTake() }
        }
        if quiet > 3 && error == nil { delayHint = "Booth can't hear the microphone. Check it's picked under System Settings › Sound › Input." }
        let d = audio.delayMs
        delayText = String(format: "%.0f ms behind you", d)
        if quiet <= 3 {
            delayHint = d < 15 ? "Close enough that it feels like your own voice."
                : d < 30 ? "You may notice it on fast lines."
                : "You'll hear yourself late. Headphones with a cable, or an audio interface, are usually much faster than Bluetooth."
        }
    }

    static func name(_ midi: Double) -> String { midi.isNaN ? "" : SungNote.name(Int(midi.rounded())) }

    // MARK: - Takes

    func record() {
        if recording { endTake(); return }
        if !running { start() }
        guard running else { return }
        var a: [Float] = [], b: [Float] = [], c: [Float] = []
        audio.drainTake(&a, &b, &c)   // nothing from before the press
        takeL = []; takeR = []; takeSung = []
        takeL.reserveCapacity(audio.rate * 60)
        recordedTime = "0:00"
        audio.isRecording = true
        recording = true
    }

    private func endTake() {
        guard recording else { return }
        audio.isRecording = false
        audio.drainTake(&takeL, &takeR, &takeSung)
        recording = false
        guard takeL.count > audio.rate / 2 else { return }
        let rate = audio.rate, l = takeL, r = takeR, s = takeSung, sound = settings.sound.name
        takeL = []; takeR = []; takeSung = []
        do {
            let dir = Library.root.appendingPathComponent("Tuned vocals").appendingPathComponent("Live")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd HHmmss"
            let base = "Live \(sound) \(stamp.string(from: Date()))"
            let heard = dir.appendingPathComponent("\(base).wav"), sung = dir.appendingPathComponent("\(base) as sung.wav")
            try WAVFile.write(heard, AudioBuffer(sampleRate: rate, channels: [l, r]), bits: 24)
            try WAVFile.write(sung, AudioBuffer(sampleRate: rate, channels: [s]), bits: 24)
            heardFile = heard
            sungFile = sung
            ActivityCenter.shared.saved(heard, what: "Live tuned take")
        } catch { self.error = "Booth couldn't save the take: \(error.localizedDescription)" }
    }

    func play(_ url: URL?) {
        if playing == url { stopPlaying(); return }
        guard let url else { return }
        if running { stop() }
        do {
            player?.stop()
            let p = try AVAudioPlayer(contentsOf: url)
            p.play()
            player = p
            playing = url
        } catch { self.error = "Booth couldn't play the take: \(error.localizedDescription)" }
    }

    func stopPlaying() { player?.stop(); player = nil; playing = nil }
}
