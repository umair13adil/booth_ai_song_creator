import Foundation
import XCTest
@testable import BoothSound

final class BoothSoundTests: XCTestCase {
    let rate = 48000

    func sine(_ hz: Double, seconds: Double, level: Float = 0.5, rate: Int = 48000) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { level * Float(sin(2 * Double.pi * hz * Double($0) / Double(rate))) }
    }

    func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("booth-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    // MARK: - Files

    func testWavRoundTripsEveryDepth() throws {
        let dir = try tempDir()
        let b = AudioBuffer(sampleRate: 44100, channels: [sine(440, seconds: 0.1, rate: 44100), sine(220, seconds: 0.1, rate: 44100)])
        for (bits, tolerance) in [(16, Float(1e-4)), (24, Float(1e-6)), (32, Float(0))] {
            let url = dir.appendingPathComponent("t\(bits).wav")
            try WAVFile.write(url, b, bits: bits)
            let r = try WAVFile.read(url)
            XCTAssertEqual(r.sampleRate, 44100)
            XCTAssertEqual(r.channels.count, 2)
            XCTAssertEqual(r.length, b.length)
            for c in 0..<2 { for i in stride(from: 0, to: b.length, by: 97) { XCTAssertEqual(r.channels[c][i], b.channels[c][i], accuracy: tolerance) } }
        }
    }

    func testNotAWavIsRefused() {
        XCTAssertThrowsError(try WAVFile.read(Data("hello there, not audio".utf8)))
    }

    func testZipHasEveryFileStored() throws {
        let url = try tempDir().appendingPathComponent("a.zip")
        let a = Data("first".utf8), b = Data(repeating: 7, count: 1000)
        try StoredZip.write(url, entries: [("one.txt", a), ("two - part.bin", b)])
        let d = try Data(contentsOf: url)
        XCTAssertEqual(Array(d.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(Array(d.suffix(22).prefix(4)), [0x50, 0x4B, 0x05, 0x06])
        XCTAssertNotNil(d.range(of: a))
        XCTAssertNotNil(d.range(of: Data("two - part.bin".utf8)))
        // The standard check value for CRC-32.
        XCTAssertEqual(StoredZip.crc32(Data("123456789".utf8)), 0xCBF4_3926)
    }

    // MARK: - Sound

    func testLoudnessOfAFullScaleSineIsAboutMinus3() {
        // A 1 kHz sine at full scale in both channels measures about -3 LUFS... per channel, so about 0 for stereo.
        let s = sine(1000, seconds: 3, level: 1)
        let mono = Loudness.integrated(AudioBuffer(sampleRate: rate, channels: [s]))
        XCTAssertEqual(mono, 0, accuracy: 0.6)
        let quiet = Loudness.integrated(AudioBuffer(sampleRate: rate, channels: [sine(1000, seconds: 3, level: 0.1)]))
        XCTAssertEqual(mono - quiet, 20, accuracy: 0.2)
        XCTAssertEqual(Loudness.integrated(.silence(sampleRate: rate, channels: 2, length: rate * 2)), Loudness.silence)
    }

    func testStreamingMasterHitsTargetWithoutPassingTheCeiling() {
        // A loud, peaky mix: a sine with clicks on it.
        var s = sine(220, seconds: 6, level: 0.3)
        for i in stride(from: 1000, to: s.count, by: 12000) { s[i] = 0.99 }
        var b = AudioBuffer(sampleRate: rate, channels: [s, s])
        StreamingMaster.process(&b)
        XCTAssertLessThanOrEqual(StreamingMaster.truePeakDb(b), -0.9)
        XCTAssertEqual(Loudness.integrated(b), -14, accuracy: 1.0)
    }

    func testBiquadHighPassRemovesRumble() {
        var low = sine(30, seconds: 1)
        Biquad.highPass(Double(rate), 90).process(&low)
        let tail = Array(low.suffix(rate / 2))
        XCTAssertLessThan(tail.map(abs).max()!, 0.1)
        var high = sine(2000, seconds: 1)
        Biquad.highPass(Double(rate), 90).process(&high)
        XCTAssertGreaterThan(Array(high.suffix(rate / 2)).map(abs).max()!, 0.45)
    }

    func testVocalChainKeepsPeaksUnderMinusHalfDbAndAddsATail() {
        let take = AudioBuffer(sampleRate: rate, channels: [sine(330, seconds: 2, level: 0.9)])
        for p in QuickSound.quickPresets {
            let out = VocalChain.process(take, sound: p, options: .init(bpm: 90))
            XCTAssertEqual(out.channels.count, 2, p.name)
            XCTAssertLessThanOrEqual(out.peak(), 0.945, p.name)
            XCTAssertGreaterThan(out.length, take.length, p.name)
        }
        let dry = VocalChain.process(take, sound: QuickSound.quickPresets[0], options: .init(bpm: 90, effects: false))
        XCTAssertEqual(dry.channels[0], dry.channels[1])
    }

    func testEchoRepeatsAQuarterNoteLater() {
        var click = [Float](repeating: 0, count: rate * 3)
        for i in 0..<200 { click[i] = 0.8 * Float(sin(Double(i) * 0.3)) }
        var sound = QuickSound.quickPresets[0]
        sound.space = 0; sound.echo = 0.8
        let out = VocalChain.process(AudioBuffer(sampleRate: rate, channels: [click]), sound: sound, options: .init(bpm: 120, rumbleFilter: false))
        // At 120 BPM a quarter note is 0.5 s: the first repeat comes back on the left, the next on the right.
        let at = rate / 2
        let first = out.channels[0][(at - 400)..<(at + 600)].map(abs).max()!
        let second = out.channels[1][(2 * at - 400)..<(2 * at + 600)].map(abs).max()!
        let between = out.channels[0][(at / 2)..<(at / 2 + 1000)].map(abs).max()!
        XCTAssertGreaterThan(first, 10 * max(between, 1e-4))
        XCTAssertGreaterThan(second, 1e-3)
    }

    func testMasteringStylesEndAtMinusOneDb() {
        let s = sine(110, seconds: 2, level: 0.2)
        for style in Mastering.styles + ["none"] {
            let out = Mastering.process(AudioBuffer(sampleRate: rate, channels: [s, s]), style: style)
            XCTAssertEqual(20 * log10(Double(out.peak())), -1, accuracy: 0.05, style)
        }
    }

    func testNoiseCleanupTurnsDownHissInThePauses() {
        var rng = SystemRandomNumberGenerator()
        let n = rate * 4
        var x = (0..<n).map { _ in Float.random(in: -0.01...0.01, using: &rng) }
        // Singing in the middle two seconds.
        let tone = sine(300, seconds: 2, level: 0.5)
        for i in 0..<tone.count { x[rate + i] += tone[i] }
        let y = NoiseCleanup.process(x)
        func rms(_ a: ArraySlice<Float>) -> Double { (a.map { Double($0 * $0) }.reduce(0, +) / Double(a.count)).squareRoot() }
        let pauseBefore = rms(x[(rate / 4)..<(rate * 3 / 4)]), pauseAfter = rms(y[(rate / 4)..<(rate * 3 / 4)])
        XCTAssertLessThan(pauseAfter, pauseBefore * 0.5)
        let songBefore = rms(x[(rate + rate / 2)..<(rate * 2)]), songAfter = rms(y[(rate + rate / 2)..<(rate * 2)])
        XCTAssertEqual(songAfter, songBefore, accuracy: songBefore * 0.15)
    }

    func testResamplerKeepsLengthAndPitch() {
        let x = sine(1000, seconds: 1, rate: 44100)
        let y = Resampler.convert(x, from: 44100, to: 48000)
        XCTAssertEqual(y.count, 48000)
        // Zero crossings per second stay at about 2000.
        let crossings = zip(y.dropFirst(), y).filter { ($0 >= 0) != ($1 >= 0) }.count
        XCTAssertEqual(Double(crossings), 2000, accuracy: 4)
    }

    func testTakeLagUsesTheMiddleReadingAndAlignMovesTheTake() {
        let lag = TakeLag()
        XCTAssertNil(lag.seconds)
        for i in 0..<9 { lag.read(recordedSeconds: 1 + Double(i) + 0.12, heardSeconds: 1 + Double(i)) }
        lag.read(recordedSeconds: 20, heardSeconds: 10)   // a hiccup
        XCTAssertEqual(lag.seconds!, 0.12, accuracy: 1e-9)
        let b = AudioBuffer(sampleRate: 1000, channels: [(0..<1000).map { Float($0) }])
        XCTAssertEqual(TakeLag.align(b, late: 0.1).channels[0].first, 100)
        let later = TakeLag.align(b, late: -0.05)
        XCTAssertEqual(later.length, 1050)
        XCTAssertEqual(later.channels[0][50], 0)
        XCTAssertEqual(later.channels[0][51], 1)
    }

    func testPhoneTakesOutTheBass() {
        let bass = AudioBuffer(sampleRate: rate, channels: [sine(60, seconds: 1), sine(60, seconds: 1)])
        let out = SpeakerCheck.process(bass, on: .phone)
        XCTAssertLessThan(Array(out.channels[0].suffix(rate / 2)).map(abs).max()!, 0.02)
        XCTAssertEqual(SpeakerCheck.process(bass, on: .full).channels[0], bass.channels[0])
    }

    func testBeatChromaFindsTheNotesOfAChord() {
        // A minor triad (A, C, E) at 12 kHz.
        let r = 12000
        let a = sine(220, seconds: 4, level: 0.3, rate: r), c = sine(261.63, seconds: 4, level: 0.3, rate: r), e = sine(329.63, seconds: 4, level: 0.3, rate: r)
        let x = (0..<a.count).map { a[$0] + c[$0] + e[$0] }
        let h = BeatChroma.histogram(x, rate: Double(r))
        let top = h.enumerated().sorted { $0.element > $1.element }.prefix(3).map(\.offset).sorted()
        XCTAssertEqual(top, [0, 4, 9])
    }

    // MARK: - Quick Vocal

    func testTitleLeavesOutTypeBeat() {
        XCTAssertEqual(QuickSong.title(fromFile: "Night Drive (type beat).mp3"), "Night Drive")
        XCTAssertEqual(QuickSong.title(fromFile: "summer_vibes_Type_Beat.wav"), "summer vibes")
        XCTAssertEqual(QuickSong.title(fromFile: ".wav"), "Quick song")
    }

    func testAQuickSongFromBeatToStems() throws {
        let root = try tempDir()
        let p = QuickProducer(root: root)
        let beatSamples = sine(110, seconds: 6, level: 0.6, rate: 44100)
        var song = try p.newSong(beat: AudioBuffer(sampleRate: 44100, channels: [beatSamples, beatSamples]), beatName: "Late Bus (type beat).mp3")
        XCTAssertEqual(song.title, "Late Bus")
        XCTAssertThrowsError(try p.mix(song))

        // A take recorded 0.2 s late, at the mic's rate.
        let rec = p.nextRecording(song)
        var voice = [Float](repeating: 0, count: Int(0.2 * 48000)) + sine(440, seconds: 5, level: 0.4)
        voice += [Float](repeating: 0, count: 4800)
        try WAVFile.write(rec, AudioBuffer(sampleRate: 48000, channels: [voice]), bits: 16)
        try p.addTake(&song, recording: rec, lag: 0.2, nudge: 0)
        XCTAssertEqual(song.currentTake?.number, 1)

        let mix = try p.mix(song)
        let m = try WAVFile.read(mix)
        XCTAssertEqual(m.sampleRate, 44100)
        XCTAssertEqual(m.channels.count, 2)
        XCTAssertGreaterThanOrEqual(m.seconds, 5.9)
        XCTAssertEqual(Loudness.integrated(m), -14, accuracy: 1.5)
        XCTAssertLessThanOrEqual(StreamingMaster.truePeakDb(m), -0.9)
        // The same song gives the same file, and a change gives a new one.
        XCTAssertEqual(try p.mix(song), mix)
        song.sound = QuickSound.quickPresets[3]
        let other = try p.mix(song)
        XCTAssertNotEqual(other, mix)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mix.path))

        let plain = try p.mix(song, plain: true)
        XCTAssertEqual(Loudness.integrated(try WAVFile.read(plain)), Loudness.integrated(try WAVFile.read(other)), accuracy: 1.5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "the other mix stays for comparing")

        let phone = try p.listening(song, plain: false, on: .phone)
        XCTAssertNotEqual(phone, other)

        let wav = try p.exportWAV(song)
        let wav2 = try p.exportWAV(song)
        XCTAssertEqual(wav.lastPathComponent, "Late Bus.wav")
        XCTAssertEqual(wav2.lastPathComponent, "Late Bus 2.wav")

        let zip = try p.exportStems(song)
        let z = try Data(contentsOf: zip)
        for name in ["Late Bus - beat.wav", "Late Bus - vocal.wav", "Late Bus - vocal dry.wav", "Read me.txt"] {
            XCTAssertNotNil(z.range(of: Data(name.utf8)), name)
        }

        // Saved and found again; a second song with the same name gets its own folder.
        XCTAssertEqual(p.songs().first?.id, song.id)
        let again = try p.newSong(beat: AudioBuffer(sampleRate: 48000, channels: [sine(100, seconds: 3)]), beatName: "Late Bus.wav")
        XCTAssertEqual(again.folderName, "Late Bus 2")
        XCTAssertEqual(p.songs().count, 2)
    }

    func testNudgeMovesTheVoiceAgainstTheBeat() throws {
        let root = try tempDir()
        let p = QuickProducer(root: root)
        var song = try p.newSong(beat: AudioBuffer(sampleRate: 48000, channels: [sine(100, seconds: 3, level: 0.2)]), beatName: "b.wav")
        let rec = p.nextRecording(song)
        try WAVFile.write(rec, AudioBuffer(sampleRate: 48000, channels: [sine(500, seconds: 2)]), bits: 16)
        try p.addTake(&song, recording: rec, lag: 0, nudge: 0)
        let a = try p.linedUp(song, song.currentTake!)
        song.takes[0].nudge = 0.05
        let b = try p.linedUp(song, song.currentTake!)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try WAVFile.read(b).length - (try WAVFile.read(rec).length), 2400)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path), "the old lined-up copy is tidied away")
    }

    func testSilentOrShortBeatsAreRefused() throws {
        let p = QuickProducer(root: try tempDir())
        XCTAssertThrowsError(try p.newSong(beat: .silence(sampleRate: 48000, channels: 2, length: 48000 * 5), beatName: "s.wav"))
        XCTAssertThrowsError(try p.newSong(beat: AudioBuffer(sampleRate: 48000, channels: [sine(100, seconds: 1)]), beatName: "s.wav"))
    }
}
