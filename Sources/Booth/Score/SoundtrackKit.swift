import BoothSound
import Foundation

/// The soundtrack kit: everything a film editor, game developer, audiobook producer or composer needs to put the score
/// in their project or take it further, in one ZIP. Mastered cues at 48 kHz (44.1 kHz for a book), seamless loops with
/// loop points for games, stems and MIDI for every cue, the themes as MIDI, an Excel-ready cue sheet and a music brief.
/// A port of SoundtrackKit.cs. One part of one cue is played at a time and kept on disk until the ZIP is written,
/// so a long score never has more than one cue's mix and one part in memory.
enum SoundtrackKit {
    /// Film and games work at 48 kHz; music for books and albums at 44.1 kHz.
    static func rate(for m: StoryMedium) -> Int { m == .book ? 44100 : 48000 }

    /// A cue as audio: the mastered mix, and, for a loop, where it loops.
    struct CueAudio {
        var mix: AudioBuffer
        var loopSamples: Int
    }

    /// The length of one pass of a loop at `rate`, in samples: it ends exactly on its last bar.
    static func loopLength(_ cue: ScoreCue, rate: Int) -> Int {
        let a = cue.arrangement
        return Int((Double(a.totalBars) * a.barSeconds * Double(rate)).rounded())
    }

    /// One cue, mastered. A loop is cut at its last bar and the ringing that runs past it is laid over its start, so the
    /// file plays round with no gap and no click; it is mastered as two passes in a row, so the mastering is the same
    /// at the end as at the start. `stem` is handed every part on its own (at `rate`, wrapped for a loop) as it is made.
    static func render(_ cue: ScoreCue, rate: Int, stem: ((ComposerPart, AudioBuffer) throws -> Void)? = nil,
                       cancelled: @escaping @Sendable () -> Bool = { false }) throws -> CueAudio {
        let c = cue.composition
        let notes = c.notes()
        let length = cue.loop ? loopLength(cue, rate: rate) : 0
        var mix: AudioBuffer?
        for part in ComposerPart.allCases where c.plays(part) {
            let r = try SketchSynth.render(c, notes: notes, withTune: true, stemRooms: true, keepStems: true, only: [part], mixToo: false, cancelled: cancelled)
            guard let s0 = r.stems[part] else { continue }
            var s = s0.sampleRate == rate ? s0 : Resampler.to(s0, rate: rate)
            if cue.loop { s = wrap(s, length) }
            if mix == nil { mix = AudioBuffer.silence(sampleRate: rate, channels: 2, length: s.length) }
            SketchSynth.add(s, into: &mix!)
            try stem?(part, s)
            if cancelled() { throw RenderCancelled() }
        }
        guard let m = mix else { throw RenderCancelled() }
        let safe = SketchSynth.safe(m)
        if !cue.loop { return CueAudio(mix: Mastering.process(safe, style: c.master), loopSamples: 0) }
        let twice = AudioBuffer(sampleRate: rate, channels: safe.channels.map { $0 + $0 })
        let mastered = Mastering.process(twice, style: c.master)
        return CueAudio(mix: AudioBuffer(sampleRate: rate, channels: mastered.channels.map { Array($0[length...]) }), loopSamples: length)
    }

    /// The first `length` samples, with everything after them added back in from the start.
    static func wrap(_ b: AudioBuffer, _ length: Int) -> AudioBuffer {
        guard length > 0 else { return b }
        var out = AudioBuffer.silence(sampleRate: b.sampleRate, channels: b.channels.count, length: length)
        for ch in b.channels.indices {
            b.channels[ch].withUnsafeBufferPointer { src in
                out.channels[ch].withUnsafeMutableBufferPointer { dst in
                    for i in 0..<src.count { dst[i % length] += src[i] }
                }
            }
        }
        return out
    }

    /// Writes a WAV with a sampler chunk that marks the whole file as one forward loop. FMOD, Wwise and samplers read
    /// it; Unity, Unreal and Godot loop the file when the clip is set to loop.
    static func writeLoop(_ url: URL, _ b: AudioBuffer, loopEnd: Int, bits: Int = 24) throws {
        try WAVFile.write(url, b, bits: bits)
        var smpl = [UInt8](repeating: 0, count: 8 + 36 + 24)
        func put(_ v: UInt32, _ at: Int) { for i in 0..<4 { smpl[at + i] = UInt8((v >> (8 * UInt32(i))) & 0xff) } }
        smpl[0...3] = [0x73, 0x6d, 0x70, 0x6c]                                  // "smpl"
        put(36 + 24, 4)
        put(UInt32(1_000_000_000.0 / Double(b.sampleRate)), 8 + 8)           // sample period, ns
        put(60, 8 + 12)                                                      // unity note
        put(1, 8 + 28)                                                       // one loop
        put(0, 8 + 36 + 8)                                                   // start
        put(UInt32(max(0, loopEnd - 1)), 8 + 36 + 12)                        // end (inclusive)
        let f = try FileHandle(forUpdating: url)
        defer { try? f.close() }
        let end = try f.seekToEnd()
        try f.write(contentsOf: Data(smpl))
        let riff = UInt32(end + UInt64(smpl.count) - 8)
        try f.seek(toOffset: 4)
        try f.write(contentsOf: Data([UInt8(riff & 0xff), UInt8((riff >> 8) & 0xff), UInt8((riff >> 16) & 0xff), UInt8(riff >> 24)]))
    }

    /// The loop's last sample (exclusive) as written in a file's sampler chunk, or nil when it has none.
    static func loopEnd(_ url: URL) -> Int? {
        guard let d = try? [UInt8](Data(contentsOf: url)) else { return nil }
        func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 }
        var o = 12
        while o + 8 <= d.count {
            let id = String(decoding: d[o..<(o + 4)], as: UTF8.self)
            let size = u32(o + 4)
            if id == "smpl" && size >= 60 && o + 8 + 52 <= d.count { return u32(o + 8 + 36 + 12) + 1 }
            o += 8 + size + (size & 1)
        }
        return nil
    }

    static func time(_ seconds: Double) -> String {
        let m = Int(seconds / 60), s = Int((seconds.truncatingRemainder(dividingBy: 60)).rounded())
        return String(format: "%d:%02d", m, min(59, s))
    }

    static func fileSafe(_ s: String) -> String {
        let bad = Set("/\\:*?\"<>|")
        var clean = String(s.filter { !bad.contains($0) && !$0.isNewline }).trimmingCharacters(in: .whitespaces)
        while clean.hasSuffix(".") { clean.removeLast() }
        if clean.isEmpty { return "Untitled" }
        return clean.count > 80 ? String(clean.prefix(80)).trimmingCharacters(in: .whitespaces) : clean
    }

    /// The file name of a cue's mastered audio.
    static func audioName(_ c: ScoreCue, order: Int) -> String {
        fileSafe(String(format: "%02d ", order) + "\(c.number) \(c.fullTitle)") + (c.loop ? " (loop).wav" : ".wav")
    }

    private static func csv(_ s: String) -> String {
        s.contains(",") || s.contains("\"") || s.contains("\n") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    struct Written { var file: String; var lufs: Double; var loop: Int }

    /// The cue sheet, one row per cue, ready to open in Excel or Google Sheets.
    static func cueSheet(_ s: Soundtrack, audio: [String: Written] = [:]) -> String {
        let rate = rate(for: s.medium)
        var out = ["Order", "Cue", "Title", "Plays under", "Kind", "Layer", "Mood", "Intensity", "Key", "Tempo (BPM)", "Bars", "Length", "Seconds",
                   "Loop", "Loop start (sample)", "Loop end (sample)", "Theme", "Theme instrument", "Style", "Loudness (LUFS)", "Audio file", "Why"]
            .joined(separator: ",") + "\n"
        for (i, c) in s.cues.enumerated() {
            let a = c.arrangement
            let info = audio[c.id]
            let written = info?.loop ?? 0
            let loopEnd = c.loop ? (written > 0 ? written : loopLength(c, rate: rate)) : 0
            let row = [
                "\(i + 1)", c.number, c.title, c.scene, c.kind.rawValue, c.layer == .full ? "" : c.layer.title,
                c.mood.title, String(format: "%.2f", c.intensity), a.key.longName, "\(c.composition.bpm)",
                "\(a.totalBars)", time(c.seconds), String(format: "%.1f", c.seconds),
                c.loop ? "Yes" : "No", c.loop ? "0" : "", c.loop ? "\(loopEnd)" : "", c.theme,
                MoodSound.themeInstrument(c.mood), c.composition.genre.title, info.map { String(format: "%.1f", $0.lufs) } ?? "",
                info?.file ?? audioName(c, order: i + 1), c.why.joined(separator: " "),
            ]
            out += row.map(csv).joined(separator: ",") + "\n"
        }
        return out
    }

    private static func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

    /// The music brief: what the score is, its themes, where each plays, and how to put it in a project.
    static func brief(_ s: Soundtrack) -> String {
        var sb = ""
        func line(_ t: String = "") { sb += t + "\n" }
        let head = "\(s.title): soundtrack kit from Booth Vocal Studio"
        line(head); line(String(repeating: "=", count: min(76, head.count))); line()
        line("Written for:  \(s.medium.title)\(s.source.isEmpty ? "" : " (\(s.source), \(s.sourceKind))")")
        line("Cues:         \(s.cues.count), about \(time(s.seconds)) of music\(s.medium == .game ? " (counting each level once)" : "")")
        line("Home key:     \(s.homeKey.longName)")
        line("Main feeling: \(s.main.title)")
        line("Sound:        \(s.palette == .auto ? (s.southAsian ? "South Asian (Booth picked it: the story is set there)" : "Cinematic (Booth picked it)") : s.palette.title)")
        line()
        line("Themes"); line()
        for t in s.themes {
            var seen: [String] = []
            for c in s.cues where (c.theme == t.name || c.theme == "\(t.name)'s theme") && !seen.contains(c.number) { seen.append(c.number) }
            line("  \(pad(t.name, 16)) \(t.name == "Main theme" ? "the story itself: main title, end credits and every scene without a lead character" : "plays when \(t.name) leads a scene")")
            if !seen.isEmpty { line("  \(pad("", 16)) cues \(seen.joined(separator: ", "))") }
        }
        line("  Themes/Themes.mid has each one on its own track, in the home key.")
        line()
        line("Cues"); line()
        for c in s.cues {
            line("  \(pad(c.number, 5)) \(c.fullTitle)")
            line("        \(c.scene) · \(c.mood.title) · \(c.composition.genre.title), \(c.composition.bpm) BPM, \(c.arrangement.key.longName) · \(time(c.seconds))\(c.loop ? " · loops" : "")")
            for w in c.why { line("        \(w)") }
        }
        line()
        line("Putting it in your project"); line()
        switch s.medium {
        case .film:
            line("  Drop the files in Score/ on the timeline at the scene each one is named for. Cues start soft and")
            line("  end on a held chord, so they can be trimmed or faded at a cut. Stems and MIDI/ has every part of")
            line("  every cue as its own WAV and MIDI, so a re-recording mixer can duck the drums under dialogue or a")
            line("  composer can replace Booth's instruments with an orchestra.")
        case .book:
            line("  Score/ is the soundtrack album, one track per chapter, in reading order. For an audiobook, lay each")
            line("  track under its chapter about 12 dB below the narration, or use the stems to keep only the keys and strings.")
        case .game:
            line("  Loops/ holds every level's music as seamless loops. Each file ends exactly on its last bar and the")
            line("  ringing is folded back into its start, so it plays round with no gap. Loop points are in the file")
            line("  (FMOD, Wwise and samplers read them); in Unity, Unreal or Godot set the clip or stream to loop.")
            line()
            line("  Explore and Intense layers of a level share tempo, key, chords and length. Start both together and")
            line("  fade between them as the action changes (vertical layering). In FMOD or Wwise put them on two")
            line("  tracks of one event with a parameter on their volumes.")
            line("  Victory and Game Over are short stings to play once over a fade of the loop.")
        }
        line()
        line("About the sound"); line()
        line("  Booth wrote every note from your text; no recordings of other music are used. The audio is played on")
        line("  Booth's built-in instruments. For the final mix, put your own instruments or sample libraries on the MIDI,")
        line("  or open a cue in Booth's composer and take it to the studio to play it with Ardour.")
        line("  Score.json opens the whole score in Booth again.")
        return sb
    }

    /// The themes, one MIDI track each, two bars of the motif and two bars of its answer, in the home key.
    static func themesMidi(_ s: Soundtrack) -> Data {
        var sections: [Section] = []
        var tracks: [MidiTrack] = []
        let voices = [40, 71, 42]   // violin, clarinet, cello for the characters
        for (i, t) in s.themes.enumerated() {
            let start = i * 4
            sections.append(Section(name: t.name, startBar: start + 1, bars: 4, kind: .verse))
            let tonic = Leitmotif.tonic(t, s.homeKey, low: 60, high: 79)
            let notes = Leitmotif.notes(t, s.homeKey, tonic: tonic, startBeats: Double(start) * 4, velocity: 88)
                + Leitmotif.notes(t, s.homeKey, tonic: tonic, startBeats: Double(start) * 4 + 8, velocity: 82, transpose: 1)
            tracks.append(MidiTrack(name: t.name, channel: i, program: i == 0 ? MoodSound.themeProgram(s.main) : voices[(i - 1) % voices.count], notes: notes))
        }
        var a = Arrangement.for(.ballad, key: s.homeKey, bpm: 80)
        a.sections = sections
        return MidiFile.write("\(s.title) themes", a, tracks)
    }

    /// The MIDI tracks of a cue: the composer's parts, with the theme named and voiced for its instrument.
    static func tracks(_ c: ScoreCue) -> [MidiTrack] {
        ProducerPack.tracks(c.composition).map { t in
            guard t.name == "Guide tune" else { return t }
            var t = t
            t.name = "Theme (\(c.theme), \(MoodSound.themeInstrument(c.mood)))"
            t.program = MoodSound.themeProgram(c.mood)
            return t
        }
    }

    /// About how big the kit will be, in bytes: 24-bit stereo audio barely shrinks in a ZIP, and stems are most of it.
    static func estimateBytes(_ s: Soundtrack, stems: Bool) -> Int {
        let rate = Double(rate(for: s.medium))
        var total = 0.0
        for c in s.cues {
            let parts = stems ? ComposerPart.allCases.filter { c.composition.plays($0) }.count : 0
            total += (c.seconds + (c.loop ? 0 : 2.5)) * rate * 2 * 3 * Double(1 + parts)
        }
        return Int(total)
    }

    /// Writes the kit as `<title> soundtrack kit.zip` in `folder` and returns it. `progress` gets a line per step and
    /// the fraction done. Without `stems`, each cue's folder holds its MIDI, sheet and composition only.
    static func write(_ s: Soundtrack, to folder: URL, stems withStems: Bool = true,
                      progress: @escaping @Sendable (String, Double) -> Void = { _, _ in },
                      cancelled: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        let title = fileSafe(s.title.isEmpty ? "My story" : s.title)
        let rate = rate(for: s.medium)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let work = fm.temporaryDirectory.appendingPathComponent("booth-score-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let root = title + " soundtrack kit"
        let mixes = s.medium == .game ? "Loops" : "Score"
        var files: [(name: String, file: URL)] = []
        var audio: [String: Written] = [:]
        var n = 0
        func temp(_ ext: String) -> URL { n += 1; return work.appendingPathComponent("\(n).\(ext)") }

        for (i, c) in s.cues.enumerated() {
            if cancelled() { throw RenderCancelled() }
            progress("Playing \(c.number) \(c.fullTitle)", Double(i) / Double(s.cues.count) * 0.92)
            // Every part on its own, kept on disk in 32-bit until the mix is known, so the stems get one gain.
            var raw: [(ComposerPart, URL)] = []
            var sum: AudioBuffer?
            var onStem: ((ComposerPart, AudioBuffer) throws -> Void)?
            if withStems {
                onStem = { part, st in
                    let f = temp("raw.wav")
                    try WAVFile.write(f, st, bits: 32)
                    raw.append((part, f))
                    if sum == nil { sum = AudioBuffer.silence(sampleRate: rate, channels: 2, length: st.length) }
                    SketchSynth.add(st, into: &sum!)
                }
            }
            let r = try render(c, rate: rate, stem: onStem, cancelled: cancelled)
            let name = audioName(c, order: i + 1)
            let mixFile = temp("wav")
            if c.loop { try writeLoop(mixFile, r.mix, loopEnd: r.loopSamples) } else { try WAVFile.write(mixFile, r.mix, bits: 24) }
            files.append(("\(root)/\(mixes)/\(name)", mixFile))
            audio[c.id] = Written(file: "\(mixes)/\(name)", lufs: Loudness.integrated(r.mix), loop: r.loopSamples)

            let cueFolder = "\(root)/Stems and MIDI/\(fileSafe("\(c.number) \(c.fullTitle)"))"
            // One gain for every stem, so they keep their balance and add up to the mix without clipping.
            let peak = max(1e-6, sum?.peak() ?? 1)
            let gain: Float = peak > 0.7 ? 0.7 / peak : 1
            sum = nil
            for (k, (part, f)) in raw.enumerated() {
                var st = try WAVFile.read(f)
                st.gain(gain)
                let stemName = String(format: "%02d ", k + 1) + (part == .melody ? "Theme" : part.title) + ".wav"
                let out = temp("wav")
                if c.loop { try writeLoop(out, st, loopEnd: r.loopSamples) } else { try WAVFile.write(out, st, bits: 24) }
                try? fm.removeItem(at: f)
                files.append(("\(cueFolder)/Stems/\(stemName)", out))
            }
            let a = c.arrangement
            let tracks = self.tracks(c)
            let all = temp("mid")
            try MidiFile.write(c.fullTitle, a, tracks).write(to: all)
            files.append(("\(cueFolder)/MIDI/All parts.mid", all))
            for t in tracks {
                let f = temp("mid")
                try MidiFile.write(t.name, a, [t]).write(to: f)
                files.append(("\(cueFolder)/MIDI/\(fileSafe(t.name)).mid", f))
            }
            let sheet = temp("txt")
            try ProducerPack.sheet(c.composition).write(to: sheet, atomically: true, encoding: .utf8)
            files.append(("\(cueFolder)/Song sheet.txt", sheet))
            let comp = temp("json")
            try c.composition.json().write(to: comp)
            files.append(("\(cueFolder)/Composition.json", comp))
        }

        progress("Writing the cue sheet and brief", 0.95)
        let themes = temp("mid")
        try themesMidi(s).write(to: themes)
        files.append(("\(root)/Themes/Themes.mid", themes))
        // A byte-order mark, so Excel reads names with accents and Urdu correctly.
        let sheet = temp("csv")
        try (Data([0xEF, 0xBB, 0xBF]) + Data(cueSheet(s, audio: audio).utf8)).write(to: sheet)
        files.append(("\(root)/Cue sheet.csv", sheet))
        let readMe = temp("txt")
        try brief(s).write(to: readMe, atomically: true, encoding: .utf8)
        files.append(("\(root)/Read me first.txt", readMe))
        let json = temp("json")
        try s.json().write(to: json)
        files.append(("\(root)/Score.json", json))

        let zip = folder.appendingPathComponent(title + " soundtrack kit.zip")
        try StoredZip.write(zip, files: files)
        progress("Done", 1)
        return zip
    }
}
