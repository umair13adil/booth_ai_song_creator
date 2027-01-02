import COnnxRuntime
import Foundation

/// Hears one stretch of a song and says what of it is the voice. Spectra in, spectra out: [left re, left im, right re,
/// right im], each `SongSpectrum.bins` rows of `SongSpectrum.frames`.
protocol VoiceHearing: AnyObject {
    func run(_ song: [Float], into voice: inout [Float]) throws
}

/// The voice model in Microsoft's ONNX Runtime, on the processor. A port of the Windows app's VoiceNet; the Windows app can
/// also use a graphics card, which the Mac doesn't try yet.
final class VoiceNet: VoiceHearing {
    static let runtimeVersion = "1.24.4"
    private static let shape: [Int64] = [1, 4, Int64(SongSpectrum.bins), Int64(SongSpectrum.frames)]
    private let handle: OpaquePointer

    /// Microsoft's ONNX Runtime library: inside Booth.app, or where scripts/fetch-onnxruntime.sh put it when Booth runs
    /// from the package (tests). `BOOTH_ONNXRUNTIME` names another one.
    static var library: URL? {
        var places: [URL] = []
        if let p = ProcessInfo.processInfo.environment["BOOTH_ONNXRUNTIME"], !p.isEmpty { places.append(URL(fileURLWithPath: p)) }
        places.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/libonnxruntime.dylib"))
        let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        places.append(here.appendingPathComponent("build/onnxruntime/lib/libonnxruntime.dylib"))
        return places.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    init(model: URL, library: URL? = VoiceNet.library) throws {
        guard let lib = library else { throw AcapellaError.noRuntime }
        var why = [CChar](repeating: 0, count: 1024)
        guard let h = booth_voice_open(lib.path, model.path, 0, &why, why.count) else {
            throw AcapellaError.model(String(cString: why))
        }
        handle = h
    }

    deinit { booth_voice_close(handle) }

    func run(_ song: [Float], into voice: inout [Float]) throws {
        precondition(song.count == SongSpectrum.length)
        if voice.count != song.count { voice = [Float](repeating: 0, count: song.count) }
        var why = [CChar](repeating: 0, count: 1024)
        let shape = VoiceNet.shape
        let r = song.withUnsafeBufferPointer { input in
            voice.withUnsafeMutableBufferPointer { output in
                shape.withUnsafeBufferPointer { s in
                    booth_voice_run(handle, "mix_spec", input.baseAddress, "stems_spec", output.baseAddress, s.baseAddress, s.count, &why, why.count)
                }
            }
        }
        if r != 0 { throw AcapellaError.run(String(cString: why)) }
    }
}

enum AcapellaError: LocalizedError {
    case model(String), run(String), noAnswer, noRuntime
    var errorDescription: String? {
        switch self {
        case .model(let why): return "Booth couldn't open the voice model: \(why)"
        case .run(let why): return "The voice model stopped: \(why)"
        case .noAnswer: return "The voice model gave no usable answer."
        case .noRuntime:
            #if arch(arm64)
            return "This copy of Booth came without ONNX Runtime, which Extract a vocal needs. Build it with scripts/build-app.sh."
            #else
            return "Extract a vocal needs a Mac with Apple silicon."
            #endif
        }
    }
}
