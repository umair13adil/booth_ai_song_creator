import Foundation

/// Writes a ZIP archive with its files stored as they are (audio doesn't shrink much anyway). Any music program and any
/// computer can open it, and it needs no other program.
public enum StoredZip {
    public static func write(_ url: URL, entries: [(name: String, data: Data)]) throws {
        var out = Data(), central = Data()
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func le32(_ v: UInt32, _ d: inout Data) { for k in 0..<4 { d.append(UInt8(v >> (8 * UInt32(k)) & 0xFF)) } }
        let (time, date) = dosNow()
        for e in entries {
            let name = Data(e.name.utf8)
            let crc = crc32(e.data)
            let offset = UInt32(out.count)
            guard out.count + e.data.count < Int(UInt32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
            // Local header. Bit 11: the name is UTF-8.
            le32(0x0403_4B50, &out); le16(20, &out); le16(0x0800, &out); le16(0, &out); le16(time, &out); le16(date, &out)
            le32(crc, &out); le32(UInt32(e.data.count), &out); le32(UInt32(e.data.count), &out)
            le16(name.count, &out); le16(0, &out); out.append(name); out.append(e.data)
            le32(0x0201_4B50, &central); le16(20, &central); le16(20, &central); le16(0x0800, &central); le16(0, &central)
            le16(time, &central); le16(date, &central); le32(crc, &central)
            le32(UInt32(e.data.count), &central); le32(UInt32(e.data.count), &central)
            le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(0, &central); le32(offset, &central); central.append(name)
        }
        let start = UInt32(out.count)
        out.append(central)
        le32(0x0605_4B50, &out); le16(0, &out); le16(0, &out); le16(entries.count, &out); le16(entries.count, &out)
        le32(UInt32(central.count), &out); le32(start, &out); le16(0, &out)
        try out.write(to: url, options: .atomic)
    }

    /// The same archive from files on disk, read one at a time, so a big archive never sits in memory whole.
    public static func write(_ url: URL, files: [(name: String, file: URL)]) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let h = try FileHandle(forWritingTo: tmp)
        var ok = false, closed = false
        defer {
            if !closed { try? h.close() }
            if !ok { try? FileManager.default.removeItem(at: tmp) }
        }
        var central = Data()
        var offset = 0
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func le32(_ v: UInt32, _ d: inout Data) { for k in 0..<4 { d.append(UInt8(v >> (8 * UInt32(k)) & 0xFF)) } }
        let (time, date) = dosNow()
        for f in files {
            let data = try Data(contentsOf: f.file, options: .mappedIfSafe)
            let name = Data(f.name.utf8)
            let crc = crc32(data)
            guard offset + data.count + 64 < Int(UInt32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
            var head = Data()
            le32(0x0403_4B50, &head); le16(20, &head); le16(0x0800, &head); le16(0, &head); le16(time, &head); le16(date, &head)
            le32(crc, &head); le32(UInt32(data.count), &head); le32(UInt32(data.count), &head)
            le16(name.count, &head); le16(0, &head); head.append(name)
            try h.write(contentsOf: head)
            try h.write(contentsOf: data)
            le32(0x0201_4B50, &central); le16(20, &central); le16(20, &central); le16(0x0800, &central); le16(0, &central)
            le16(time, &central); le16(date, &central); le32(crc, &central)
            le32(UInt32(data.count), &central); le32(UInt32(data.count), &central)
            le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(0, &central); le32(UInt32(offset), &central); central.append(name)
            offset += head.count + data.count
        }
        var tail = central
        le32(0x0605_4B50, &tail); le16(0, &tail); le16(0, &tail); le16(files.count, &tail); le16(files.count, &tail)
        le32(UInt32(central.count), &tail); le32(UInt32(offset), &tail); le16(0, &tail)
        try h.write(contentsOf: tail)
        try h.close()
        closed = true
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.moveItem(at: tmp, to: url)
        ok = true
    }

    static func dosNow() -> (Int, Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let time = (c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2
        let date = max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1)
        return (time, date)
    }

    static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { t in
            d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                for x in b { c = t[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
            }
        }
        return c ^ 0xFFFF_FFFF
    }
}
