import BoothSound
import Foundation

/// Everything a producer needs to take a composed song further in their own DAW, in one ZIP: the mastered instrumental,
/// the same with the guide tune, a stem for every part, MIDI for every part (one file with all of them too), a song
/// sheet Booth can read back in, and a page that explains it all. A port of the Windows app's ProducerPack.cs.
///
/// One part is played at a time and kept on disk until the ZIP is written, so a long song never has more than the mix
/// and one part in memory.
enum ProducerPack {
    /// The General MIDI instrument closest to each of Booth's keys sounds.
    static func midiProgram(_ t: KeysTone) -> Int {
        switch t {
        case .electricPiano: return 4
        case .pluck: return 25
        case .organ: return 17
        case .synth: return 81
        case .harmonium: return 20
        case .tumbi: return 105
        case .piano: return 0
        }
    }

    /// The MIDI tracks of a composition, in the order a producer expects them.
    static func tracks(_ c: Composition, notes given: [ComposerPart: [NoteEvent]]? = nil) -> [MidiTrack] {
        let notes = given ?? c.notes()
        let keys = SketchSynth.tone(for: c.genre.keysSound)
        let eight = c.kit == .eightOhEight && [.trap, .hipHop, .rnb, .reggaeton].contains(c.genre)
        var t = [
            MidiTrack(name: "Drums", channel: 9, program: 0, notes: notes[.drums] ?? []),
            MidiTrack(name: eight ? "808 bass" : "Bass", channel: 1, program: eight ? 38 : 33, notes: notes[.bass] ?? []),
            MidiTrack(name: "Keys (\(c.genre.keysSound))", channel: 0, program: midiProgram(keys), notes: notes[.keys] ?? []),
        ]
        if c.strings { t.append(MidiTrack(name: "Strings", channel: 2, program: 48, notes: notes[.strings] ?? [])) }
        if c.guideTune { t.append(MidiTrack(name: "Guide tune", channel: 3, program: 53, notes: notes[.melody] ?? [])) }
        return t
    }

    private static func time(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    /// A song sheet in the form Booth's "From a song sheet" reads, so the song can come back into Booth or go to an AI.
    static func sheet(_ c: Composition) -> String {
        let a = c.arrangement()
        let chords = a.chordPerBar
        var s = (c.title.isEmpty ? "My song" : c.title) + "\n\nTrack Specs\n\n"
        s += "* Key: \(MusicalKey.names[a.key.root]) \(a.key.minor ? "Minor" : "Major")\n"
        s += "* Tempo: \(c.bpm) BPM (\(c.genre.title))\n"
        s += "* Time Signature: 4/4\n"
        if let g = c.groove {
            func beats(_ b: [Double]) -> String {
                b.map { $0 == $0.rounded(.down) ? "Beat \(Int($0))" : "the \"and\" of Beat \(Int($0))" }.joined(separator: " & ")
            }
            let back = g.backbeat == .snare ? "Snare" : g.backbeat == .rim ? "Rimshot" : "Snare/Rimshot"
            s += "* Rhythm Feel: Kick on \(beats(g.kicks)); \(back) on \(beats(g.backbeats))\(g.ghost16 ? "; \(g.percussion ?? "shaker") ghost notes on 16ths" : "").\n"
        }
        s += "\nSong Structure\n"
        for sec in a.sections {
            s += "[\(sec.name) — \(sec.bars) Bars]\n"
            let row = (sec.startBar..<sec.endBar).filter { $0 - 1 < chords.count }.map { chords[$0 - 1].name(in: a.key) }
            for i in stride(from: 0, to: row.count, by: 4) {
                s += "| " + row[i..<min(i + 4, row.count)].joined(separator: " | ") + " |\n"
            }
            if let d = sec.cues?.drumsFromBar { s += "Bring in the drums on bar \(d). Bring in the bass on bar \(sec.cues?.bassFromBar ?? d).\n" }
            if let drop = sec.cues?.dropOutBeat { s += "The band stops on beat \(Int(drop)) of bar \(sec.bars).\n" }
            if sec.cues?.sustainEnd == true { s += "Ending on a sustained chord.\n" }
        }
        return s
    }

    /// The page a producer reads first.
    static func readMe(_ c: Composition) -> String {
        let a = c.arrangement()
        let bar = 240 / a.exactBPM
        let chords = a.chordPerBar
        let title = c.title.isEmpty ? "My song" : c.title
        var s = "\(title): producer pack from Booth Vocal Studio\n"
        s += String(repeating: "=", count: min(72, title.count + 38)) + "\n\n"
        s += "Key:        \(a.key.longName)\n"
        s += "Tempo:      \(c.bpm) BPM, 4/4\n"
        s += "Length:     \(a.totalBars) bars, \(time(Double(a.totalBars) * bar))\n"
        s += "Style:      \(c.genre.title)\(c.templateTitle.isEmpty ? "" : " (from the \"\(c.templateTitle)\" template)")\n"
        s += "Groove:     \(c.groove?.summary ?? c.drums.rawValue), \(c.kit.name) kit\n"
        s += "Mastering:  \(Mastering.title(c.master)) on the full mixes only. Stems and MIDI are untouched.\n\n"
        s += "Structure (bar numbers from 1, times from 0:00)\n\n"
        for sec in a.sections {
            let row = (sec.startBar..<sec.endBar).filter { $0 - 1 < chords.count }.map { chords[$0 - 1].name(in: a.key) }.joined(separator: " ")
            let name = sec.name.padding(toLength: 14, withPad: " ", startingAt: 0)
            let from = String(repeating: " ", count: max(0, 3 - "\(sec.startBar)".count)) + "\(sec.startBar)"
            let to = "\(sec.endBar - 1)".padding(toLength: 3, withPad: " ", startingAt: 0)
            s += "  \(name) bars \(from)-\(to)  \(time(Double(sec.startBar - 1) * bar))  \(row)\n"
        }
        s += "\nWhat's in here\n\n"
        s += "  Instrumental (mastered).wav   the band, mastered, no guide tune. 44.1 kHz, 24-bit.\n"
        if c.guideTune { s += "  With guide tune (mastered).wav  the same with the guide tune on top, to hear the melody idea.\n" }
        s += "  Stems/                        one WAV per part, at its level in the mix, all starting at 0:00.\n"
        s += "                                Add them up and you get the unmastered mix. Room reverb is printed in.\n"
        s += "  MIDI/All parts.mid            every part on its own track, with tempo, key and section markers.\n"
        s += "  MIDI/<part>.mid               the same parts one file each. Drums use General MIDI notes on channel 10.\n"
        s += "  Song sheet.txt                key, tempo and chords per bar. Booth's \"From a song sheet\" reads it back.\n\n"
        s += "Notes for the producer\n\n"
        s += "  The sounds are Booth's built-in sketch instruments. The MIDI is the real arrangement: put your own\n"
        s += "  instruments on it and keep, change or replace anything.\n"
        if c.guideTune { s += "  The guide tune is a melody idea Booth wrote for the singer to learn and change. The singer's own melody wins.\n" }
        s += "  Booth plays every song in 4/4 and on a steady tempo, so the grid lines up from bar 1.\n"
        return s
    }

    static func fileSafe(_ s: String) -> String {
        let bad = Set("/\\:*?\"<>|")
        let clean = String(s.filter { !bad.contains($0) && !$0.isNewline }).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "My song" : clean
    }

    /// Writes the pack as `<title> producer pack.zip` in `folder` and returns it. `progress` gets a line per step.
    static func write(_ c: Composition, to folder: URL, progress: @escaping @Sendable (String) -> Void = { _ in },
                      cancelled: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        let title = fileSafe(c.title.isEmpty ? "My song" : c.title)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let work = fm.temporaryDirectory.appendingPathComponent("booth-pack-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let a = c.arrangement()
        let notes = c.notes(a)
        let root = title + " producer pack"
        var files: [(name: String, file: URL)] = []

        // Every part on its own, with its share of the room, kept on disk as it is made.
        progress("Playing the band")
        var plain: AudioBuffer?
        var stemFiles: [(ComposerPart, URL)] = []
        var melody: URL?
        for part in ComposerPart.allCases where c.plays(part) {
            let r = try SketchSynth.render(c, notes: notes, stemRooms: true, keepStems: true, only: [part], mixToo: false, cancelled: cancelled)
            guard let stem = r.stems[part] else { continue }
            let file = work.appendingPathComponent("\(part.rawValue).raw.wav")
            try WAVFile.write(file, stem, bits: 32)
            stemFiles.append((part, file))
            if part == .melody { melody = file; continue }
            if plain == nil { plain = AudioBuffer.silence(sampleRate: stem.sampleRate, channels: 2, length: stem.length) }
            SketchSynth.add(stem, into: &plain!)
        }
        guard var mix = plain else { throw RenderCancelled() }

        progress("Mastering")
        let instrumental = work.appendingPathComponent("Instrumental (mastered).wav")
        try WAVFile.write(instrumental, Mastering.process(mix, style: c.master), bits: 24)
        files.append(("\(root)/Instrumental (mastered).wav", instrumental))
        if let m = melody {
            SketchSynth.add(try WAVFile.read(m), into: &mix)
            let withTune = work.appendingPathComponent("With guide tune (mastered).wav")
            try WAVFile.write(withTune, Mastering.process(mix, style: c.master), bits: 24)
            files.append(("\(root)/With guide tune (mastered).wav", withTune))
        }
        // One gain for every stem, so they keep their balance and add up to the mix without clipping.
        let peak = max(1e-6, mix.peak())
        let gain: Float = peak > 0.7 ? 0.7 / peak : 1
        mix = AudioBuffer(sampleRate: SketchSynth.rate, channels: [])
        if cancelled() { throw RenderCancelled() }

        progress("Writing the stems")
        for (i, (part, raw)) in stemFiles.enumerated() {
            var stem = try WAVFile.read(raw)
            stem.gain(gain)
            let name = String(format: "%02d %@.wav", i + 1, part.title)
            let file = work.appendingPathComponent(name)
            try WAVFile.write(file, stem, bits: 24)
            try? fm.removeItem(at: raw)
            files.append(("\(root)/Stems/\(name)", file))
        }

        progress("Writing the MIDI")
        let tracks = self.tracks(c, notes: notes)
        let all = work.appendingPathComponent("All parts.mid")
        try MidiFile.write(title, a, tracks).write(to: all)
        files.append(("\(root)/MIDI/All parts.mid", all))
        for t in tracks {
            let f = work.appendingPathComponent(fileSafe(t.name) + ".mid")
            try MidiFile.write(t.name, a, [t]).write(to: f)
            files.append(("\(root)/MIDI/\(fileSafe(t.name)).mid", f))
        }
        let sheetFile = work.appendingPathComponent("Song sheet.txt")
        try sheet(c).write(to: sheetFile, atomically: true, encoding: .utf8)
        let readFile = work.appendingPathComponent("Read me first.txt")
        try readMe(c).write(to: readFile, atomically: true, encoding: .utf8)
        files.append(("\(root)/Song sheet.txt", sheetFile))
        files.append(("\(root)/Read me first.txt", readFile))

        let zip = folder.appendingPathComponent(title + " producer pack.zip")
        try StoredZip.write(zip, files: files)
        progress("Done")
        return zip
    }
}
