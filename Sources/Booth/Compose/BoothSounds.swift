import Foundation

/// The sounds Booth makes itself: tabla, dholak, dhol, harmonium and tumbi. They are calculated, not recorded, so there
/// is no license to follow and nothing to download. A sound is always the same, sample for sample, and is made the first
/// time it is needed. A port of the Windows app's BoothSounds.cs.
enum BoothSounds {
    static let rate = 44100
    static let harmonium = "Harmonium", tumbi = "Tumbi"

    static func name(_ d: HandDrum, _ note: Int) -> String {
        let side: String
        switch note {
        case Arranger.handBass: side = "bass"
        case Arranger.handRing: side = "ring"
        case Arranger.handOpen: side = "open"
        default: side = "slap"
        }
        return "\(d.rawValue) \(side)"
    }

    private static let lock = NSLock()
    private static var made: [String: [Float]] = [:]

    /// Mono, at `rate`. Every pitched sound is middle C (note 60).
    static func get(_ name: String) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        if let s = made[name] { return s }
        let s = make(name)
        made[name] = s
        return s
    }

    static func get(_ d: HandDrum, _ note: Int) -> [Float] { get(name(d, note)) }

    /// Only the tabla's right-hand drum is tuned, to the song's home note: how far to move it from C.
    static func tune(_ d: HandDrum, _ note: Int, _ key: MusicalKey) -> Int {
        d == .tabla && (note == Arranger.handRing || note == Arranger.handOpen) ? (key.root + 5) % 12 - 5 : 0
    }

    private typealias Tone = (hz: Double, level: Double, decay: Double)

    private static func make(_ name: String) -> [Float] {
        switch name {
        case harmonium: return reed()
        case tumbi: return pluck()
        // Pitched head: the tabla's black patch makes its overtones line up like a string's, which is why it sings.
        case "Tabla ring": return hit(0.7, 1, [(261.6, 0.35, 0.22), (523.3, 1, 0.3), (784.9, 0.75, 0.22), (1046.5, 0.35, 0.14), (1308, 0.2, 0.09)], click: 0.35, clickSeconds: 0.004)
        case "Tabla open": return hit(0.9, 0.75, [(261.6, 1, 0.42), (523.3, 0.35, 0.24), (784.9, 0.14, 0.12)], click: 0.15, clickSeconds: 0.004)
        case "Tabla bass": return hit(0.9, 1, [(84, 1, 0.34), (168, 0.32, 0.2), (252, 0.12, 0.08)], click: 0.12, clickSeconds: 0.006, bend: 0.3, bendSeconds: 0.09)
        case "Tabla slap": return hit(0.18, 0.7, [(190, 0.5, 0.03), (410, 0.4, 0.02)], click: 0.9, clickSeconds: 0.014)
        // The dholak and dhol have plain heads: their overtones don't line up, so they knock instead of sing.
        case "Dholak ring": return hit(0.35, 0.95, [(340, 0.9, 0.1), (541, 0.7, 0.07), (727, 0.5, 0.05), (782, 0.4, 0.05), (901, 0.3, 0.04)], click: 0.5, clickSeconds: 0.006)
        case "Dholak open": return hit(0.4, 0.75, [(300, 1, 0.12), (477, 0.4, 0.08), (642, 0.2, 0.05)], click: 0.25, clickSeconds: 0.005)
        case "Dholak bass": return hit(0.7, 1, [(96, 1, 0.22), (153, 0.35, 0.12), (205, 0.2, 0.08)], click: 0.2, clickSeconds: 0.006, bend: 0.42, bendSeconds: 0.07)
        case "Dholak slap": return hit(0.15, 0.7, [(260, 0.5, 0.025), (620, 0.3, 0.015)], click: 0.9, clickSeconds: 0.012)
        case "Dhol ring": return hit(0.3, 1, [(430, 0.8, 0.07), (684, 0.7, 0.055), (920, 0.6, 0.045), (1140, 0.4, 0.035)], click: 0.9, clickSeconds: 0.009)
        case "Dhol open": return hit(0.3, 0.75, [(390, 0.9, 0.07), (620, 0.5, 0.05), (835, 0.3, 0.04)], click: 0.5, clickSeconds: 0.007)
        case "Dhol bass": return hit(0.9, 1, [(66, 1, 0.3), (105, 0.55, 0.18), (141, 0.35, 0.12), (175, 0.25, 0.08)], click: 0.55, clickSeconds: 0.01, bend: -0.12, bendSeconds: 0.05)
        default: return hit(0.15, 0.7, [(330, 0.5, 0.025), (760, 0.4, 0.015)], click: 1, clickSeconds: 0.01)   // Dhol slap
        }
    }

    private static func next(_ seed: inout UInt32) -> UInt32 { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return seed }
    private static func noise(_ seed: inout UInt32) -> Double { Double(next(&seed)) / Double(UInt32.max) * 2 - 1 }

    /// A struck drum: the head's tones, each dying at its own speed, and the click of the finger or stick.
    /// `bend` is how far the pitch slides (0.3 = up by 30%), as a palm pressing into the bass head does.
    private static func hit(_ seconds: Double, _ peak: Double, _ tones: [Tone], click: Double, clickSeconds: Double,
                            bend: Double = 0, bendSeconds: Double = 1) -> [Float] {
        var x = [Double](repeating: 0, count: Int(seconds * Double(rate)))
        var phase = [Double](repeating: 0, count: tones.count)
        var seed: UInt32 = 2463534242
        var low = 0.0
        for i in x.indices {
            let t = Double(i) / Double(rate)
            let slide = 1 + bend * (1 - exp(-t / bendSeconds))
            var v = 0.0
            for k in tones.indices {
                phase[k] += tones[k].hz * slide / Double(rate)
                v += sin(2 * .pi * phase[k]) * tones[k].level * exp(-t / tones[k].decay)
            }
            low += (noise(&seed) - low) * 0.45   // takes the hiss off
            x[i] = v * min(1, t / 0.0008) + low * click * 1.6 * exp(-t / clickSeconds)
        }
        return finish(x, peak * 0.85, fadeOut: 0.03)
    }

    /// Three reeds, one an octave up, slightly out of tune with each other, with the air pressing in at the start.
    private static func reed() -> [Float] {
        let size = 4096
        var cycle = [Double](repeating: 0, count: size)
        // Buzzy but not shrill: strong low overtones and a bump around 1.2 kHz.
        for n in 1...22 {
            let hz = 261.6 * Double(n)
            let level = pow(Double(n), -0.95) * (1 + 1.3 * exp(-pow((hz - 1200) / 600, 2))) * exp(-hz / 5200)
            for i in 0..<size { cycle[i] += level * sin(2 * .pi * Double(n * i) / Double(size) + Double(n * n) * 0.7) }
        }
        var x = [Double](repeating: 0, count: 14 * rate)   // long enough for a slow bar, also when it plays high notes
        let reeds: [(hz: Double, level: Double)] = [(261.6256 * 0.9994, 1), (261.6256 * 1.0011, 0.8), (523.2511 * 1.0004, 0.28)]
        var at = [Double](repeating: 0, count: reeds.count)
        for i in x.indices {
            let t = Double(i) / Double(rate)
            var v = 0.0
            for k in reeds.indices {
                let p = at[k] * Double(size)
                let j = Int(p)
                v += reeds[k].level * (cycle[j % size] + (cycle[(j + 1) % size] - cycle[j % size]) * (p - Double(j)))
                at[k] += reeds[k].hz / Double(rate)
                if at[k] >= 1 { at[k] -= 1 }
            }
            x[i] = v * (1 - exp(-t / 0.035)) * (1 + 0.04 * sin(2 * .pi * 0.6 * t))   // the bellows breathe
        }
        return finish(x, 0.6, fadeOut: 0.3)
    }

    /// One bright string, plucked close to the bridge (Karplus and Strong's string).
    private static func pluck() -> [Float] {
        var x = [Double](repeating: 0, count: Int(1.4 * Double(rate)))
        let hz = 261.6256
        let delay = Double(rate) / hz - 0.5   // the averaging below adds half a sample
        let whole = Int(delay)
        let part = delay - Double(whole)
        var line = [Double](repeating: 0, count: whole + 2)
        var seed: UInt32 = 88172645
        for i in line.indices { line[i] = noise(&seed) }
        // Plucking near the end of the string leaves out the low overtones' weight.
        let dry = line
        for i in line.indices { line[i] = dry[i] - 0.8 * dry[(i + line.count - line.count / 9) % line.count] }
        var before = 0.0
        for i in x.indices {
            func back(_ d: Int) -> Double { i - d >= 0 ? x[i - d] : line[((i - d) % line.count + line.count) % line.count] }
            let now = back(whole) * (1 - part) + back(whole + 1) * part
            x[i] = (now + before) * 0.5 * 0.994
            before = now
        }
        return finish(x, 0.8, fadeOut: 0.1)
    }

    private static func finish(_ x: [Double], _ peak: Double, fadeOut: Double) -> [Float] {
        let mean = x.reduce(0, +) / Double(max(1, x.count))
        let top = max(1e-9, x.map { abs($0 - mean) }.max() ?? 1)
        let fade = Double(Int(fadeOut * Double(rate)))
        return x.indices.map { i in Float((x[i] - mean) / top * peak * min(1, Double(x.count - 1 - i) / fade)) }
    }
}
