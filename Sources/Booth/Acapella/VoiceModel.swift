import BoothSound
import CryptoKit
import Foundation

/// The file that knows what a singing voice sounds like inside a finished song. It is too big to come with Booth, so it is
/// fetched once, the first time someone wants a vocal out of a song, and only after they say yes. After that nothing
/// goes online.
///
/// Mel-Band RoFormer, trained and released by Kimberley Jensen under the MIT license, as an ONNX file made by audiojs.
/// The same file, checked the same way, as the Windows app's Booth.Core/Acapella/VoiceModel.
enum VoiceModel {
    /// One exact version, so what is downloaded can't change under us.
    static let url = URL(string: "https://huggingface.co/audiojs/mel-roformer/resolve/c1aba02c00a0bee852d6754fe6ede8164f90a4b3/mel-roformer.fp16.onnx")!
    static let bytes: Int64 = 464_050_097
    static let sha256 = "adcbbb826f12453fbb86652b503242d565a9c81cdef1bca2fe0e54752eba91ef"

    static var folder: URL { LocalCatalog.boothFolder.appendingPathComponent("voice-model", isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("mel-roformer.fp16.onnx") }

    /// Only a file whose contents were checked gets this name, so its size is enough here.
    static var isReady: Bool { size(file) == bytes }

    static func size(_ u: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? -1
    }

    /// Downloads it and checks it.
    static func get(progress: @escaping @MainActor (String, Double) -> Void) async throws -> URL {
        if isReady { return file }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        if free < Int64(Double(bytes) * 1.2) {
            throw QuickError("Booth needs \(LocalCatalog.size(Int64(Double(bytes) * 1.2))) of free disk space for this download.")
        }
        let unchecked = folder.appendingPathComponent(file.lastPathComponent + ".new")
        let dl = FileDownload(destination: unchecked) { done, total in
            Task { @MainActor in
                let all = total > 0 ? total : bytes
                progress("Downloading · \(LocalCatalog.size(done)) of \(LocalCatalog.size(all))", Double(done) / Double(all))
            }
        }
        do { _ = try await dl.run(url) } catch is CancellationError { throw CancellationError() } catch {
            if Task.isCancelled { throw CancellationError() }
            throw QuickError("The download didn't work. Check your internet connection and try again.")
        }
        await progress("Checking the download", -1)
        let sum = try await Task.detached(priority: .userInitiated) { try digest(unchecked) }.value
        guard sum == sha256 else {
            try? fm.removeItem(at: unchecked)
            throw QuickError("The download arrived damaged, so Booth threw it away. Try again.")
        }
        try? fm.removeItem(at: file)
        try fm.moveItem(at: unchecked, to: file)
        return file
    }

    /// The file's SHA-256, read a few megabytes at a time so the whole file is never in memory.
    static func digest(_ u: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: u)
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            guard let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
