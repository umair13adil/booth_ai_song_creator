import Foundation

/// Audio in memory: one array of samples per channel, all the same length.
public struct AudioBuffer: Sendable {
    public var sampleRate: Int
    public var channels: [[Float]]

    public init(sampleRate: Int, channels: [[Float]]) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public static func silence(sampleRate: Int, channels: Int, length: Int) -> AudioBuffer {
        AudioBuffer(sampleRate: sampleRate, channels: Array(repeating: [Float](repeating: 0, count: length), count: channels))
    }

    public var length: Int { channels.first?.count ?? 0 }
    public var seconds: Double { Double(length) / Double(sampleRate) }

    /// All channels averaged into one.
    public func mono() -> [Float] {
        if channels.count == 1 { return channels[0] }
        var m = [Float](repeating: 0, count: length)
        let n = Float(channels.count)
        for ch in channels { for i in 0..<m.count { m[i] += ch[i] / n } }
        return m
    }

    public func peak() -> Float {
        var p: Float = 0
        for ch in channels { for v in ch { let a = abs(v); if a > p { p = a } } }
        return p
    }

    public mutating func gain(_ g: Float) {
        for c in channels.indices { channels[c].scale(by: g) }
    }

    /// Scales so the loudest sample sits at `db` dBFS.
    public mutating func normalizePeak(_ db: Double) {
        let p = peak()
        guard p >= 1e-6 else { return }
        gain(Float(pow(10, db / 20)) / p)
    }
}

extension Array where Element == Float {
    mutating func scale(by g: Float) {
        withUnsafeMutableBufferPointer { b in for i in b.indices { b[i] *= g } }
    }
}

@inline(__always) func dbToGain(_ db: Double) -> Float { Float(pow(10, db / 20)) }
