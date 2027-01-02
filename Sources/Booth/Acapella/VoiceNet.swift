import Foundation
import onnxruntime_objc

/// Hears one stretch of a song and says what of it is the voice. Spectra in, spectra out: [left re, left im, right re,
/// right im], each `SongSpectrum.bins` rows of `SongSpectrum.frames`.
protocol VoiceHearing: AnyObject {
    func run(_ song: [Float], into voice: inout [Float]) throws
}

/// The voice model in Microsoft's ONNX Runtime, on the processor. A port of the Windows app's VoiceNet; the Windows app can
/// also use a graphics card, which the Mac doesn't try yet.
final class VoiceNet: VoiceHearing {
    private static let shape: [NSNumber] = [1, 4, NSNumber(value: SongSpectrum.bins), NSNumber(value: SongSpectrum.frames)]
    private let env: ORTEnv
    private let session: ORTSession

    init(model: URL) throws {
        do {
            env = try ORTEnv(loggingLevel: ORTLoggingLevel.error)
            let o = try ORTSessionOptions()
            try o.setGraphOptimizationLevel(.all)
            session = try ORTSession(env: env, modelPath: model.path, sessionOptions: o)
        } catch {
            throw AcapellaError.model(error.localizedDescription)
        }
    }

    func run(_ song: [Float], into voice: inout [Float]) throws {
        precondition(song.count == SongSpectrum.length)
        let data = song.withUnsafeBufferPointer { NSMutableData(bytes: $0.baseAddress!, length: $0.count * MemoryLayout<Float>.size) }
        let input = try ORTValue(tensorData: data, elementType: ORTTensorElementDataType.float, shape: VoiceNet.shape)
        let out = try session.run(withInputs: ["mix_spec": input], outputNames: ["stems_spec"], runOptions: nil)
        guard let value = out["stems_spec"] else { throw AcapellaError.noAnswer }
        let bytes = try value.tensorData()
        guard bytes.length == SongSpectrum.length * MemoryLayout<Float>.size else { throw AcapellaError.noAnswer }
        if voice.count != SongSpectrum.length { voice = [Float](repeating: 0, count: SongSpectrum.length) }
        voice.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: bytes.bytes, count: bytes.length)) }
    }
}

enum AcapellaError: LocalizedError {
    case model(String), noAnswer, memory
    var errorDescription: String? {
        switch self {
        case .model(let why): return "Booth couldn't open the voice model: \(why)"
        case .noAnswer: return "The voice model gave no usable answer."
        case .memory: return "Booth couldn't finish this song. It needs about 4 GB of free memory: close other apps and try again."
        }
    }
}
