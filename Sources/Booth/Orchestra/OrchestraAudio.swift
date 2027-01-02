import AVFoundation
import BoothOrchestra
import Foundation

/// Plays an OrchestraBand through the Mac's output: one AVAudioSourceNode that asks the band for each buffer, so the
/// band's sample clock is the only clock. Pausing pauses the engine; the band waits where it was.
///
/// One engine lives as long as this object. Reading the output's format from an engine that is released on the same
/// line crashes inside AVFAudio, so the rate is always read from this engine.
final class OrchestraAudio {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private var band: OrchestraBand?

    /// The output's own sample rate, so nothing is resampled on the way out.
    var deviceRate: Int {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        return rate > 8000 ? Int(rate) : 48000
    }

    func start(_ band: OrchestraBand) throws {
        if node != nil, self.band === band {
            if !engine.isRunning { try engine.start() }
            return
        }
        stop()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(band.sampleRate), channels: 2) else {
            throw OrchestraAudioError(message: "This Mac's output doesn't take stereo audio.")
        }
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            guard buffers.count >= 2, let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                for b in buffers { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
                return noErr
            }
            band.render(left: l, right: r, frames: frames)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.node = node
        self.band = band
        engine.prepare()
        do { try engine.start() } catch {
            stop()
            throw error
        }
    }

    func pause() { engine.pause() }

    func stop() {
        if engine.isRunning { engine.stop() }
        if let n = node {
            engine.disconnectNodeOutput(n)
            engine.detach(n)
        }
        node = nil
        band = nil
    }
}

struct OrchestraAudioError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}
