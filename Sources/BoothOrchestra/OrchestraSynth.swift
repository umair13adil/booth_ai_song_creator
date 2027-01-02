import Foundation

/// Booth's own cinematic sounds: strings, cellos and basses, horns, low brass, woodwinds, timpani, taiko drums, harp,
/// choir, a hybrid pulse synth and a piano, made with a few oscillators and filters so the orchestra plays with nothing
/// downloaded. Same sounds as windows/src/Booth.Core/Orchestra/OrchestraSynth.cs. A voice is a few doubles, so a
/// full orchestra at its busiest (96 voices) stays well under a megabyte.
public final class OrchestraVoice {
    let rate, freq, vel, lengthSeconds: Double
    let accent, longNote: Bool
    let midi: Int
    let palette: OrchestraPalette
    var t = 0.0, lp = 0.0, lp2 = 0.0, releaseAt = -1.0, f1l = 0.0, f1b = 0.0, f2l = 0.0, f2b = 0.0
    var phase: (Double, Double, Double, Double) = (0, 0, 0, 0)
    var noise: UInt32

    public let instrument: Instrument
    public private(set) var done = false
    public let pan: Double
    /// How much of the voice goes to the hall.
    public let send: Double

    public init(_ instrument: Instrument, midi: Int, velocity: Int, lengthSeconds: Double, accent: Bool, sampleRate: Int, seed: UInt32 = 1,
                palette: OrchestraPalette = .hybrid) {
        self.instrument = instrument
        self.palette = palette
        self.midi = midi
        rate = Double(sampleRate)
        vel = min(max(Double(velocity) / 127, 0), 1)
        self.lengthSeconds = max(0.03, lengthSeconds)
        self.accent = accent
        longNote = lengthSeconds > 0.45
        freq = 440 * pow(2, Double(midi - 69) / 12)
        noise = seed &* 2654435761 &+ 12345
        let s = Double(seed)
        phase = ((s * 1 * 0.618).truncatingRemainder(dividingBy: 1), (s * 2 * 0.618).truncatingRemainder(dividingBy: 1),
                 (s * 3 * 0.618).truncatingRemainder(dividingBy: 1), (s * 4 * 0.618).truncatingRemainder(dividingBy: 1))
        switch instrument {
        case .strings: pan = -0.35
        case .brass: pan = 0.3
        case .piano: pan = 0.35
        case .lowStrings: pan = 0.35
        case .horns: pan = -0.2
        case .woodwinds: pan = 0.05
        case .harp: pan = -0.5
        default: pan = 0
        }
        switch instrument {
        case .strings: send = 0.35
        case .brass: send = 0.3
        case .piano: send = 0.4
        case .percussion: send = 0.22
        case .lowStrings: send = 0.28
        case .horns: send = 0.38
        case .woodwinds: send = 0.36
        case .timpani: send = 0.3
        case .harp: send = 0.42
        case .choir: send = 0.5
        case .synth: send = 0.12
        }
    }

    public func release() { if releaseAt < 0 { releaseAt = t } }

    @inline(__always) func rnd() -> Double {
        noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5
        return Double(noise) / Double(UInt32.max) * 2 - 1
    }

    @inline(__always) func advance(_ p: inout Double, _ f: Double) -> Double {
        p += f / rate
        if p >= 1 { p -= 1 }
        return p
    }

    @inline(__always) func saw(_ i: Int, _ f: Double) -> Double {
        switch i {
        case 0: return 2 * advance(&phase.0, f) - 1
        case 1: return 2 * advance(&phase.1, f) - 1
        case 2: return 2 * advance(&phase.2, f) - 1
        default: return 2 * advance(&phase.3, f) - 1
        }
    }

    @inline(__always) func sine(_ i: Int, _ f: Double) -> Double {
        let p: Double
        switch i {
        case 0: p = advance(&phase.0, f)
        case 1: p = advance(&phase.1, f)
        case 2: p = advance(&phase.2, f)
        default: p = advance(&phase.3, f)
        }
        return sin(2 * .pi * p)
    }

    /// Attack, then hold, then a release that ends the voice.
    func envelope(_ attack: Double, _ release: Double) -> Double {
        let a = attack <= 0 ? 1 : min(1, t / attack)
        if t >= lengthSeconds { self.release() }
        if releaseAt < 0 { return a }
        let g = 1 - (t - releaseAt) / release
        if g <= 0 { done = true; return 0 }
        return a * g * g
    }

    @inline(__always) static func onePole(_ state: inout Double, _ x: Double, _ cutoff: Double, _ rate: Double) -> Double {
        let k = 1 - exp(-2 * .pi * min(cutoff, rate * 0.45) / rate)
        state += k * (x - state)
        return state
    }

    /// A state-variable band-pass: the formants of the choir, the body of a flute's breath.
    @inline(__always) static func band(_ low: inout Double, _ band: inout Double, _ x: Double, _ f: Double, _ damping: Double, _ rate: Double) -> Double {
        let k = 2 * sin(.pi * min(f, rate / 6) / rate)
        let high = x - low - damping * band
        band += k * high
        low += k * band
        return band
    }

    public func next() -> Double {
        let dt = 1 / rate
        var y: Double
        switch instrument {
        case .strings where palette.strings == .pizzicato:
            // Plucked strings: a bright pluck that darkens fast.
            let raw = (saw(0, freq) + saw(1, freq * 1.003)) / 2
            y = Self.onePole(&lp, raw, 300 + 4000 * vel * exp(-t * 12), rate) * exp(-t * 7)
            if t > 0.9 { done = true }
            y *= envelope(0.002, 0.05) * vel * 0.7
        case .piano where palette.lead == .gayageum:
            // Gayageum: a silk-string pluck, with the player's bend (nonghyeon) growing on longer notes.
            let bend = t > 0.22 ? 0.014 * sin(2 * .pi * 5.2 * t) * min(1, (t - 0.22) / 0.3) : 0
            let f = freq * (1 + bend)
            let d = exp(-t * 2.4)
            y = (sine(0, f) * 0.55 + sine(1, f * 2) * 0.3 * exp(-t * 5) + sine(2, f * 3.01) * 0.18 * exp(-t * 9)) * d
            if t < 0.006 { y += rnd() * 0.25 * (1 - t / 0.006) }
            if d < 0.002 { done = true }
            y *= envelope(0.001, 0.25) * vel * 0.6
        case .piano where palette.lead == .harmonium:
            // Harmonium: reeds that breathe with the bellows.
            let raw = 0.5 * saw(0, freq) + 0.35 * saw(1, freq * 1.004) + 0.25 * (sine(2, freq * 2) > 0 ? 1 : -1)
            let bellows = 1 + 0.06 * sin(2 * .pi * 4.2 * t)
            let a = Self.onePole(&lp, raw, 1900, rate)
            y = Self.onePole(&lp2, a, 2600, rate) * bellows * envelope(0.05, 0.16) * vel * 0.42
        case .synth where palette.bed == .drone:
            // Drone: slow, warm, always there.
            let raw = saw(0, freq) + saw(1, freq * 1.002) + 0.5 * saw(2, freq * 2.001)
            let a = Self.onePole(&lp, raw, 380 + 250 * vel, rate)
            y = Self.onePole(&lp2, a, 700, rate) * envelope(0.6, 1.2) * vel * 0.32
        case .strings:
            // Three detuned saws through two low-pass stages: a section, not a single player.
            let raw = (saw(0, freq * 0.997) + saw(1, freq) + saw(2, freq * 1.004)) / 3
            let cutoff = 600 + 3200 * vel + (longNote ? 800 * min(1, t / 0.6) : 0)
            let a = Self.onePole(&lp, raw, cutoff, rate)
            y = Self.onePole(&lp2, a, cutoff * 1.5, rate)
            y *= envelope(longNote ? 0.09 : 0.006, longNote ? 0.35 : 0.09) * vel * 0.55
        case .brass:
            // Two saws and a sine sub; the filter swells open like a horn section leaning in.
            let raw = 0.45 * (saw(0, freq) + saw(1, freq * 1.003)) + 0.35 * sine(2, freq / 2)
            let open = min(1, t / (accent ? 0.12 : 0.35))
            let a = Self.onePole(&lp, raw, 250 + (1400 + 1600 * vel) * open, rate)
            y = Self.onePole(&lp2, a, 2500, rate)
            y = tanh(y * (accent ? 2.2 : 1.4)) * envelope(accent ? 0.02 : 0.07, 0.3) * vel * 0.5
        case .synth:
            if accent && midi < 40 {
                // The low "braam": stacked saws an octave apart, filter slowly opening, driven hard.
                let raw = saw(0, freq) + saw(1, freq * 2.005) + 0.6 * saw(2, freq * 0.5)
                y = tanh(Self.onePole(&lp, raw, 120 + 900 * min(1, t / 0.8), rate) * 2.5) * envelope(0.01, 0.6) * vel * 0.45
            } else {
                let raw = 0.6 * saw(0, freq) + 0.4 * (sine(1, freq) > 0 ? 1 : -1)
                let cutoff = 180 + 1400 * vel * exp(-t * 9)
                let a = Self.onePole(&lp, raw, cutoff, rate)
                y = Self.onePole(&lp2, a, cutoff * 2, rate) * envelope(0.003, 0.06) * vel * 0.6
            }
        case .lowStrings:
            // Cellos and basses: darker saws, a slower bow, the bass an octave below on low notes.
            let raw = (saw(0, freq * 0.998) + saw(1, freq * 1.003)) / 2 + (midi < 45 ? 0.35 * saw(2, freq * 0.5) : 0)
            let cutoff = 260 + 1500 * vel + (longNote ? 400 * min(1, t / 0.5) : 0)
            let a = Self.onePole(&lp, raw, cutoff, rate)
            y = Self.onePole(&lp2, a, cutoff * 1.4, rate)
            y *= envelope(longNote ? 0.12 : 0.01, longNote ? 0.4 : 0.1) * vel * 0.5
        case .horns:
            // French horns: rounder than the low brass, a soft bloom, a little edge only when pushed.
            let raw = 0.45 * saw(0, freq) + 0.25 * saw(1, freq * 1.002) + 0.45 * sine(2, freq)
            let open = min(1, t / (accent ? 0.1 : 0.28))
            let a = Self.onePole(&lp, raw, 280 + (700 + 900 * vel) * open, rate)
            y = Self.onePole(&lp2, a, 1800, rate)
            y = tanh(y * (accent ? 1.8 : 1.2)) * envelope(accent ? 0.03 : 0.08, 0.35) * vel * 0.48
        case .woodwinds:
            // Flute, daegeum or bansuri: a near-sine tone, breath noise around it, vibrato that grows on long notes.
            let winds = palette.winds
            let breath = winds == .daegeum ? 0.55 : winds == .bansuri ? 0.35 : 0.18
            let scoop = winds == .orchestral ? 1 : 1 - 0.03 * exp(-t * 9)      // bamboo flutes slide up into the note
            let vib = t > 0.18 ? 0.006 * sin(2 * .pi * 5.3 * t) * min(1, (t - 0.18) / 0.3) : 0
            let f = freq * scoop * (1 + vib)
            let tone = sine(0, f) + 0.18 * sine(1, f * 2) + 0.06 * sine(2, f * 3)
            let air = Self.band(&f1l, &f1b, rnd(), f * 1.02, 0.5, rate)
            let chiff = t < 0.04 ? rnd() * 0.3 * (1 - t / 0.04) : 0
            y = (tone * 0.7 + air * breath * 2.2 + chiff) * envelope(0.035, 0.12) * vel * 0.32
        case .timpani:
            // Timpani: a tuned kettle, the pitch settling after the stroke, a long ring, felt mallet on the skin.
            let f = freq * (1 + 0.025 * exp(-t * 25))
            let env = exp(-t * (lengthSeconds < 0.2 ? 2.6 : 1.6))
            if env < 0.001 { done = true }
            let strike = t < 0.03 ? Self.onePole(&lp, rnd(), 700, rate) * (1 - t / 0.03) : 0
            y = (sine(0, f) * 0.8 + sine(1, f * 1.5) * 0.3 * exp(-t * 3) + sine(2, f * 2) * 0.15 * exp(-t * 5) + strike * 0.9) * env
            y = tanh(y * (accent ? 1.7 : 1.2)) * vel * 0.62
        case .harp:
            // Harp: a soft pluck, the low strings ringing longer than the high ones.
            let d = exp(-t * (1.1 + freq / 1400))
            y = (sine(0, freq) * 0.6 + sine(1, freq * 2.002) * 0.22 * exp(-t * 3) + sine(2, freq * 3.004) * 0.1 * exp(-t * 7)) * d
            if t < 0.004 { y += rnd() * 0.12 * (1 - t / 0.004) }
            if d < 0.002 { done = true }
            y *= envelope(0.002, 0.6) * vel * 0.46
        case .choir:
            // Choir: a few detuned voices through the two formants of an open "ah", breathing in slowly.
            let vib = 1 + 0.004 * sin(2 * .pi * 5.4 * t + phase.3 * 6)
            let raw = (saw(0, freq * vib) + saw(1, freq * 1.006 / vib) + saw(2, freq * 0.995)) / 3
            let ah = Self.band(&f1l, &f1b, raw, 760, 0.35, rate) * 1.2 + Self.band(&f2l, &f2b, raw, 1150, 0.4, rate) * 0.8
            y = Self.onePole(&lp, ah + raw * 0.08, 3200, rate) * envelope(0.28, 0.6) * vel * 0.3
        case .piano:
            // A few partials that decay at their own speeds, and a small hammer.
            let d = exp(-t * (1.2 + freq / 900))
            y = (sine(0, freq) * 0.6 + sine(1, freq * 2.001) * 0.25 * exp(-t * 2) + sine(2, freq * 3.003) * 0.12 * exp(-t * 4)) * d
            if t < 0.008 { y += rnd() * 0.15 * (1 - t / 0.008) }
            if d < 0.002 { done = true }
            y *= envelope(0.002, 0.35) * vel * 0.5
        case .percussion:
            y = drum() * vel
        }
        t += dt
        return y
    }

    func drum() -> Double {
        switch midi {
        case 60, 64:
            // Janggu kung / dhol dagga: the deep side, a loose skin that drops in pitch.
            let dhol = midi == 64
            let f = (dhol ? 45.0 : 62.0) + (dhol ? 40.0 : 38.0) * exp(-t * 30)
            let env = exp(-t * (dhol ? 3.5 : 5))
            if env < 0.001 { done = true }
            let skin = t < 0.015 ? Self.onePole(&lp, rnd(), 900, rate) * (1 - t / 0.015) : 0
            return tanh((sine(0, f) + skin * 0.5) * env * (accent ? 1.7 : 1.3)) * 0.8
        case 61, 65:
            // Janggu deok / dhol tilli: the bright side, struck with a thin stick.
            let dhol = midi == 65
            let env = exp(-t * (dhol ? 18 : 24))
            if env < 0.001 { done = true }
            let n = rnd()
            let click = n - Self.onePole(&lp, n, 1500, rate)
            return (sine(0, dhol ? 520 : 880) * 0.5 + click * 0.6) * env * (accent ? 1.2 : 0.9) * 0.6
        case 49:
            // Cymbal swell: bright noise rising to the end of the note, then gone.
            let rise = min(1, t / lengthSeconds)
            let n = rnd()
            let hp = n - Self.onePole(&lp, n, 3000, rate)
            if t > lengthSeconds + 0.08 { done = true }
            return hp * rise * rise * (t > lengthSeconds ? max(0, 1 - (t - lengthSeconds) / 0.08) : 1) * 0.35
        case 39:
            // Ensemble hit: a low body and a burst of filtered noise.
            let env = exp(-t * 9)
            if env < 0.001 { done = true }
            return (sine(0, 70 * (1 + exp(-t * 40))) * 0.7 + Self.onePole(&lp, rnd(), 2200, rate) * 0.8) * env * (accent ? 1.2 : 0.9)
        default:
            // Taiko and toms: a pitch drop on a sine, a skin slap, a long boom for the low drum.
            let (hi, lo, decay): (Double, Double, Double) = midi == 35 ? (110, 48, 1.6) : midi == 36 ? (180, 85, 3.2) : (150, 80, 3.0)
            let f = lo + (hi - lo) * exp(-t * 28)
            let env = exp(-t * decay)
            if env < 0.001 { done = true }
            let slap = t < 0.02 ? Self.onePole(&lp, rnd(), 1800, rate) * (1 - t / 0.02) : 0
            return tanh((sine(0, f) * 0.9 + slap * 0.6) * env * (accent ? 1.6 : 1.2)) * 0.8
        }
    }
}
