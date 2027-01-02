import BoothSound
import CryptoKit
import Foundation

/// A song taken apart into its voice and everything else, and the files to listen to. Together the two are the song again.
struct SplitSong {
    var name: String
    var song: AudioBuffer
    var voice: AudioBuffer
    var music: AudioBuffer
    var songFile: URL
    var voiceFile: URL
    var musicFile: URL

    /// Quieter than this against the song (-40 dB), what came out isn't singing.
    var hasVoice: Bool { SplitSong.loud(voice) > SplitSong.loud(song) * 0.01 }
    static func loud(_ b: AudioBuffer) -> Double {
        var sum = 0.0
        for c in b.channels { for v in c { sum += Double(v) * Double(v) } }
        return (sum / Double(max(1, b.length))).squareRoot()
    }
}

/// "Extract a vocal": the singing on its own, from a finished song. The song itself is never changed. A port of the Windows
/// app's Producer.Acapella.
enum Acapellas {
    /// Beside the songs, one folder per song.
    static var root: URL { Library.root.appendingPathComponent("Acapellas", isDirectory: true) }
    static func folder(_ name: String, in root: URL = Acapellas.root) -> URL { root.appendingPathComponent(ProducerPack.fileSafe(name), isDirectory: true) }

    /// Takes the song apart. It can take minutes, so what comes out is kept: the same song again is there at once.
    /// `open` is called only when the model has to run.
    static func takeApart(_ name: String, _ raw: AudioBuffer, in root: URL = Acapellas.root, open: () throws -> VoiceHearing,
                          progress: ((Double, Double?) -> Void)? = nil, cancelled: () -> Bool = { false }) throws -> SplitSong {
        try VoiceExtractor.check(raw)
        let song = VoiceExtractor.prepare(raw)
        let listen = folder(name, in: root).appendingPathComponent("Listen", isDirectory: true)
        try FileManager.default.createDirectory(at: listen, withIntermediateDirectories: true)
        let key = hash(song)
        func file(_ part: String) -> URL { listen.appendingPathComponent("\(part) \(key).wav") }
        var voice: AudioBuffer?
        if FileManager.default.fileExists(atPath: file("voice").path), let v = try? WAVFile.read(file("voice")),
           v.length == song.length, v.channels.count == 2 {
            voice = v
        }
        if voice == nil {
            let net = try open()
            let v = try VoiceExtractor.extract(song, net: net, progress: progress, cancelled: cancelled)
            // 32-bit, because a voice or a band alone can be louder than the song they came from.
            try WAVFile.write(file("voice"), v, bits: 32)
            voice = v
        }
        let music = VoiceExtractor.without(song, voice!)
        if !FileManager.default.fileExists(atPath: file("song").path) { try WAVFile.write(file("song"), song, bits: 32) }
        if !FileManager.default.fileExists(atPath: file("music").path) { try WAVFile.write(file("music"), music, bits: 32) }
        return SplitSong(name: name, song: song, voice: voice!, music: music, songFile: file("song"), voiceFile: file("voice"), musicFile: file("music"))
    }

    /// The same sound always gets the same key.
    static func hash(_ b: AudioBuffer) -> String {
        var h = SHA256()
        for c in b.channels { c.withUnsafeBytes { h.update(bufferPointer: $0) } }
        return h.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// Saves one part as a 24-bit WAV, or as an M4A. Earlier ones stay.
    static func savePart(_ name: String, _ part: AudioBuffer, what: String, m4a: Bool = false, in root: URL = Acapellas.root) throws -> URL {
        let dir = folder(name, in: root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = ProducerPack.fileSafe(name), ext = m4a ? "m4a" : "wav"
        var out = dir.appendingPathComponent("\(base) \(what).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: out.path) { out = dir.appendingPathComponent("\(base) \(what) \(n).\(ext)"); n += 1 }
        // Turned down only if it would clip.
        var audio = part
        if part.peak() > 0.999 { audio.normalizePeak(-0.1) }
        if !m4a { try WAVFile.write(out, audio, bits: 24); return out }
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent("booth-part-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: plain) }
        try WAVFile.write(plain, audio, bits: 24)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = ["-f", "m4af", "-d", "aac", "-b", "256000", plain.path, out.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: out.path) else {
            try? FileManager.default.removeItem(at: out)
            throw QuickError("Booth couldn't make the M4A. The WAV still works.")
        }
        return out
    }
}

/// How loud the song and the voice in it are, moment by moment, 0 to 1.
struct WavePicture: Equatable {
    var song: [Float]
    var voice: [Float]
    var seconds: Double

    static func of(_ song: AudioBuffer, _ voice: AudioBuffer, parts: Int = 1200) -> WavePicture {
        func peaks(_ b: AudioBuffer) -> [Float] {
            var y = [Float](repeating: 0, count: parts)
            guard b.length > 0 else { return y }
            for i in 0..<parts {
                let from = b.length * i / parts, to = b.length * (i + 1) / parts
                for c in b.channels { for k in from..<to { y[i] = max(y[i], abs(c[k])) } }
            }
            return y
        }
        let s = peaks(song), v = peaks(voice)
        let top = max(1e-6, max(s.max() ?? 0, v.max() ?? 0))
        return WavePicture(song: s.map { $0 / top }, voice: v.map { $0 / top }, seconds: song.seconds)
    }
}
