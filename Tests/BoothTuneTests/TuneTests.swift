import BoothSound
import Foundation
import XCTest
@testable import BoothTune

/// A sung-like tone: a fundamental with a few harmonics and a little vibrato, at `midi` for each stretch.
func voice(_ notes: [(midi: Double, seconds: Double)], rate: Int = 44100, vibrato: Double = 0.15) -> [Float] {
    var x: [Float] = []
    var phase = 0.0
    var t = 0.0
    for n in notes {
        let count = Int(n.seconds * Double(rate))
        for i in 0..<count {
            let env = min(1, Double(i) / (0.02 * Double(rate)), Double(count - i) / (0.02 * Double(rate)))
            let m = n.midi + vibrato * sin(2 * .pi * 5.5 * t)
            let f = 440 * pow(2, (m - 69) / 12)
            phase += 2 * .pi * f / Double(rate)
            let s = sin(phase) + 0.5 * sin(2 * phase) + 0.3 * sin(3 * phase) + 0.15 * sin(4 * phase)
            x.append(Float(0.25 * env * s))
            t += 1 / Double(rate)
        }
        x += [Float](repeating: 0, count: Int(0.08 * Double(rate)))
    }
    return x
}

final class TuneTests: XCTestCase {
    func testPitchTrackFindsTheNote() {
        let x = voice([(69, 1.0)], vibrato: 0)
        let p = PitchTrack.of(AudioBuffer(sampleRate: 44100, channels: [x]))
        let voiced = p.midi.filter { !$0.isNaN }
        XCTAssertGreaterThan(voiced.count, 150)
        let mid = voiced.sorted()[voiced.count / 2]
        XCTAssertEqual(Double(mid), 69, accuracy: 0.1)
    }

    func testNotesAreSplitAndGoToTheScale() {
        // C major: D sung 30 cents flat, then E sung 40 cents sharp, then G.
        let x = voice([(61.7, 0.6), (64.4, 0.6), (67, 0.6)])
        let p = PitchTrack.of(AudioBuffer(sampleRate: 44100, channels: [x]))
        let notes = VoiceTuner.notes(p, TuneContext(key: TuneKey(root: 0, minor: false), strict: true))
        XCTAssertEqual(notes.map(\.target), [62, 64, 67])
    }

    func testTakeIsTunedTowardsTheNote() throws {
        // A 35 cents sharp, in C major with every note going to the scale: it should come out on A.
        let x = voice([(69.35, 1.2)], vibrato: 0.05)
        let take = try VocalTake.listen(AudioBuffer(sampleRate: 44100, channels: [x]))
        var s = TuneLook.all[2].on(TuneSettings(key: TuneKey(root: 0, minor: false)))   // Robot: all the way, at once
        s.strict = true
        let out = try take.render(s)
        XCTAssertEqual(out.length, take.audio.length)
        let after = PitchTrack.of(out).midi.filter { !$0.isNaN }.sorted()
        let before = take.pitch.midi.filter { !$0.isNaN }.sorted()
        let a = Double(after[after.count / 2]), b = Double(before[before.count / 2])
        XCTAssertEqual(b, 69.35, accuracy: 0.12)
        XCTAssertEqual(a, 69, accuracy: 0.12, "tuned onto A")
        XCTAssertLessThan(VoiceTuner.centsOff(take.notes(s)) ?? 0, 60)
    }

    func testHarmonyAndFinishMakeStereo() throws {
        let x = voice([(64, 0.7), (67, 0.7)])
        let take = try VocalTake.listen(AudioBuffer(sampleRate: 44100, channels: [x]))
        var s = TuneLook.all[0].on(TuneSettings(key: TuneKey(root: 0, minor: false)))
        s.harmony = .both
        s.finish = "Clean Pop"
        let out = try take.render(s)
        XCTAssertEqual(out.channels.count, 2)
        XCTAssertGreaterThan(out.peak(), 0.05)
        XCTAssertLessThanOrEqual(out.peak(), 0.95)
    }

    func testFixMovesOneNote() throws {
        let x = voice([(64, 1.4)], vibrato: 0)
        let take = try VocalTake.listen(AudioBuffer(sampleRate: 44100, channels: [x]))
        var s = TuneSettings(key: TuneKey(root: 0, minor: false))
        let n = take.notes(s)[0]
        s.fixes[n.from] = NoteFix(note: 65)
        XCTAssertEqual(take.notes(s)[0].target, 65)
        let after = PitchTrack.of(try take.render(s)).midi.filter { !$0.isNaN }.sorted()
        XCTAssertEqual(Double(after[after.count / 2]), 65, accuracy: 0.15)
    }

    func testFindsTheKey() throws {
        // A G major line that ends at home.
        let x = voice([(67, 0.4), (71, 0.4), (74, 0.4), (72, 0.4), (71, 0.4), (69, 0.4), (66, 0.4), (67, 0.8)], vibrato: 0)
        let take = try VocalTake.listen(AudioBuffer(sampleRate: 44100, channels: [x]))
        XCTAssertEqual(take.key, TuneKey(root: 7, minor: false))
    }

    func testSilenceAndShortAreRefused() {
        XCTAssertThrowsError(try VocalTake.listen(AudioBuffer(sampleRate: 44100, channels: [[Float](repeating: 0, count: 44100 * 2)])))
        XCTAssertThrowsError(try VocalTake.listen(AudioBuffer(sampleRate: 44100, channels: [voice([(60, 0.3)])])))
    }
}

final class LiveTuneTests: XCTestCase {
    /// Runs a tone through the live voice in blocks, the way the mic would, and returns what came out.
    func run(_ x: [Float], _ s: LiveSettings, rate: Int = 48000) -> (out: [Float], voice: LiveChanger) {
        let v = LiveChanger(s, rate: rate)
        var out = [Float](repeating: 0, count: x.count), right = out
        var i = 0
        x.withUnsafeBufferPointer { xp in
            out.withUnsafeMutableBufferPointer { op in
                right.withUnsafeMutableBufferPointer { rp in
                    while i < x.count {
                        let n = min(512, x.count - i)
                        v.process(xp.baseAddress! + i, op.baseAddress! + i, rp.baseAddress! + i, n)
                        i += n
                    }
                }
            }
        }
        return (out, v)
    }

    func testLiveTunerPullsASharpNoteIn() {
        var s = LiveSettings(sound: LiveSound.voices[0])
        s.tune = 1
        s.notes = VoiceScale.all[0].from(0)   // C major
        // Stop while the note is still sung, so the last look is on it.
        let x = Array(voice([(69.4, 1.5)], rate: 48000, vibrato: 0).dropLast(48000 / 5))
        let (out, v) = run(x, s)
        XCTAssertEqual(v.heard, 69, accuracy: 0.05, "heard on A")
        XCTAssertEqual(v.sung, 69.4, accuracy: 0.15)
        // What came out is on A too.
        let tail = Array(out[(out.count - 48000 * 9 / 10)..<(out.count - 48000 / 10)])
        let p = PitchTrack.of(AudioBuffer(sampleRate: 48000, channels: [tail])).midi.filter { !$0.isNaN }.sorted()
        XCTAssertFalse(p.isEmpty)
        XCTAssertEqual(Double(p[p.count / 2]), 69, accuracy: 0.15)
        XCTAssertLessThan(v.delay, 0.02, "held up by about one vibration")
    }

    func testEverySoundRunsAndStaysUnderTheLimit() {
        let x = voice([(60, 0.5), (64, 0.5)], rate: 48000)
        for sound in LiveSound.all {
            var s = LiveSettings(sound: sound)
            s.notes = VoiceScale.all[0].from(0)
            let (out, _) = run(x, s)
            let peak = out.reduce(Float(0)) { max($0, abs($1)) }
            XCTAssertTrue(out.allSatisfy { $0.isFinite }, sound.name)
            XCTAssertLessThanOrEqual(peak, 0.9, sound.name)
            XCTAssertGreaterThan(peak, 0.01, sound.name)
        }
    }

    func testOwnVoiceWithNoTuningPassesStraightThrough() {
        var s = LiveSettings(sound: LiveSound.voices[0])
        s.tune = 0
        let x = voice([(62, 0.5)], rate: 48000)
        let (_, v) = run(x, s)
        XCTAssertEqual(v.delay, 0)
    }
}
