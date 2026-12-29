import Foundation

public struct QuickError: Error, CustomStringConvertible, LocalizedError {
    public let description: String
    public init(_ s: String) { description = s }
    public var errorDescription: String? { description }
}

/// Makes everything Quick Vocal needs from files in the song's folder: lined-up takes, the vocal with its sound, the
/// mastered mix, the mix as heard on a phone, and exports. Everything it makes is named after what it depends on, so
/// nothing is made twice and nothing old is used by mistake. One piece of work at a time.
public final class QuickProducer: @unchecked Sendable {
    public let root: URL
    private let work = NSLock()
    private let fm = FileManager.default
    /// Goes up when the same settings start to sound different, so mixes made before are not used again.
    static let revision = 1

    public init(root: URL) { self.root = root }

    public func folder(_ s: QuickSong) -> URL { root.appendingPathComponent(s.folderName, isDirectory: true) }
    public func beatFile(_ s: QuickSong) -> URL { folder(s).appendingPathComponent("Beat.wav") }
    func boothFolder(_ s: QuickSong) -> URL { folder(s).appendingPathComponent("Booth", isDirectory: true) }

    // MARK: - Songs

    /// A new song around a beat that has been read already. The beat is kept in the song's folder at full quality.
    public func newSong(beat: AudioBuffer, beatName: String, title: String? = nil) throws -> QuickSong {
        if beat.seconds < 2 { throw QuickError("That file is too short to sing over.") }
        if beat.peak() < 0.001 { throw QuickError("That file is silent. Pick another beat.") }
        let name = title ?? QuickSong.title(fromFile: beatName)
        var song = QuickSong(title: name, folderName: uniqueFolder(for: name), beatName: beatName, beatSeconds: beat.seconds)
        var b = beat
        if b.channels.count > 2 { b = AudioBuffer(sampleRate: b.sampleRate, channels: Array(b.channels.prefix(2))) }
        if b.sampleRate < 44100 { b = Resampler.to(b, rate: 48000) }
        try WAVFile.write(beatFile(song), b, bits: 24)
        song.beatSeconds = b.seconds
        try save(song)
        return song
    }

    func uniqueFolder(for title: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -"))
        var base = String(String.UnicodeScalarView(title.unicodeScalars.filter { allowed.contains($0) })).trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Quick song" }
        var name = base, n = 2
        while fm.fileExists(atPath: root.appendingPathComponent(name).path) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    public func save(_ s: QuickSong) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try fm.createDirectory(at: folder(s), withIntermediateDirectories: true)
        try enc.encode(s).write(to: folder(s).appendingPathComponent("quick.json"), options: .atomic)
    }

    /// Every quick song in the library, newest first. Studio songs in the same folder are left out.
    public func songs() -> [QuickSong] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { d in
            guard let data = try? Data(contentsOf: d.appendingPathComponent("quick.json")),
                  var s = try? dec.decode(QuickSong.self, from: data) else { return nil }
            s.folderName = d.lastPathComponent
            return s
        }.sorted { $0.created > $1.created }
    }

    /// Moves the song's folder to the Trash where there is one, or removes it.
    public func delete(_ s: QuickSong) throws {
        #if os(macOS)
        try fm.trashItem(at: folder(s), resultingItemURL: nil)
        #else
        try fm.removeItem(at: folder(s))
        #endif
    }

    // MARK: - Takes

    /// Where the next take is recorded.
    public func nextRecording(_ s: QuickSong) -> URL {
        let n = (s.takes.map(\.number).max() ?? 0) + 1
        return folder(s).appendingPathComponent("Takes/Recorded/Take \(n).wav")
    }

    /// Adds a recording as a take and picks it. `lag` is how late it was against the beat, `nudge` the singer's own correction.
    @discardableResult
    public func addTake(_ s: inout QuickSong, recording: URL, lag: Double, nudge: Double) throws -> QuickTake {
        let seconds = try WAVFile.read(recording).seconds
        let n = (s.takes.map(\.number).max() ?? 0) + 1
        let t = QuickTake(number: n, recording: recording.lastPathComponent, seconds: seconds, lag: lag, nudge: nudge)
        s.takes.append(t)
        s.chosenTake = n
        try save(s)
        return t
    }

    /// The take moved to start with the beat. Made again only when the nudge changes.
    func linedUp(_ s: QuickSong, _ t: QuickTake) throws -> URL {
        let raw = folder(s).appendingPathComponent("Takes/Recorded").appendingPathComponent(t.recording)
        guard fm.fileExists(atPath: raw.path) else {
            throw QuickError("Booth can't find this take's recording. Pick another take or record it again.")
        }
        let ms = Int((t.nudge * 1000).rounded())
        let out = folder(s).appendingPathComponent("Takes/Take \(t.number) at \(ms) ms.wav")
        if fm.fileExists(atPath: out.path) { return out }
        try WAVFile.write(out, TakeLag.align(try WAVFile.read(raw), late: t.lag - t.nudge), bits: 24)
        tidy(out.deletingLastPathComponent(), keep: [out], prefix: "Take \(t.number) at ")
        return out
    }

    // MARK: - The mix

    func hash(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }

    func soundKey(_ s: QuickSong, plain: Bool) -> String {
        guard let t = s.currentTake else { return "none" }
        return "\(Self.revision)|\(t.number)|\(t.nudge)|\(t.lag)|\(s.sound.key)|\(s.cleanRoom)|\(String(format: "%.2f", s.bpm))|\(String(format: "%.2f", s.balanceDb))|\(s.masterStyle)|\(plain)"
    }

    func check(_ s: QuickSong) throws {
        guard s.currentTake != nil else { throw QuickError("Record a take first.") }
        guard fm.fileExists(atPath: beatFile(s).path) else { throw QuickError("Booth can't find this song's beat. Start a new song with it.") }
    }

    func options(_ s: QuickSong, effects: Bool = true) -> VocalChain.Options {
        VocalChain.Options(bpm: s.bpm, levelDb: 0, rumbleFilter: true, normalize: true, effects: effects, denoise: s.cleanRoom)
    }

    /// The voice with its sound.
    func shapedVocal(_ s: QuickSong) throws -> URL {
        let t = s.currentTake!
        let out = boothFolder(s).appendingPathComponent("Vocal/vocal \(hash("\(Self.revision)|\(t.number)|\(t.nudge)|\(s.sound.key)|\(s.cleanRoom)|\(s.bpm)")).wav")
        if fm.fileExists(atPath: out.path) { return out }
        let take = try WAVFile.read(try linedUp(s, t))
        try WAVFile.write(out, VocalChain.process(take, sound: s.sound, options: options(s)), bits: 32)
        tidy(out.deletingLastPathComponent(), keep: [out])
        return out
    }

    /// The voice without its sound, as loud as with it, or the louder one would seem better.
    func plainVocal(_ s: QuickSong, shaped: URL) throws -> AudioBuffer {
        let take = try WAVFile.read(try linedUp(s, s.currentTake!))
        var plain = VocalChain.process(take, sound: s.sound, options: options(s, effects: false))
        let want = Loudness.integrated(try WAVFile.read(shaped)), have = Loudness.integrated(plain)
        if want > Loudness.silence && have > Loudness.silence { plain.gain(dbToGain(max(-24, min(24, want - have)))) }
        return plain
    }

    /// The beat and the voice, equally long, at their levels in the mix: added up, they are the mix.
    func parts(_ s: QuickSong, vocal: AudioBuffer, beatDb: Double) throws -> (beat: AudioBuffer, vocal: AudioBuffer) {
        var beat = try WAVFile.read(beatFile(s))
        let rate = beat.sampleRate >= 44100 ? beat.sampleRate : 48000
        beat = Resampler.to(beat, rate: rate)
        let v = Resampler.to(vocal, rate: rate)
        let length = max(beat.length, lastSound(v))
        return (place(beat, length: length, gain: dbToGain(beatDb), rate: rate), place(v, length: length, gain: 1, rate: rate))
    }

    func place(_ b: AudioBuffer, length: Int, gain: Float, rate: Int) -> AudioBuffer {
        var out = AudioBuffer.silence(sampleRate: rate, channels: 2, length: length)
        for c in 0..<2 {
            let from = b.channels[min(c, b.channels.count - 1)]
            for i in 0..<min(from.count, length) { out.channels[c][i] = from[i] * gain }
        }
        return out
    }

    /// Where the sound stops being audible (-60 dB): takes end with the mic still open.
    func lastSound(_ b: AudioBuffer) -> Int {
        var last = 0
        for c in b.channels { if let i = c.lastIndex(where: { abs($0) > 0.001 }) { last = max(last, i + 1) } }
        return last
    }

    /// Beat and voice mixed and mastered to streaming loudness (-14 LUFS, peaks at -1 dB at most). What the singer hears
    /// in the mix check, and the saved song is the same file. `plain` is the voice as it was sung, to compare.
    public func mix(_ s: QuickSong, plain: Bool = false) throws -> URL {
        try check(s)
        work.lock(); defer { work.unlock() }
        let out = boothFolder(s).appendingPathComponent("Quick/\(plain ? "plain" : "mix") \(hash(soundKey(s, plain: plain))).wav")
        if fm.fileExists(atPath: out.path) { return out }
        let shaped = try shapedVocal(s)
        let vocal = plain ? try plainVocal(s, shaped: shaped) : try WAVFile.read(shaped)
        let (beat, voice) = try parts(s, vocal: vocal, beatDb: s.beatLevelDb)
        var sum = beat
        for c in 0..<2 { for i in 0..<sum.length { sum.channels[c][i] += voice.channels[c][i] } }
        var master = Mastering.process(sum, style: s.masterStyle)
        StreamingMaster.process(&master)
        try WAVFile.write(out, master, bits: 24)
        // The song's other mix (with or without the sound) stays when it is of the song as it is now.
        let other = boothFolder(s).appendingPathComponent("Quick/\(plain ? "mix" : "plain") \(hash(soundKey(s, plain: !plain))).wav")
        tidy(out.deletingLastPathComponent(), keep: [out, other], prefix: plain ? "plain " : "mix ")
        return out
    }

    /// The mix as it comes across on `speakers`, for listening only.
    public func listening(_ s: QuickSong, plain: Bool, on speakers: Speakers) throws -> URL {
        let m = try mix(s, plain: plain)
        if speakers == .full { return m }
        work.lock(); defer { work.unlock() }
        let out = boothFolder(s).appendingPathComponent("Listen/\(speakers.rawValue) \(m.deletingPathExtension().lastPathComponent).wav")
        if fm.fileExists(atPath: out.path) { return out }
        try WAVFile.write(out, SpeakerCheck.process(try WAVFile.read(m), on: speakers), bits: 24)
        tidy(out.deletingLastPathComponent(), keep: [out], prefix: "\(speakers.rawValue) ")
        return out
    }

    // MARK: - Saving

    /// A file in the song's Exports folder that isn't there yet: earlier exports stay.
    public func newExport(_ s: QuickSong, _ what: String, ext: String) throws -> URL {
        let dir = folder(s).appendingPathComponent("Exports", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = fileName(s.title) + what
        var out = dir.appendingPathComponent(name + ext), n = 2
        while fm.fileExists(atPath: out.path) { out = dir.appendingPathComponent("\(name) \(n)\(ext)"); n += 1 }
        return out
    }

    func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let t = String(String.UnicodeScalarView(title.unicodeScalars.filter { !bad.contains($0) })).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Song" : t
    }

    /// Saves the mastered song as a WAV.
    public func exportWAV(_ s: QuickSong) throws -> URL {
        let m = try mix(s)
        let out = try newExport(s, "", ext: ".wav")
        try fm.copyItem(at: m, to: out)
        return out
    }

    /// Saves the parts for any music program: the beat, the voice with its sound and the voice as recorded, in a ZIP.
    /// All three start at the same moment, so they line up when they're dropped in at the start.
    public func exportStems(_ s: QuickSong) throws -> URL {
        try check(s)
        let shaped: URL
        let take: AudioBuffer
        do {
            work.lock(); defer { work.unlock() }
            shaped = try shapedVocal(s)
            take = try WAVFile.read(try linedUp(s, s.currentTake!))
        }
        var (beat, vocal) = try parts(s, vocal: try WAVFile.read(shaped), beatDb: s.beatLevelDb)
        var dry = try parts(s, vocal: take, beatDb: 0).vocal
        // The beat can be turned up past full scale. Turned down together, the parts keep their balance.
        let peak = max(beat.peak(), vocal.peak())
        if peak > 1 { beat.gain(0.99 / peak); vocal.gain(0.99 / peak) }
        if dry.peak() > 1 { dry.gain(0.99 / dry.peak()) }
        let out = try newExport(s, " stems", ext: ".zip")
        let name = fileName(s.title)
        let tmp = boothFolder(s).appendingPathComponent("Quick/stem.wav")
        var entries: [(name: String, data: Data)] = []
        for (part, audio) in [("beat", beat), ("vocal", vocal), ("vocal dry", dry)] {
            try WAVFile.write(tmp, audio, bits: 24)
            entries.append(("\(name) - \(part).wav", try Data(contentsOf: tmp)))
        }
        try? fm.removeItem(at: tmp)
        var note = "\(s.title)\n\nTempo: \(String(format: "%.2f", s.bpm).replacingOccurrences(of: ".00", with: "")) BPM\n"
        if let k = s.beatKey { note += "Key: probably \(k)\n" }
        note += "\nAll files start together: put each one on its own track, at the very start.\n\n"
        note += "beat: your beat, at its level in the mix\nvocal: your voice with the sound you picked\nvocal dry: your voice as recorded, with nothing on it\n"
        entries.append(("Read me.txt", Data(note.utf8)))
        try StoredZip.write(out, entries: entries)
        return out
    }

    /// Every slider move makes files as long as the song: only the ones in use are kept.
    func tidy(_ dir: URL, keep: [URL], prefix: String? = nil) {
        let stay = Set(keep.map { $0.standardizedFileURL.path })
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where !stay.contains(f.standardizedFileURL.path) {
            if let p = prefix, !f.lastPathComponent.hasPrefix(p) { continue }
            try? fm.removeItem(at: f)
        }
    }
}
