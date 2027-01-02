import BoothSound
import Foundation

/// Saves a performance: a WAV of exactly what was heard, and a MIDI file with a track per instrument to open in
/// Logic, GarageBand or any DAW and play with real orchestral libraries.
public enum OrchestraExport {
    public static func saveWav(_ url: URL, _ notes: [PlayedNote], bpm: Int, sampleRate: Int = 48000, palette: OrchestraPalette = .hybrid, bits: Int = 24) throws {
        try saveWav(url, OrchestraBand.renderOffline(notes, bpm: bpm, sampleRate: sampleRate, palette: palette), bits: bits)
    }

    public static func saveWav(_ url: URL, _ render: OfflineRender, bits: Int = 24) throws {
        try WAVFile.write(url, AudioBuffer(sampleRate: render.sampleRate, channels: [render.left, render.right]), bits: bits)
    }

    /// A Standard MIDI File (type 1, 480 ticks a beat): a tempo track, then one track per instrument that played.
    public static func midi(title: String, _ notes: [PlayedNote], brief: OrchestraBrief) -> Data {
        let tpq = 480
        var tracks: [[UInt8]] = []
        // Tempo, 4/4, and the title.
        var t0: [UInt8] = []
        t0.append(contentsOf: meta(0x03, Array(title.utf8)))
        let mpq = 60_000_000 / max(brief.bpm, 30)
        t0.append(contentsOf: meta(0x51, [UInt8(mpq >> 16 & 0xFF), UInt8(mpq >> 8 & 0xFF), UInt8(mpq & 0xFF)]))
        t0.append(contentsOf: meta(0x58, [4, 2, 24, 8]))
        // Key signature: sharps or flats of the key, and major or minor.
        let sf = UInt8(bitPattern: Int8(keySharps(brief.key)))
        t0.append(contentsOf: meta(0x59, [sf, brief.key.minor ? 1 : 0]))
        t0.append(contentsOf: meta(0x2F, []))
        tracks.append(t0)

        let groups = Dictionary(grouping: notes, by: \.instrument)
        for i in Instrument.allCases {
            guard let list = groups[i], !list.isEmpty else { continue }
            // Channel 10 (9) is drums; the others skip it.
            let ch = i.isDrums ? 9 : (i.rawValue < 9 ? i.rawValue : min(15, i.rawValue + 1))
            var events: [(tick: Int, order: Int, bytes: [UInt8])] = []
            for n in list {
                let on = ((n.bar - 1) * 16 + n.step) * tpq / 4
                let off = on + max(tpq / 4, n.steps * tpq / 4)
                events.append((on, 1, [UInt8(0x90 | ch), UInt8(min(max(n.midi, 0), 127)), UInt8(min(max(n.velocity, 1), 127))]))
                events.append((off, 0, [UInt8(0x80 | ch), UInt8(min(max(n.midi, 0), 127)), 0]))
            }
            events.sort { ($0.tick, $0.order) < ($1.tick, $1.order) }
            let name = brief.palette.title(i)
            var tr: [UInt8] = meta(0x03, Array(name.utf8))
            if !i.isDrums {
                tr.append(0)
                tr.append(UInt8(0xC0 | ch))
                tr.append(UInt8(brief.palette.program(i)))
            }
            var last = 0
            for e in events {
                tr.append(contentsOf: varLen(e.tick - last))
                tr.append(contentsOf: e.bytes)
                last = e.tick
            }
            tr.append(contentsOf: meta(0x2F, []))
            tracks.append(tr)
        }

        var out: [UInt8] = Array("MThd".utf8)
        out.append(contentsOf: be32(6))
        out.append(contentsOf: be16(1))
        out.append(contentsOf: be16(tracks.count))
        out.append(contentsOf: be16(tpq))
        for t in tracks {
            out.append(contentsOf: Array("MTrk".utf8))
            out.append(contentsOf: be32(t.count))
            out.append(contentsOf: t)
        }
        return Data(out)
    }

    public static func saveMidi(_ url: URL, title: String, _ notes: [PlayedNote], brief: OrchestraBrief) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try midi(title: title, notes, brief: brief).write(to: url, options: .atomic)
    }

    /// A meta event at delta time 0.
    static func meta(_ type: UInt8, _ data: [UInt8]) -> [UInt8] {
        var m: [UInt8] = [0, 0xFF, type]
        m.append(contentsOf: varLen(data.count))
        m.append(contentsOf: data)
        return m
    }

    static func keySharps(_ key: OrchestraKey) -> Int {
        // The major key whose signature this key shares (a minor key's relative major is 3 semitones up).
        let major = key.minor ? (key.root + 3) % 12 : key.root
        let sharps = [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5]
        return sharps[major]
    }

    static func varLen(_ v: Int) -> [UInt8] {
        var value = max(0, v)
        var bytes: [UInt8] = [UInt8(value & 0x7F)]
        value >>= 7
        while value > 0 {
            bytes.insert(UInt8(value & 0x7F) | 0x80, at: 0)
            value >>= 7
        }
        return bytes
    }

    static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    /// The notes of one plan section as the band played it, moved to start at bar 1, at most `maxSeconds` long:
    /// the part of a performance that goes into a short. Empty when that section wasn't played.
    public static func section(_ notes: [PlayedNote], barMap: [Int: Int], plan: ScorePlan, section: Int, maxSeconds: Double = 60) -> [PlayedNote] {
        let first = plan.startBar(section)
        let last = first + plan.sections[section].bars - 1
        let bars = barMap.filter { $0.value >= first && $0.value <= last }.map(\.key).sorted()
        guard let b0 = bars.first else { return [] }
        // The first unbroken run of performance bars that played this section.
        var run = [b0]
        for b in bars.dropFirst() { if b == run[run.count - 1] + 1 { run.append(b) } else { break } }
        let most = max(1, Int(maxSeconds / plan.brief.barSeconds))
        run = Array(run.prefix(most))
        let from = run[0], to = run[run.count - 1]
        return notes.filter { $0.bar >= from && $0.bar <= to }.map { var n = $0; n.bar -= from - 1; return n }
    }
}
