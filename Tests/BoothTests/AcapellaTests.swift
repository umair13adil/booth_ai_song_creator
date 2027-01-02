import BoothSound
import XCTest
@testable import Booth

/// Extract a vocal, ported from the Windows app. The real voice model is a 464 MB download, so these use stand-ins for it.
final class AcapellaTests: XCTestCase {
    /// Hears a fixed share of the song as the voice.
    final class Share: VoiceHearing {
        let share: Float
        var runs = 0
        init(_ share: Float) { self.share = share }
        func run(_ song: [Float], into voice: inout [Float]) throws {
            runs += 1
            voice = song.map { $0 * share }
        }
    }

    func noise(_ n: Int, seed: UInt64) -> [Float] {
        var s = seed
        return (0..<n).map { _ in
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int64(bitPattern: s >> 11) % 2000) / 4000
        }
    }

    func song(seconds: Double) -> AudioBuffer {
        let n = Int(seconds * 44100)
        let l = (0..<n).map { Float(sin(Double($0) * 2 * .pi * 220 / 44100) * 0.4) }
        let r = zip(l, noise(n, seed: 3)).map { $0 * 0.5 + $1 * 0.2 }
        return AudioBuffer(sampleRate: 44100, channels: [l, r])
    }

    func testTheSpectrumGoesBackToTheSameSound() {
        let l = noise(SongSpectrum.samples, seed: 1), r = noise(SongSpectrum.samples, seed: 2)
        var spec = [Float](repeating: 0, count: SongSpectrum.length)
        SongSpectrum.forward(l, r, into: &spec)
        var bl = [Float](), br = [Float]()
        SongSpectrum.back(spec, left: &bl, right: &br)
        XCTAssertEqual(bl.count, SongSpectrum.samples)
        var worst: Float = 0
        for i in 0..<SongSpectrum.samples { worst = max(worst, abs(bl[i] - l[i]), abs(br[i] - r[i])) }
        XCTAssertLessThan(worst, 1e-4)
    }

    func testTheSpectrumKeepsLeftAndRightApart() {
        let l = noise(SongSpectrum.samples, seed: 5), r = [Float](repeating: 0, count: SongSpectrum.samples)
        var spec = [Float](repeating: 0, count: SongSpectrum.length)
        SongSpectrum.forward(l, r, into: &spec)
        let rightPart = spec[(2 * SongSpectrum.bins * SongSpectrum.frames)...]
        XCTAssertLessThan(rightPart.map { abs($0) }.max() ?? 1, 1e-3)
        XCTAssertGreaterThan(spec[0..<(SongSpectrum.bins * SongSpectrum.frames)].map { abs($0) }.max() ?? 0, 0.1)
    }

    func testTheStretchesCoverTheWholeSong() {
        for seconds in [1.0, 7.9, 8.0, 20.5, 61] {
            let n = Int(seconds * 44100), s = VoiceExtractor.starts(n)
            XCTAssertEqual(s.first, -VoiceExtractor.lead)
            XCTAssertGreaterThanOrEqual(s.last! + SongSpectrum.samples, n, "\(seconds) s")
            for (a, b) in zip(s, s.dropFirst()) { XCTAssertEqual(b - a, VoiceExtractor.step) }
        }
    }

    /// Where the stretches overlap, the voice fades from one into the next and comes out at its level in the song.
    func testTheVoiceComesBackJustAsLongAndAtItsLevel() throws {
        let s = song(seconds: 20)
        let net = Share(0.5)
        var reports: [Double] = []
        let v = try VoiceExtractor.extract(s, net: net, progress: { f, _ in reports.append(f) })
        XCTAssertEqual(net.runs, VoiceExtractor.starts(s.length).count)
        XCTAssertEqual(v.length, s.length)
        XCTAssertEqual(reports.last ?? 0, 1, accuracy: 1e-9)
        var worst: Float = 0
        for c in 0..<2 { for i in 0..<s.length { worst = max(worst, abs(v.channels[c][i] - s.channels[c][i] * 0.5)) } }
        XCTAssertLessThan(worst, 1e-3)
        let music = VoiceExtractor.without(s, v)
        XCTAssertEqual(music.channels[0][44100 * 10], s.channels[0][44100 * 10] * 0.5, accuracy: 1e-3)
    }

    func testCancelStops() {
        XCTAssertThrowsError(try VoiceExtractor.extract(song(seconds: 20), net: Share(1), cancelled: { true })) { e in
            XCTAssert(e is CancellationError)
        }
    }

    func testMonoAndOtherRatesArePrepared() {
        let mono = AudioBuffer(sampleRate: 48000, channels: [[Float](repeating: 0.2, count: 48000)])
        let p = VoiceExtractor.prepare(mono)
        XCTAssertEqual(p.sampleRate, 44100)
        XCTAssertEqual(p.channels.count, 2)
        XCTAssertLessThanOrEqual(abs(p.length - 44100), 2)
    }

    func testFilesWithNothingToDoSayWhy() {
        XCTAssertThrowsError(try VoiceExtractor.check(AudioBuffer.silence(sampleRate: 44100, channels: 2, length: 44100 * 3)))
        XCTAssertThrowsError(try VoiceExtractor.check(song(seconds: 0.5)))
        XCTAssertNoThrow(try VoiceExtractor.check(song(seconds: 2)))
    }

    /// The same song again doesn't run the model again.
    func testATakenApartSongIsKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("booth-acapella-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let s = song(seconds: 10)
        var opened = 0
        let first = try Acapellas.takeApart("My song", s, in: root, open: { opened += 1; return Share(0.25) })
        XCTAssertEqual(opened, 1)
        XCTAssert(first.hasVoice)
        for f in [first.songFile, first.voiceFile, first.musicFile] { XCTAssert(FileManager.default.fileExists(atPath: f.path)) }
        let again = try Acapellas.takeApart("My song", s, in: root, open: { opened += 1; return Share(0.25) })
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(again.voice.length, first.voice.length)
        XCTAssertEqual(again.voice.channels[0][44100 * 5], first.voice.channels[0][44100 * 5], accuracy: 1e-6)

        let a = try Acapellas.savePart("My song", again.voice, what: "acapella", in: root)
        let b = try Acapellas.savePart("My song", again.voice, what: "acapella", in: root)
        XCTAssertEqual(a.lastPathComponent, "My song acapella.wav")
        XCTAssertEqual(b.lastPathComponent, "My song acapella 2.wav")
        XCTAssertEqual(try WAVFile.read(a).length, s.length)
        let m = try Acapellas.savePart("My song", again.music, what: "without vocal", m4a: true, in: root)
        XCTAssertEqual(m.pathExtension, "m4a")
        XCTAssertGreaterThan(VoiceModel.size(m), 1000)
    }

    func testASongWithNoSingingSaysSo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("booth-acapella-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let split = try Acapellas.takeApart("Quiet", song(seconds: 3), in: root, open: { Share(0) })
        XCTAssertFalse(split.hasVoice)
    }

    func testTheWavePictureFitsTheScreen() {
        let s = song(seconds: 4)
        let v = AudioBuffer(sampleRate: 44100, channels: s.channels.map { $0.map { $0 * 0.5 } })
        let p = WavePicture.of(s, v, parts: 100)
        XCTAssertEqual(p.song.count, 100)
        XCTAssertEqual(p.song.max() ?? 0, 1, accuracy: 1e-6)
        XCTAssertEqual(p.voice.max() ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(p.seconds, 4, accuracy: 0.001)
    }

    func testTheDownloadCheckReadsTheWholeFile() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("booth-sum-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: f) }
        try Data("abc".utf8).write(to: f)
        XCTAssertEqual(try VoiceModel.digest(f), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// Microsoft's ONNX Runtime, where scripts/fetch-onnxruntime.sh put it. The Mac workflow must have it.
    func runtime() throws -> URL {
        if let l = VoiceNet.library { return l }
        if ProcessInfo.processInfo.environment["BOOTH_NEEDS_ONNXRUNTIME"] == "1" {
            XCTFail("ONNX Runtime isn't in build/onnxruntime. Run scripts/fetch-onnxruntime.sh.")
        }
        throw XCTSkip("ONNX Runtime isn't here; scripts/fetch-onnxruntime.sh fetches it")
    }

    /// A file that isn't a model is refused with words, not a crash.
    func testONNXRuntimeRefusesWhatIsntAModel() throws {
        let lib = try runtime()
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("booth-not-a-model-\(UUID().uuidString).onnx")
        defer { try? FileManager.default.removeItem(at: f) }
        try Data("not a model".utf8).write(to: f)
        XCTAssertThrowsError(try VoiceNet(model: f, library: lib)) { e in
            guard case AcapellaError.model = e else { return XCTFail("\(e)") }
        }
    }

    /// A tiny model with the voice model's input and output names that halves what it hears, run through the same
    /// door as the real one, at the real size.
    func testTheRuntimeRunsAModelAtTheVoiceModelsSize() throws {
        let lib = try runtime()
        let half = "CAgSCmJvb3RoLXRlc3Q6iwEKIQoIbWl4X3NwZWMKBGhhbGYSCnN0ZW1zX3NwZWMiA011bBIEaGFsZioOEAEiBAAAAD9CBGhhbGZaJgoIbWl4X3NwZWMSGgoYCAESFAoDEgFiCgMSAWMKAxIBZgoDEgF0YigKCnN0ZW1zX3NwZWMSGgoYCAESFAoDEgFiCgMSAWMKAxIBZgoDEgF0QgQKABAR"
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("booth-half-\(UUID().uuidString).onnx")
        defer { try? FileManager.default.removeItem(at: f) }
        try Data(base64Encoded: half)!.write(to: f)
        let net = try VoiceNet(model: f, library: lib)
        let song = noise(SongSpectrum.length, seed: 9)
        var voice = [Float]()
        try net.run(song, into: &voice)
        XCTAssertEqual(voice.count, song.count)
        for i in stride(from: 0, to: song.count, by: 997) { XCTAssertEqual(voice[i], song[i] * 0.5, accuracy: 1e-6) }
        // And through the extractor: the voice comes out at half the song.
        let s = self.song(seconds: 9)
        let v = try VoiceExtractor.extract(s, net: net)
        XCTAssertEqual(v.channels[1][44100 * 4], s.channels[1][44100 * 4] * 0.5, accuracy: 1e-3)
    }

    func testWithoutTheRuntimeBoothSaysWhy() {
        XCTAssertThrowsError(try VoiceNet(model: URL(fileURLWithPath: "/nowhere.onnx"), library: nil)) { e in
            guard case AcapellaError.noRuntime = e else { return XCTFail("\(e)") }
            XCTAssertFalse(e.localizedDescription.isEmpty)
        }
    }
}
