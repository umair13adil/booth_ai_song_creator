import Foundation

/// The singer-facing sound of the vocal chain. Each control is 0...1.
public struct QuickSound: Codable, Equatable, Sendable {
    public var name: String
    /// Clarity: presence and air.
    public var tone: Double
    public var smooth: Double
    public var echo: Double
    public var space: Double
    /// The low end, from thin to full.
    public var warmth: Double

    public init(name: String, tone: Double, smooth: Double, echo: Double, space: Double, warmth: Double) {
        self.name = name; self.tone = tone; self.smooth = smooth; self.echo = echo; self.space = space; self.warmth = warmth
    }

    /// How far the chain moves the voice's low end, in dB, and where.
    public var bodyDb: Double { -8 + 10 * warmth }
    public var bodyHz: Double { 260 }

    /// Quick Vocal's sounds, by the kind of song. The same as on Windows.
    public static let quickPresets: [QuickSound] = [
        QuickSound(name: "Clean Pop", tone: 0.7, smooth: 0.62, echo: 0.08, space: 0.16, warmth: 0.45),
        QuickSound(name: "Melodic Trap", tone: 0.82, smooth: 0.85, echo: 0.3, space: 0.2, warmth: 0.4),
        QuickSound(name: "Smooth R&B", tone: 0.55, smooth: 0.7, echo: 0.16, space: 0.32, warmth: 0.6),
        QuickSound(name: "Lo-fi Bedroom", tone: 0.3, smooth: 0.6, echo: 0.05, space: 0.26, warmth: 0.7),
        QuickSound(name: "Intimate Acoustic", tone: 0.5, smooth: 0.4, echo: 0, space: 0.12, warmth: 0.6),
        QuickSound(name: "Big Ballad", tone: 0.6, smooth: 0.55, echo: 0.14, space: 0.65, warmth: 0.45),
    ]

    /// Two sounds that would make the same vocal.
    public func sameSound(as o: QuickSound) -> Bool {
        abs(tone - o.tone) < 1e-6 && abs(warmth - o.warmth) < 1e-6 && abs(smooth - o.smooth) < 1e-6
            && abs(echo - o.echo) < 1e-6 && abs(space - o.space) < 1e-6
    }

    /// Part of a file name that changes whenever the sound does.
    var key: String { String(format: "%.2f-%.2f-%.2f-%.2f-%.2f", tone, warmth, smooth, echo, space) }
}
