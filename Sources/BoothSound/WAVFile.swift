import Foundation

public enum WAVError: Error, CustomStringConvertible {
    case notWav, unsupported(String)
    public var description: String {
        switch self {
        case .notWav: return "That isn't a WAV file."
        case .unsupported(let s): return "Booth can't read this WAV: \(s)."
        }
    }
}

/// Reads and writes RIFF WAVE files: PCM 16, 24 and 32-bit, and 32 or 64-bit float.
public enum WAVFile {
    public static func read(_ url: URL) throws -> AudioBuffer { try read(Data(contentsOf: url)) }

    public static func read(_ d: Data) throws -> AudioBuffer {
        let bytes = [UInt8](d)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func tag(_ o: Int) -> String { String(decoding: bytes[o..<(o + 4)], as: UTF8.self) }
        guard bytes.count >= 12, tag(0) == "RIFF", tag(8) == "WAVE" else { throw WAVError.notWav }
        var format = 0, channels = 0, rate = 0, bits = 0
        var dataAt = -1, dataLen = 0
        var o = 12
        while o + 8 <= bytes.count {
            let id = tag(o), len = u32(o + 4), body = o + 8
            if id == "fmt " && body + 16 <= bytes.count {
                format = u16(body); channels = u16(body + 2); rate = u32(body + 4); bits = u16(body + 14)
                if format == 0xFFFE && len >= 26 && body + 26 <= bytes.count { format = u16(body + 24) }
            } else if id == "data" {
                dataAt = body
                dataLen = min(len, bytes.count - body)
                break
            }
            o = body + len + (len & 1)
        }
        guard dataAt >= 0, channels > 0, rate > 0 else { throw WAVError.unsupported("no audio in it") }
        let width = bits / 8
        guard width > 0 else { throw WAVError.unsupported("\(bits)-bit") }
        let frames = dataLen / (width * channels)
        var out = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channels)
        bytes.withUnsafeBufferPointer { b in
            for f in 0..<frames {
                for c in 0..<channels {
                    let p = dataAt + (f * channels + c) * width
                    let v: Float
                    switch (format, bits) {
                    case (1, 16): v = Float(Int16(bitPattern: UInt16(b[p]) | UInt16(b[p + 1]) << 8)) / 32768
                    case (1, 24):
                        let i = Int32(bitPattern: UInt32(b[p]) << 8 | UInt32(b[p + 1]) << 16 | UInt32(b[p + 2]) << 24) >> 8
                        v = Float(i) / 8_388_608
                    case (1, 32):
                        let i = Int32(bitPattern: UInt32(b[p]) | UInt32(b[p + 1]) << 8 | UInt32(b[p + 2]) << 16 | UInt32(b[p + 3]) << 24)
                        v = Float(Double(i) / 2_147_483_648)
                    case (3, 32):
                        v = Float(bitPattern: UInt32(b[p]) | UInt32(b[p + 1]) << 8 | UInt32(b[p + 2]) << 16 | UInt32(b[p + 3]) << 24)
                    case (3, 64):
                        var u: UInt64 = 0
                        for k in 0..<8 { u |= UInt64(b[p + k]) << (8 * k) }
                        v = Float(Double(bitPattern: u))
                    case (1, 8): v = (Float(b[p]) - 128) / 128
                    default: v = 0
                    }
                    out[c][f] = v
                }
            }
        }
        guard [(1, 8), (1, 16), (1, 24), (1, 32), (3, 32), (3, 64)].contains(where: { $0 == (format, bits) }) else {
            throw WAVError.unsupported("format \(format), \(bits)-bit")
        }
        return AudioBuffer(sampleRate: rate, channels: out)
    }

    /// How long a WAV plays, from its header alone.
    public static func seconds(_ url: URL) -> Double {
        (try? read(url))?.seconds ?? 0
    }

    /// Writes `bits` 16 or 24 (PCM) or 32 (float). Written under another name first, so a half-written file is never taken for a whole one.
    public static func write(_ url: URL, _ b: AudioBuffer, bits: Int) throws {
        let channels = max(1, b.channels.count), frames = b.length
        let width = bits / 8
        let format: UInt16 = bits == 32 ? 3 : 1
        let dataLen = frames * channels * width
        var d = [UInt8]()
        d.reserveCapacity(44 + dataLen)
        func put32(_ v: Int) { let u = UInt32(truncatingIfNeeded: v); d += [UInt8(u & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 24)] }
        func put16(_ v: Int) { let u = UInt16(truncatingIfNeeded: v); d += [UInt8(u & 0xFF), UInt8(u >> 8)] }
        d += Array("RIFF".utf8); put32(36 + dataLen); d += Array("WAVE".utf8)
        d += Array("fmt ".utf8); put32(16); put16(Int(format)); put16(channels); put32(b.sampleRate)
        put32(b.sampleRate * channels * width); put16(channels * width); put16(bits)
        d += Array("data".utf8); put32(dataLen)
        for f in 0..<frames {
            for c in 0..<channels {
                let x = b.channels.isEmpty ? 0 : b.channels[c][f]
                switch bits {
                case 16:
                    put16(Int((max(-1, min(1, x)) * 32767).rounded()))
                case 24:
                    let i = Int32((max(-1, min(1, Double(x))) * 8_388_607).rounded())
                    let u = UInt32(bitPattern: i)
                    d += [UInt8(u & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u >> 16 & 0xFF)]
                default:
                    put32(Int(x.bitPattern))
                }
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.appendingPathExtension("tmp")
        try Data(d).write(to: tmp)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
