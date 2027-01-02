import AVFoundation
import BoothSound
import Foundation
import os

/// Plays a composition on Booth's sketch band while it is still being played: four bars at a time are rendered just
/// ahead of the listener and fed to one AVAudioSourceNode, so playing starts at once and never holds the whole song in
/// memory. Each piece's ringing tail is added into the next one, so the joins can't be heard.
final class ComposePlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private let ring = StereoRing(SketchSynth.rate * 24)
    private let lock = OSAllocatedUnfairLock()
    private var heardFrames = 0
    private var fed = false
    private var ended = false
    private var feeder: Task<Void, Never>?
    private var run = 0
    /// Called on the main thread when the last note has rung out, or when rendering failed.
    var onEnded: (@MainActor () -> Void)?
    var onError: (@MainActor (String) -> Void)?

    /// Seconds heard since the start of what is playing.
    var position: Double { lock.withLock { Double(heardFrames) / Double(SketchSynth.rate) } }

    var isPlaying: Bool { node != nil && engine.isRunning }

    /// Plays bars `fromBar` up to `toBar` (or the end).
    @MainActor
    func play(_ c: Composition, fromBar: Int, toBar: Int?, withTune: Bool) throws {
        stop()
        run += 1
        let me = run
        lock.withLock { heardFrames = 0; fed = false; ended = false }
        ring.clear()
        try startEngine(run: me)
        let ring = self.ring
        feeder = Task.detached(priority: .userInitiated) { [weak self] in
            let a = c.arrangement()
            let notes = c.notes(a)
            let end = min(toBar ?? a.totalBars + 1, a.totalBars + 1)
            let beatFrames = 60 / a.exactBPM * Double(SketchSynth.rate)
            var carry: [[Float]] = [[], []]
            var bar = max(1, fromBar)
            let cancelled: @Sendable () -> Bool = { Task.isCancelled }
            do {
                while bar < end {
                    let to = min(bar + 4, end)
                    let r = try SketchSynth.render(c, notes: notes, fromBar: bar, toBar: to, withTune: withTune, cancelled: cancelled)
                    var piece = r.mix.channels
                    for ch in 0..<2 {
                        if carry[ch].count > piece[ch].count { piece[ch] += [Float](repeating: 0, count: carry[ch].count - piece[ch].count) }
                        for i in carry[ch].indices { piece[ch][i] += carry[ch][i] }
                    }
                    let body = min(piece[0].count, Int((Double(to - 1) * 4 * beatFrames).rounded()) - Int((Double(bar - 1) * 4 * beatFrames).rounded()))
                    try await Self.feed(ring, piece[0], piece[1], 0, body)
                    carry = [Array(piece[0][body...]), Array(piece[1][body...])]
                    bar = to
                }
                try await Self.feed(ring, carry[0], carry[1], 0, carry[0].count)
                if let s = self { s.lock.withLock { s.fed = true } }
            } catch is CancellationError {
            } catch is RenderCancelled {
            } catch {
                let text = "Booth couldn't play your song: \(error.localizedDescription)"
                await MainActor.run { [weak self] in
                    guard let self, self.run == me else { return }
                    self.stop()
                    self.onError?(text)
                }
            }
        }
    }

    /// Puts frames into the ring once there is room for them, a second's worth at a time.
    private static func feed(_ ring: StereoRing, _ l: [Float], _ r: [Float], _ from: Int, _ to: Int) async throws {
        var at = from
        let step = SketchSynth.rate
        while at < to {
            let n = min(step, to - at)
            while ring.waiting + n > ring.capacity - 1024 {
                try await Task.sleep(nanoseconds: 60_000_000)
            }
            try Task.checkCancellation()
            l.withUnsafeBufferPointer { a in
                r.withUnsafeBufferPointer { b in ring.push(a.baseAddress! + at, b.baseAddress! + at, n) }
            }
            at += n
        }
    }

    @MainActor
    private func startEngine(run me: Int) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(SketchSynth.rate), channels: 2) else {
            throw OrchestraAudioError(message: "This Mac's output doesn't take stereo audio.")
        }
        let ring = self.ring
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            let frames = Int(frameCount)
            guard buffers.count >= 2, let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                for b in buffers { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
                return noErr
            }
            let got = ring.pull(l, r, frames)
            if got < frames {
                (l + got).initialize(repeating: 0, count: frames - got)
                (r + got).initialize(repeating: 0, count: frames - got)
            }
            guard let self else { return noErr }
            let finished: Bool = self.lock.withLock {
                self.heardFrames += got
                if self.fed && got < frames && !self.ended { self.ended = true; return true }
                return false
            }
            if finished {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.run == me else { return }
                    MainActor.assumeIsolated {
                        self.stop()
                        self.onEnded?()
                    }
                }
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.node = node
        engine.prepare()
        do { try engine.start() } catch {
            stop()
            throw error
        }
    }

    @MainActor
    func stop() {
        feeder?.cancel()
        feeder = nil
        if engine.isRunning { engine.stop() }
        if let n = node {
            engine.disconnectNodeOutput(n)
            engine.detach(n)
        }
        node = nil
        ring.clear()
    }
}
