import Foundation

/// Writes an idiomatic phrase for an instrument with no AI at all. It is each agent's reflex: the phrase the band
/// plays when the model is late, gave something unreadable, or isn't there. Repeating ostinatos are at home in
/// this style, so the fallback sounds like a choice, not a failure.
public enum RuleWriter {
    typealias Part = (rhythm: String, degrees: [Int], octave: Int)

    public static func write(_ instrument: Instrument, bars: Int, energy: Int, role: PartRole, holdsMotif: Bool, motif: [Int], seed: Int,
                             style: OrchestraStyle = .epicHybrid) -> Phrase {
        if role == .rest { return Phrase(bars: bars, rhythm: String(repeating: ".", count: bars * 16), degrees: [], dynamic: 0) }
        let e = min(max(energy, 0), 10)
        let dyn = min(max(0.35 + Double(e) * 0.06, 0.3), 0.95)
        let palette = OrchestraPalette.for(style)
        let lead = holdsMotif || role == .lead
        let part: Part
        switch instrument {
        case .strings where palette.strings == .pizzicato: part = pizzicato(bars, e, seed)
        case .strings where style == .kDramaBallad && e < 6: part = (rep("x-------x-------", bars), [1, 3, 5, 3], 3)
        case .strings: part = strings(bars, e, seed)
        case .percussion where palette.drums == .janggu: part = janggu(bars, e)
        case .percussion where palette.drums == .dhol: part = dhol(bars, e)
        case .synth where palette.bed == .drone: part = drone(bars, e)
        case .brass: part = lead ? motifLine(bars, motif, slow: true, instrument) : swells(bars, e)
        case .percussion: part = percussion(bars, e, seed)
        case .synth: part = synth(bars, e, seed)
        case .lowStrings: part = lowStrings(bars, e)
        case .horns: part = lead ? motifLine(bars, motif, slow: true, instrument) : horns(bars, e)
        case .woodwinds: part = lead ? motifLine(bars, motif, slow: e < 4, instrument) : winds(bars, e, seed)
        case .timpani: part = timpani(bars, e)
        case .harp: part = lead ? motifLine(bars, motif, slow: false, instrument) : harp(bars, e, seed)
        case .choir: part = lead ? motifLine(bars, motif, slow: true, instrument) : choir(bars, e)
        case .piano: part = lead ? motifLine(bars, motif, slow: e > 3, instrument) : (rep("x.......x.......", bars), [1, 5, 3, 5], 4)
        }
        return Phrase(bars: bars, rhythm: part.rhythm, degrees: part.degrees, octave: part.octave, articulation: "normal", dynamic: dyn)
    }

    static func rep(_ bar: String, _ bars: Int) -> String { String(repeating: bar, count: max(0, bars)) }

    static func hits(_ rhythm: String) -> Int { rhythm.reduce(0) { $0 + ($1 == "x" || $1 == "X" ? 1 : 0) } }

    static func strings(_ bars: Int, _ e: Int, _ seed: Int) -> Part {
        if e <= 2 { return (rep("x---------------", bars), [1, 5, 3, 1], 3) }
        if e <= 5 { return (rep("x.x.x.x.x.x.x.x.", bars), seed % 2 == 0 ? [1, 1, 5, 1, 1, 1, 6, 5] : [1, 1, 5, 1, 3, 1, 5, 1], 3) }
        // The driving 16ths of a hybrid score: root pedal with a moving upper note.
        let cells = [[1, 1, 5, 1, 1, 1, 6, 1], [1, 1, 5, 1, 3, 1, 5, 1], [1, 8, 5, 8, 1, 8, 6, 8]]
        return (rep("xxxxxxxxxxxxxxxx", bars), cells[((seed % 3) + 3) % 3], e >= 8 ? 3 : 2)
    }

    static func swells(_ bars: Int, _ e: Int) -> Part {
        e <= 3 ? (rep(".......x-------.", bars), [1, 5], 2) : (rep("X-------x-------", bars), [1, 5, 1, 3], 2)
    }

    static func motifLine(_ bars: Int, _ motif: [Int], slow: Bool, _ i: Instrument) -> Part {
        let m = motif.isEmpty ? [1, 5, 4, 3] : motif
        // Motif degrees are of the key; played over the tonic chord they stay as they are. Long notes when slow.
        let perNote = slow ? 8 : 4
        let steps = bars * 16
        var s = ""
        var count = 0
        while s.count < steps {
            if count < m.count {
                s += count == 0 ? "X" : "x"
                s += String(repeating: "-", count: perNote - 1)
                count += 1
            } else { s += "." }
        }
        return (String(s.prefix(steps)), m, i.homeOctave + (i == .brass ? 1 : 0))
    }

    static func pizzicato(_ bars: Int, _ e: Int, _ seed: Int) -> Part {
        if e <= 3 { return (rep("x...x...x...x...", bars), [5, 5, 6, 5], 4) }
        if e <= 6 { return (rep("x.x.x.x.x.x.x.x.", bars), seed % 2 == 0 ? [1, 1, 2, 1, 1, 1, 2, 1] : [5, 5, 6, 5, 5, 5, 4, 5], 3) }
        return (rep("xxxxxxxxxxxxxxxx", bars), [1, 2, 1, 2, 1, 2, 1, 7], 3)
    }

    /// Janggu: the deep side (1) on the strong beats, the sharp side (2) between, in a flowing dance feel.
    static func janggu(_ bars: Int, _ e: Int) -> Part {
        let bar = e <= 3 ? "X.....x.X.....x." : e <= 6 ? "X..x..x.X.x...x." : "X.xxX.x.X.xxX.xx"
        return strokes(rep(bar, bars))
    }

    /// Dhol: a steady chaal, then the driving dhamaal at the top.
    static func dhol(_ bars: Int, _ e: Int) -> Part {
        let bar = e <= 3 ? "X.......x......." : e <= 6 ? "X..x..x.X..x..x." : "X.xxX.xxX.xxX.xx"
        return strokes(rep(bar, bars))
    }

    static func strokes(_ rhythm: String) -> Part {
        var out: [Int] = []
        for (i, c) in rhythm.enumerated() where c == "x" || c == "X" {
            out.append(c == "X" || i % 8 == 0 ? Drums.taikoLow : Drums.taikoHigh)
        }
        return (rhythm, out, 2)
    }

    /// A drone: the root held across the phrase, and the fifth added when it gets loud.
    static func drone(_ bars: Int, _ e: Int) -> Part {
        let steps = bars * 16
        if e < 7 || bars < 2 { return ("x" + String(repeating: "-", count: steps - 1), [1], 2) }
        let half = steps / 2
        return ("x" + String(repeating: "-", count: half - 1) + "x" + String(repeating: "-", count: steps - half - 1), [1, 5], 2)
    }

    static func percussion(_ bars: Int, _ e: Int, _ seed: Int) -> Part {
        let bar: String
        switch e {
        case ...3: bar = "x..............."
        case 4...5: bar = "X.......x......."
        case 6...7: bar = seed % 2 == 0 ? "X.....x.X......." : "X.......X..x.x.."
        default: bar = "X..xX..xX.xxX.xx"
        }
        var rhythm = rep(bar, max(1, bars - 1))
        // The last bar of a phrase carries a fill when it's loud enough.
        if bars > 1 { rhythm += e >= 6 ? "X.x.x.xxX.xxxxxx" : bar }
        let n = hits(rhythm)
        var drums = (0..<n).map { i in i % 4 == 0 ? Drums.taikoLow : i % 4 == 2 ? Drums.taikoHigh : e >= 7 ? Drums.toms : Drums.taikoHigh }
        if e >= 8 && !drums.isEmpty { drums[0] = Drums.swell }
        return (rhythm, drums, 2)
    }

    static func lowStrings(_ bars: Int, _ e: Int) -> Part {
        switch e {
        case ...2: return (rep("x---------------", bars), [1], 2)
        case 3...5: return (rep("x-------x-------", bars), [1, 5], 2)
        case 6...7: return (rep("x...x...x...x...", bars), [1, 1, 5, 1], 2)
        default: return (rep("x.x.x.x.x.x.x.x.", bars), [1, 1, 1, 8, 1, 1, 5, 1], 2)
        }
    }

    static func horns(_ bars: Int, _ e: Int) -> Part {
        switch e {
        case ...3: return (rep("x---------------", bars), [3, 5], 3)
        case 4...6: return (rep("x-------x-------", bars), [3, 5, 5, 3], 3)
        default: return (rep("X-------x---x---", bars), [1, 3, 5], 3)
        }
    }

    static func winds(_ bars: Int, _ e: Int, _ seed: Int) -> Part {
        if e <= 2 { return (rep("........x-------", bars), [5, 3], 5) }
        if e <= 5 { return (rep("x.x.x.x.........", bars), seed % 2 == 0 ? [1, 3, 5, 8] : [8, 5, 3, 5], 5) }
        return (rep("xxxxxxxx........", bars), [1, 3, 5, 8, 10, 8, 5, 3], 5)
    }

    /// Timpani: a hit on the downbeat, the fifth answering, and a roll into the next phrase when it's loud.
    static func timpani(_ bars: Int, _ e: Int) -> Part {
        let bar = e <= 7 ? "X.......x......." : "X...x...X...x..."
        var rhythm = rep(bar, max(1, bars - 1))
        if bars > 1 { rhythm += e >= 7 ? "xxxxxxxxxxxxxxX." : bar }
        let degrees = (0..<hits(rhythm)).map { $0 % 2 == 0 ? 1 : 5 }
        return (rhythm, degrees, 2)
    }

    static func harp(_ bars: Int, _ e: Int, _ seed: Int) -> Part {
        if e <= 3 { return (rep("x...x...x...x...", bars), [1, 5, 8, 10], 3) }
        if e <= 6 { return (rep("x.x.x.x.x.x.x.x.", bars), seed % 2 == 0 ? [1, 3, 5, 8, 10, 12, 15, 12] : [1, 5, 8, 10, 8, 5, 3, 5], 3) }
        return (rep("xxxxxxxx........", bars), [1, 2, 3, 5, 6, 8, 9, 10], 3)
    }

    static func choir(_ bars: Int, _ e: Int) -> Part {
        e <= 6 ? (rep("x---------------", bars), [1, 3, 5, 3], 4) : (rep("X-------x-------", bars), [1, 5, 3, 8], 4)
    }

    static func synth(_ bars: Int, _ e: Int, _ seed: Int) -> Part {
        if e <= 3 { return (rep("x---------------", bars), [1], 1) }
        if e <= 6 { return (rep("x.x.x.x.x.x.x.x.", bars), [1], 1) }
        return (rep(seed % 2 == 0 ? "x.xxx.xxx.xxx.xx" : "xxxxxxxxxxxxxxxx", bars), [1, 1, 1, 8], 1)
    }
}
