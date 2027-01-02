import AVFoundation
import BoothTune
import Foundation
import os

/// Stereo sound passed from one audio thread to another, in memory made once. Old sound is dropped when the reader
/// falls behind, so what comes out stays as close to the singer as it can.
final class StereoRing: @unchecked Sendable {
    private let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
    let capacity: Int
    private var write = 0, read = 0
    private let lock = OSAllocatedUnfairLock()

    init(_ capacity: Int) {
        self.capacity = capacity
        l = .allocate(capacity: capacity); l.initialize(repeating: 0, count: capacity)
        r = .allocate(capacity: capacity); r.initialize(repeating: 0, count: capacity)
    }
    deinit { l.deallocate(); r.deallocate() }

    func push(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) {
        lock.lock()
        for i in 0..<n { let k = (write + i) % capacity; l[k] = a[i]; r[k] = b[i] }
        write += n
        if write - read > capacity { read = write - capacity }
        lock.unlock()
    }

    /// Up to `n` frames; returns how many there were. With `keep` frames more than asked for waiting, the oldest are skipped.
    func pull(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, _ n: Int, keep: Int = .max) -> Int {
        lock.lock()
        if write - read > n + keep { read = write - n - keep }
        let got = min(n, write - read)
        for i in 0..<got { let k = (read + i) % capacity; a[i] = l[k]; b[i] = r[k] }
        read += got
        lock.unlock()
        return got
    }

    var waiting: Int { lock.lock(); defer { lock.unlock() }; return write - read }
    func clear() { lock.lock(); read = write; lock.unlock() }
}

/// The live tuner's sound: the Mac's mic into the voice changer, out to the headphones as it's sung. The mic's own
/// sample rate runs the voice; the Mac's mixer takes it to the output's rate. A take can be kept while singing: as it
/// was heard, and as it was sung.
final class LiveTuneAudio: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var sink: AVAudioSinkNode?
    private var source: AVAudioSourceNode?
    private var changer: LiveChanger?
    private let out = StereoRing(16384)
    private let heardTake = StereoRing(48000 * 6), sungTake = StereoRing(48000 * 6)
    private let scratchL = UnsafeMutablePointer<Float>.allocate(capacity: 4096), scratchR = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    private let mono = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    private let lock = OSAllocatedUnfairLock()
    private var peakValue: Float = 0
    private var recording = false
    private var volumeValue: Float = 1
    private(set) var rate = 48000

    deinit { scratchL.deallocate(); scratchR.deallocate(); mono.deallocate() }

    var volume: Float {
        get { lock.withLock { volumeValue } }
        set { lock.withLock { volumeValue = min(max(newValue, 0), 1) } }
    }
    var isRecording: Bool {
        get { lock.withLock { recording } }
        set { lock.withLock { recording = newValue } }
        }
    var running: Bool { engine.isRunning }
    var sung: Double { changer?.sung ?? .nan }
    var heard: Double { changer?.heard ?? .nan }

    /// The loudest the mic has been since the last look, 0 to 1.
    func takePeak() -> Float { lock.withLock { let p = peakValue; peakValue = 0; return p } }

    /// How far behind the singer the voice comes out, in ms: the changer's own hold-up, the buffer between the two
    /// threads, and what the Mac reports for its input and output.
    var delayMs: Double {
        let voice = (changer?.delay ?? 0) * 1000
        let queue = Double(out.waiting) / Double(rate) * 1000
        let system = (engine.inputNode.presentationLatency + engine.outputNode.presentationLatency) * 1000
        return voice + queue + system
    }

    func use(_ s: LiveSettings) { changer?.use(s) }

    func start(_ s: LiveSettings) throws {
        stop()
        let input = engine.inputNode
        let inFormat = input.inputFormat(forBus: 0)
        guard inFormat.sampleRate > 8000, inFormat.channelCount > 0 else { throw TuneError("Booth can't hear a microphone on this Mac. Plug one in, or pick it under System Settings › Sound.") }
        rate = Int(inFormat.sampleRate)
        let changer = LiveChanger(s, rate: rate)
        self.changer = changer
        out.clear()
        guard let outFormat = AVAudioFormat(standardFormatWithSampleRate: inFormat.sampleRate, channels: 2) else { throw TuneError("This Mac's output doesn't take stereo audio.") }

        let sink = AVAudioSinkNode { [unowned self] _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            guard let first = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            var done = 0
            let total = Int(frameCount)
            let rec = self.isRecording
            while done < total {
                let n = min(4096, total - done)
                var p: Float = 0
                for i in 0..<n { let v = first[done + i]; self.mono[i] = v; p = max(p, abs(v)) }
                changer.process(self.mono, self.scratchL, self.scratchR, n)
                self.out.push(self.scratchL, self.scratchR, n)
                if rec {
                    self.heardTake.push(self.scratchL, self.scratchR, n)
                    self.sungTake.push(self.mono, self.mono, n)
                }
                self.lock.withLock { self.peakValue = max(self.peakValue, p) }
                done += n
            }
            return noErr
        }
        let source = AVAudioSourceNode(format: outFormat) { [unowned self] _, _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            let n = Int(frameCount)
            guard buffers.count >= 2, let l = buffers[0].mData?.assumingMemoryBound(to: Float.self), let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                for b in buffers { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
                return noErr
            }
            // Never more than a few ms waiting: a voice that lags feels like singing in a cave.
            let got = self.out.pull(l, r, n, keep: Int(Double(self.rate) * 0.006))
            for i in got..<n { l[i] = 0; r[i] = 0 }
            let v = self.volume
            if v < 0.999 { for i in 0..<got { l[i] *= v; r[i] *= v } }
            return noErr
        }
        engine.attach(sink)
        engine.attach(source)
        engine.connect(input, to: sink, format: inFormat)
        engine.connect(source, to: engine.mainMixerNode, format: outFormat)
        self.sink = sink
        self.source = source
        engine.prepare()
        do { try engine.start() } catch {
            stop()
            throw TuneError("Booth couldn't start the live tuner: \(error.localizedDescription)")
        }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        if let s = sink { engine.disconnectNodeInput(s); engine.detach(s) }
        if let s = source { engine.disconnectNodeOutput(s); engine.detach(s) }
        sink = nil
        source = nil
        isRecording = false
    }

    /// Takes what was recorded since the last call: as heard (stereo) and as sung (mono).
    func drainTake(_ heard: inout [Float], _ heardR: inout [Float], _ sung: inout [Float]) {
        var l = [Float](repeating: 0, count: 8192), r = l, s = l, s2 = l
        while true {
            let n = l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in heardTake.pull(lp.baseAddress!, rp.baseAddress!, 8192) } }
            if n == 0 { break }
            heard += l[0..<n]; heardR += r[0..<n]
        }
        while true {
            let n = s.withUnsafeMutableBufferPointer { a in s2.withUnsafeMutableBufferPointer { b in sungTake.pull(a.baseAddress!, b.baseAddress!, 8192) } }
            if n == 0 { break }
            sung += s[0..<n]
        }
    }
}
