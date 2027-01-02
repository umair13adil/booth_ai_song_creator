import Foundation

/// One track of a MIDI file: its name, the General MIDI channel and instrument, and its notes.
struct MidiTrack {
    var name: String
    var channel: Int
    var program: Int
    var notes: [NoteEvent]
}

/// Writes standard MIDI files (type 1, 480 ticks a beat) that every DAW opens: Logic, GarageBand, Ableton, FL Studio,
/// Cubase, Pro Tools, Reaper, Studio One. The first track holds the tempo, 4/4, the key and a marker at each section.
/// A port of the Windows app's MidiFile.cs.
enum MidiFile {
    static let ticks = 480

    static func write(_ title: String, _ a: Arrangement, _ tracks: [MidiTrack]) -> Data {
        var d = Data()
        let count = tracks.count + 1
        chunk(&d, "MThd", [0, 1, UInt8(count >> 8 & 0xff), UInt8(count & 0xff), UInt8(ticks >> 8), UInt8(ticks & 0xff)])
        chunk(&d, "MTrk", conductor(title, a))
        for t in tracks { chunk(&d, "MTrk", track(t)) }
        return d
    }

    private static func conductor(_ title: String, _ a: Arrangement) -> [UInt8] {
        var e: [(Int, [UInt8])] = [
            (0, meta(0x03, Array(title.utf8))),
            (0, meta(0x51, tempo(a.exactBPM))),
            (0, meta(0x58, [4, 2, 24, 8])),
            (0, meta(0x59, keySignature(a.key))),
        ]
        for s in a.sections { e.append(((s.startBar - 1) * 4 * ticks, meta(0x06, Array(s.name.utf8)))) }
        return events(e, end: a.totalBars * 4 * ticks)
    }

    private static func track(_ t: MidiTrack) -> [UInt8] {
        let ch = UInt8(t.channel & 0x0f)
        var e: [(Int, [UInt8])] = [(0, meta(0x03, Array(t.name.utf8)))]
        if ch != 9 { e.append((0, [0xC0 | ch, UInt8(max(0, min(127, t.program)))])) }
        var end = 0
        for n in t.notes {
            let on = Int((n.startBeats * Double(ticks)).rounded())
            let off = on + max(1, Int((n.length * Double(ticks)).rounded()))
            let key = UInt8(max(0, min(127, n.note)))
            e.append((on, [0x90 | ch, key, UInt8(max(1, min(127, n.velocity)))]))
            e.append((off, [0x80 | ch, key, 0]))
            end = max(end, off)
        }
        return events(e, end: end)
    }

    /// Events in time order; at the same tick, notes stop before new ones start, so repeated notes aren't cut short.
    private static func events(_ events: [(Int, [UInt8])], end: Int) -> [UInt8] {
        func order(_ d: [UInt8]) -> Int { d[0] == 0xFF ? 0 : d[0] & 0xF0 == 0x80 ? 1 : d[0] & 0xF0 == 0xC0 ? 2 : 3 }
        let sorted = events.enumerated().sorted { x, y in
            (x.element.0, order(x.element.1), x.offset) < (y.element.0, order(y.element.1), y.offset)
        }
        var out: [UInt8] = []
        var now = 0
        for (_, ev) in sorted {
            varLen(&out, ev.0 - now)
            out += ev.1
            now = ev.0
        }
        varLen(&out, max(0, end - now))
        out += [0xFF, 0x2F, 0x00]
        return out
    }

    private static func meta(_ type: UInt8, _ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0xFF, type]
        varLen(&out, data.count)
        return out + data
    }

    private static func tempo(_ bpm: Double) -> [UInt8] {
        let us = Int((60_000_000 / bpm).rounded())
        return [UInt8(us >> 16 & 0xff), UInt8(us >> 8 & 0xff), UInt8(us & 0xff)]
    }

    /// Sharps (positive) or flats (negative) of the key, and minor or not, the way MIDI wants them.
    static func keySignature(_ key: MusicalKey) -> [UInt8] {
        let major = key.minor ? (key.root + 3) % 12 : key.root
        let fifths = [0, 7, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5]   // C C# D Eb E F F# G Ab A Bb B (majors)
        var sf = fifths[major]
        if key.minor && sf == 7 { sf = -5 }   // A# minor reads as Bb minor
        return [UInt8(bitPattern: Int8(sf)), key.minor ? 1 : 0]
    }

    private static func varLen(_ s: inout [UInt8], _ value: Int) {
        var v = UInt64(max(0, value))
        var stack: [UInt8] = [UInt8(v & 0x7f)]
        v >>= 7
        while v > 0 { stack.append(UInt8(v & 0x7f) | 0x80); v >>= 7 }
        s += stack.reversed()
    }

    private static func chunk(_ d: inout Data, _ id: String, _ data: [UInt8]) {
        d.append(contentsOf: Array(id.utf8))
        let n = data.count
        d.append(contentsOf: [UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)])
        d.append(contentsOf: data)
    }
}
