import Compression
import Foundation

/// Reads the files inside a ZIP (EPUB books, Word and Excel files are ZIPs). Stored and deflated entries, which is
/// what those use; the deflate is undone with Apple's Compression framework. Nothing is written anywhere.
struct ZipReader {
    struct Entry {
        var name: String
        var method: UInt16
        var compressed: Int
        var size: Int
        var offset: Int
    }

    let data: Data
    let entries: [Entry]

    enum Failure: LocalizedError {
        case notZip, unsupported(String)
        var errorDescription: String? {
            switch self {
            case .notZip: return "That file isn't one Booth can open: it should be a ZIP inside, like every EPUB, Word and Excel file."
            case .unsupported(let n): return "Booth can't unpack \(n) in that file."
            }
        }
    }

    init(_ url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    init(data: Data) throws {
        self.data = data
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { o + 1 < bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 3 < bytes.count ? u16(o) | u16(o + 2) << 16 : 0 }
        // The end of the central directory is in the last 64 KB (a comment can follow it).
        var end = -1
        var o = bytes.count - 22
        while o >= max(0, bytes.count - 65_557) {
            if bytes[o] == 0x50 && bytes[o + 1] == 0x4b && bytes[o + 2] == 5 && bytes[o + 3] == 6 { end = o; break }
            o -= 1
        }
        guard end >= 0 else { throw Failure.notZip }
        let count = u16(end + 10)
        var at = u32(end + 16)
        var list: [Entry] = []
        for _ in 0..<count {
            guard at + 46 <= bytes.count, u32(at) == 0x02014b50 else { break }
            let method = UInt16(u16(at + 10))
            let compressed = u32(at + 20), size = u32(at + 24)
            let nameLength = u16(at + 28), extra = u16(at + 30), comment = u16(at + 32)
            let local = u32(at + 42)
            guard at + 46 + nameLength <= bytes.count else { break }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            // The data starts after the local header, whose name and extra field can differ from the central one.
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            list.append(Entry(name: name, method: method, compressed: compressed, size: size, offset: start))
            at += 46 + nameLength + extra + comment
        }
        entries = list
    }

    func entry(_ name: String) -> Entry? {
        entries.first { $0.name == name } ?? entries.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func read(_ name: String) throws -> Data? {
        guard let e = entry(name) else { return nil }
        return try read(e)
    }

    func read(_ e: Entry) throws -> Data {
        guard e.offset >= 0, e.offset + e.compressed <= data.count else { throw Failure.unsupported(e.name) }
        let raw = data.subdata(in: e.offset..<(e.offset + e.compressed))
        if e.method == 0 { return raw }
        guard e.method == 8 else { throw Failure.unsupported(e.name) }
        if e.size == 0 { return Data() }
        var out = Data(count: e.size)
        let n = out.withUnsafeMutableBytes { dst in
            raw.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { throw Failure.unsupported(e.name) }
        return out.prefix(n)
    }

    func text(_ name: String) throws -> String {
        guard let d = try read(name) else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
}
