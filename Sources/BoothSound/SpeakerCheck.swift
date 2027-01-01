import Foundation

/// What to hear the mix on.
public enum Speakers: String, CaseIterable, Codable, Sendable {
    case full, phone, earbuds, car

    public var title: String {
        switch self {
        case .full: return "Full sound"
        case .phone: return "Phone"
        case .earbuds: return "Earbuds"
        case .car: return "Car"
        }
    }
}

/// Roughly how a mix comes across on a phone, in cheap earbuds or in a car. For listening only: it never goes into a
/// saved song. The curves are typical ones, not measurements of a certain model.
public enum SpeakerCheck {
    public static func process(_ b: AudioBuffer, on s: Speakers) -> AudioBuffer {
        let r = Double(b.sampleRate)
        func filters() -> [Biquad] {
            switch s {
            case .full: return []
            // One small speaker: no bass at all, a hard middle.
            case .phone: return [.highPass(r, 420, q: 0.54), .highPass(r, 420, q: 1.31), .peak(r, 2200, db: 4, q: 0.9), .lowPass(r, 11000)]
            // Little deep bass, sharp around the "s" sounds.
            case .earbuds: return [.highPass(r, 70), .lowShelf(r, 180, db: -2), .peak(r, 3800, db: 4.5, q: 1.1), .lowPass(r, 15000)]
            // Boomy cabin, dull top, both sides reach both ears.
            case .car: return [.highPass(r, 35), .lowShelf(r, 110, db: 6), .peak(r, 500, db: -2.5, q: 0.8), .highShelf(r, 5000, db: -4)]
            }
        }
        let (gain, narrow): (Float, Float) = switch s {
        case .full: (1, 0)
        case .phone: (1.3, 1)
        case .earbuds: (0.85, 0)
        case .car: (0.7, 0.35)
        }
        if s == .full { return b }
        let left = b.channels[0], right = b.channels.count > 1 ? b.channels[1] : b.channels[0]
        var outL = [Float](repeating: 0, count: left.count), outR = outL
        let fl = filters(), fr = filters()
        func soft(_ x: Float) -> Float { abs(x) < 0.7 ? x : (x < 0 ? -1 : 1) * (0.7 + 0.3 * Float(tanh(Double((abs(x) - 0.7) / 0.3)))) }
        for i in 0..<left.count {
            var l = left[i], rt = right[i]
            let mid = (l + rt) / 2
            l += (mid - l) * narrow
            rt += (mid - rt) * narrow
            for f in fl { l = f.process(l) }
            for f in fr { rt = f.process(rt) }
            outL[i] = soft(l * gain)
            outR[i] = soft(rt * gain)
        }
        return AudioBuffer(sampleRate: b.sampleRate, channels: [outL, outR])
    }
}
