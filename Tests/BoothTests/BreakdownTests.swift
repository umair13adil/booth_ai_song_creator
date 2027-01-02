import BoothSound
import XCTest
@testable import Booth

/// Break down a track, ported from the Windows app.
final class BreakdownTests: XCTestCase {
    /// A plain track: a kick on every beat, a snare on 2 and 4 and A minor chords, at `bpm`.
    func beat(bpm: Double, seconds: Double, rate: Int = 44100) -> AudioBuffer {
        let n = Int(seconds * Double(rate))
        var x = [Float](repeating: 0, count: n)
        let beat = 60 / bpm
        var rng = SketchSynth.Rng(7)
        var t0 = 0.0
        var k = 0
        while t0 < seconds {
            let at = Int(t0 * Double(rate))
            for i in 0..<Int(0.25 * Double(rate)) where at + i < n {
                let t = Double(i) / Double(rate)
                x[at + i] += Float(sin(2 * .pi * (55 + 90 * exp(-t / 0.03)) * t) * exp(-t / 0.12) * 0.6)
                if k % 2 == 1 { x[at + i] += Float(rng.next() * exp(-t / 0.06) * 0.25) }
            }
            t0 += beat
            k += 1
        }
        // A minor, then F major, two bars each.
        let bar = 4 * beat
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            let chord: [Double] = Int(t / (2 * bar)) % 2 == 0 ? [220, 261.63, 329.63] : [174.61, 220, 261.63]
            var v = 0.0
            for f in chord { v += sin(2 * .pi * f * t) }
            x[i] += Float(v * 0.06)
        }
        return AudioBuffer(sampleRate: rate, channels: [x, x])
    }

    func testTempoKeyAndBarsOfAPlainBeat() throws {
        let t = try TrackAnalyzer.analyze(beat(bpm: 120, seconds: 32), name: "Test beat")
        XCTAssertEqual(t.bpm, 120, accuracy: 1.5, "heard \(t.bpm)")
        XCTAssertEqual(Double(t.bars), 16, accuracy: 1)
        if let k = t.key { XCTAssert(k == MusicalKey(root: 9, minor: true) || k == MusicalKey(root: 0, minor: false), "heard \(k.longName)") }
        XCTAssertFalse(t.sections.isEmpty)
        XCTAssertEqual(t.sections.first?.startBar, 1)
        XCTAssertEqual(t.sections.map(\.bars).reduce(0, +), t.bars)
        XCTAssertFalse(t.styles.isEmpty)
        XCTAssertFalse(TrackNotes.lines(t).isEmpty)
    }

    func testLayersAddBackToTheTrack() throws {
        let track = beat(bpm: 100, seconds: 6)
        let s = try StemSplitter.split(track)
        for c in 0..<2 {
            var worst: Float = 0
            for i in 0..<track.length { worst = max(worst, abs(s.drums.channels[c][i] + s.bass.channels[c][i] + s.music.channels[c][i] - track.channels[c][i])) }
            XCTAssertLessThan(worst, 1e-4)
        }
        func energy(_ b: AudioBuffer) -> Double { b.channels[0].reduce(0.0) { $0 + Double($1 * $1) } }
        // The chords are held notes: most of them stay out of the drums.
        XCTAssertGreaterThan(energy(s.drums) + energy(s.bass), 0)
        XCTAssertGreaterThan(energy(s.music), 0)
    }

    func testCamelotCodes() {
        XCTAssertEqual(TrackProfile.camelot(MusicalKey(root: 9, minor: true)), "8A")
        XCTAssertEqual(TrackProfile.camelot(MusicalKey(root: 0, minor: false)), "8B")
        XCTAssertEqual(TrackProfile.camelot(MusicalKey(root: 7, minor: false)), "9B")
        XCTAssertEqual(TrackProfile.mixesWith(MusicalKey(root: 9, minor: true)).first, MusicalKey(root: 0, minor: false))
    }

    func profile() -> TrackProfile {
        func sec(_ p: TrackPart, _ name: String, _ start: Int, _ bars: Int, _ e: Double, _ l: String, drums: Bool = true) -> TrackSection {
            TrackSection(part: p, name: name, startBar: start, bars: bars, startSeconds: Double(start - 1) * 2, seconds: Double(bars) * 2,
                         energy: e, letter: l, drums: drums, bass: true)
        }
        return TrackProfile(name: "Night drive", seconds: 192, bpm: 120, tempoConfidence: 0.9, firstBar: 0, bars: 96,
                            key: MusicalKey(root: 9, minor: true),
                            sections: [sec(.intro, "Intro", 1, 16, 0.3, "A", drums: false), sec(.verse, "Verse", 17, 16, 0.6, "B"),
                                       sec(.build, "Build-up", 33, 8, 0.7, "C"), sec(.drop, "Drop", 41, 16, 1, "D"),
                                       sec(.breakdown, "Breakdown", 57, 16, 0.4, "E", drums: false), sec(.drop, "Drop 2", 73, 16, 1, "D"),
                                       sec(.outro, "Outro", 89, 8, 0.3, "A")],
                            layers: TrackLayers(drums: 0.4, bass: 0.3, music: 0.3), groove: TrackGroove(fourOnTheFloor: true, hatsPerBeat: 2, busyness: 2),
                            brightness: 0.6, barsPerChord: 2, barEnergy: [], styles: [StyleGuess(genre: .house, score: 3, why: "A kick on every beat")])
    }

    func testAnInstrumentalShapedLikeTheTrack() {
        let t = profile()
        let p = InspirationPlan.from(t, InspirationChoice())
        let a = p.arrangement
        XCTAssertEqual(a.genre, .house)
        XCTAssertEqual(a.key, t.key)
        XCTAssertEqual(a.totalBars, t.bars)
        XCTAssertEqual(a.drumStyle, .fourFloor)
        var bar = 1
        for s in a.sections { XCTAssertEqual(s.startBar, bar); bar = s.endBar }
        XCTAssertEqual(a.sections.first?.cues?.drumsFromBar, nil)
        XCTAssertFalse(Arranger.drums(a).isEmpty)
        XCTAssert(p.taken.contains { $0.hasPrefix("Tempo: 120") })
    }

    func testFlipItHalvesTheTempoAndTurnsTheKey() {
        let p = InspirationPlan.from(profile(), InspirationChoice(distance: .flip))
        XCTAssertEqual(p.arrangement.exactBPM, 60, accuracy: 0.01)
        XCTAssertEqual(p.arrangement.key, MusicalKey(root: 0, minor: false))
        XCTAssertNotEqual(p.arrangement.genre, .house)
    }

    func testTheShortVersionStopsAfterTheFirstBigPart() {
        let p = InspirationPlan.from(profile(), InspirationChoice(length: .short))
        XCTAssertEqual(p.arrangement.sections.last?.kind, .outro)
        XCTAssertLessThan(p.arrangement.totalBars, 96)
        XCTAssertEqual(p.arrangement.sections.first?.bars, 4)
    }
}
