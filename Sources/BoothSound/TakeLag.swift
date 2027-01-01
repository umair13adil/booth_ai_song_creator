import Foundation

/// How late a take is against the music it was sung to. The mic opens before the music is heard, so everything the singer
/// sings lands late in the file by that much. Measured while recording: each time the mic hands over sound, how much has
/// been recorded is compared with the place in the music that is heard at that moment.
public final class TakeLag: @unchecked Sendable {
    static let enough = 100
    private let lock = NSLock()
    private var readings: [Double] = []

    public init() {}

    public func reset() { lock.lock(); readings.removeAll(); lock.unlock() }

    public func read(recordedSeconds: Double, heardSeconds: Double) {
        guard heardSeconds >= 0.25 else { return }   // still starting up
        lock.lock(); defer { lock.unlock() }
        if readings.count < Self.enough { readings.append(recordedSeconds - heardSeconds) }
    }

    /// Seconds, or nil when too little was recorded to tell. The middle reading, so a hiccup doesn't count.
    public var seconds: Double? {
        lock.lock(); defer { lock.unlock() }
        guard readings.count >= 5 else { return nil }
        return readings.sorted()[readings.count / 2]
    }

    /// The take moved so it starts with the music: `late` seconds come off the front, or silence is added when it is negative.
    public static func align(_ take: AudioBuffer, late: Double) -> AudioBuffer {
        let cut = Int((late * Double(take.sampleRate)).rounded())
        if cut == 0 { return take }
        return AudioBuffer(sampleRate: take.sampleRate, channels: take.channels.map { c in
            if cut > 0 { return Array(c[min(cut, c.count)...]) }
            return [Float](repeating: 0, count: -cut) + c
        })
    }
}
