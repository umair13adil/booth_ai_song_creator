import AVFoundation
import BoothSound
import Foundation

/// Quick Vocal's audio on the Mac: reading beats in any format, recording a take over the beat, playing the mix, and M4A.
enum QuickAudio {
    static let fileTypes = ["wav", "mp3", "m4a", "aac", "aif", "aiff", "flac", "caf"]
    static func isAudio(_ url: URL) -> Bool { fileTypes.contains(url.pathExtension.lowercased()) }

    /// Any audio file AVFoundation understands, at its own rate, as one or two channels.
    static func read(_ url: URL) throws -> AudioBuffer {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            throw QuickError("Booth can't read \(url.lastPathComponent). Drop in an MP3, WAV or M4A.")
        }
        let format = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw QuickError("\(url.lastPathComponent) has no sound in it.")
        }
        try file.read(into: buf)
        guard let data = buf.floatChannelData else { throw QuickError("Booth can't read \(url.lastPathComponent).") }
        let n = Int(buf.frameLength)
        let count = min(2, Int(format.channelCount))
        let channels = (0..<count).map { Array(UnsafeBufferPointer(start: data[$0], count: n)) }
        return AudioBuffer(sampleRate: Int(format.sampleRate.rounded()), channels: channels)
    }

    /// The beat's tempo and key as Booth hears them, each nil when there's no clear one.
    static func hear(_ beat: AudioBuffer) -> (bpm: Double?, key: MusicalKey?) {
        let x = Resampler.convert(beat.mono(), from: beat.sampleRate, to: Int(VocalAnalyzer.rate))
        let analysis = VocalAnalyzer.analyze(samples: x)
        let keys = VocalAnalyzer.keyGuesses(BeatChroma.histogram(x, rate: VocalAnalyzer.rate))
        var key: MusicalKey?
        // No answer is better than a wrong one.
        if keys.count >= 2, keys[0].score > 0.6, keys[0].score - keys[1].score > 0.03 { key = keys[0].key }
        return (analysis.tempos.first?.bpm, key)
    }

    /// An M4A (AAC, 256 kbit/s) of a WAV.
    static func writeM4A(from wav: URL, to out: URL) throws {
        let b = try WAVFile.read(wav)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Double(b.sampleRate),
            AVNumberOfChannelsKey: b.channels.count,
            AVEncoderBitRateKey: 256_000,
        ]
        do {
            let file = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk = 8192
            var at = 0
            while at < b.length {
                let n = min(chunk, b.length - at)
                guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)),
                      let dst = buf.floatChannelData else { throw QuickError("Booth couldn't make the M4A.") }
                for c in 0..<Int(file.processingFormat.channelCount) {
                    let src = b.channels[min(c, b.channels.count - 1)]
                    for i in 0..<n { dst[c][i] = src[at + i] }
                }
                buf.frameLength = AVAudioFrameCount(n)
                try file.write(from: buf)
                at += n
            }
        } catch {
            try? FileManager.default.removeItem(at: out)
            throw error
        }
    }
}

/// Records a take while the beat plays. The take is written as the mic hears it; how late it lands against the beat is
/// measured as it goes (see TakeLag), so the take can be lined up afterwards.
final class QuickRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var written: AVAudioFramePosition = 0
    private var beatRate = 48000.0
    private var stopping = false
    let lag = TakeLag()
    /// The beat played to its end.
    var onBeatEnded: (() -> Void)?
    /// How loud the mic is, 0...1, a few times a second.
    var onLevel: ((Float) -> Void)?

    var seconds: Double { Double(written) / max(1, file?.processingFormat.sampleRate ?? 48000) }

    func start(beat: URL, to out: URL) throws {
        stopping = false
        written = 0
        lag.reset()
        let beatFile = try AVAudioFile(forReading: beat)
        beatRate = beatFile.processingFormat.sampleRate
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw QuickError("Booth can't hear a microphone. Pick one under Input in System Settings › Sound.")
        }
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: inFormat.sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let f = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        file = f
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: beatFile.processingFormat)
        let outputLatency = engine.outputNode.presentationLatency
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buf, when in
            self?.take(buf, when: when, outputLatency: outputLatency)
        }
        engine.prepare()
        try engine.start()
        player.scheduleFile(beatFile, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self, !self.stopping else { return }
            DispatchQueue.main.async { self.onBeatEnded?() }
        }
        player.play()
    }

    private func take(_ buf: AVAudioPCMBuffer, when: AVAudioTime, outputLatency: TimeInterval) {
        guard let f = file, let src = buf.floatChannelData else { return }
        let n = Int(buf.frameLength), chans = Int(buf.format.channelCount)
        // Where the music was, as heard, when this sound came in: the place the player was at, less the time sound
        // takes to reach the ears.
        if let nodeTime = player.lastRenderTime, let at = player.playerTime(forNodeTime: nodeTime) {
            let heard = Double(at.sampleTime) / at.sampleRate - outputLatency
            lag.read(recordedSeconds: Double(written) / buf.format.sampleRate, heardSeconds: heard)
        }
        guard let mono = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: buf.frameLength),
              let dst = mono.floatChannelData else { return }
        var peak: Float = 0
        for i in 0..<n {
            var v: Float = 0
            for c in 0..<chans { v += src[c][i] }
            v /= Float(chans)
            dst[0][i] = v
            peak = max(peak, abs(v))
        }
        mono.frameLength = buf.frameLength
        try? f.write(from: mono)
        written += AVAudioFramePosition(n)
        let level = min(1, peak)
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }

    /// Stops the beat and closes the take.
    func stop() {
        stopping = true
        player.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if engine.attachedNodes.contains(player) { engine.detach(player) }
        file = nil
    }
}

/// Plays a mix, and can carry on from the same spot in another one.
final class QuickPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    var onEnded: (() -> Void)?

    var isPlaying: Bool { player?.isPlaying ?? false }
    var position: Double { player?.currentTime ?? 0 }

    func play(_ url: URL, from seconds: Double = 0) throws {
        player?.stop()
        let p = try AVAudioPlayer(contentsOf: url)
        p.delegate = self
        p.prepareToPlay()
        p.currentTime = min(max(0, seconds), max(0, p.duration - 0.05))
        p.play()
        player = p
    }

    func stop() {
        player?.stop()
        player = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === self.player else { return }
        self.player = nil
        onEnded?()
    }
}
