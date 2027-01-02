import AVFoundation
import BoothOrchestra
import Foundation

/// Plays an OrchestraBand through the Mac's output: one AVAudioSourceNode that asks the band for each buffer, so the
/// band's sample clock is the only clock. Pausing stops the engine; the band waits where it was.
final class OrchestraAudio {
    private var engine: AVAudioEngine?
    private var node: AVAudioSourceNode?
    private var band: OrchestraBand?

    /// The output's own sample rate, so nothing is resampled on the way out.
    static func deviceRate() -> Int {
        let rate = AVAudioEngine().outputNode.outputFormat(forBus: 0).sampleRate
        return rate > 8000 ? Int(rate) : 48000
    }

    func start(_ band: OrchestraBand) throws {
        if let e = engine, self.band === band {
            if !e.isRunning { try e.start() }
            return
        }
        stop()
        let e = AVAudioEngine()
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
        e.attach(node)
        e.connect(node, to: e.mainMixerNode, format: format)
        e.prepare()
        try e.start()
        engine = e
        self.node = node
        self.band = band
    }

    func pause() { engine?.pause() }

    func stop() {
        engine?.stop()
        if let n = node { engine?.detach(n) }
        engine = nil
        node = nil
        band = nil
    }
}

struct OrchestraAudioError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}
