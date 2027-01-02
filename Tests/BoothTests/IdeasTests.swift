import BoothSound
import XCTest
@testable import Booth

/// Three ideas for my vocal, ported from the Windows app.
final class IdeasTests: XCTestCase {
    static let fs = 256.0 / 12_000

    /// A vocal sung in bars at `bpm`: each bar holds `notes` (MIDI, one per beat, nil = rest), at `level`.
    static func analysis(bars: [[Int?]], bpm: Double = 90, level: [Float]? = nil, lead: Double = 0) -> VocalAnalysis {
        let beat = 60 / bpm
        let total = lead + Double(bars.count) * 4 * beat + 1
        let n = Int(total / fs)
        var pitch = [Float?](repeating: nil, count: n), energy = [Float](repeating: 0.002, count: n), onset = [Float](repeating: 0, count: n)
        for (b, notes) in bars.enumerated() {
            for (k, note) in notes.enumerated() {
                guard let note else { continue }
                let start = lead + (Double(b) * 4 + Double(k)) * beat
                let f0 = Int(start / fs), f1 = Int((start + beat * 0.9) / fs)
                for f in f0..<min(n, f1) { pitch[f] = Float(note); energy[f] = level?[b] ?? 0.2 }
                if f0 < n { onset[f0] = 1 }
            }
        }
        let voiced = pitch.indices.filter { pitch[$0] != nil }
        return VocalAnalysis(duration: total, voiceStart: Double(voiced.first ?? 0) * fs, voiceEnd: Double((voiced.last ?? 0) + 1) * fs, peak: 0.5,
                             tempos: [.init(bpm: bpm, firstBeat: lead, confidence: 1)], keys: [.init(key: MusicalKey(root: 9, minor: true), score: 0.8)],
                             inTune: 90, frameSeconds: fs, pitch: pitch, energy: energy, onset: onset)
    }

    func testTraitsHearTheLinesTheRangeAndTheBeat() {
        // Four sung bars, a bar's rest, four more: two lines.
        let line: [[Int?]] = [[57, 60, 64, 62], [60, 59, 57, 55], [57, 60, 64, 65], [64, 62, 60, 57]]
        let a = Self.analysis(bars: line + [[nil, nil, nil, nil]] + line)
        let t = VocalTraitsAnalyzer.measure(a)
        XCTAssertEqual(t.phrases.count, 2)
        XCTAssertEqual(t.lowNote, 56, accuracy: 2)
        XCTAssertEqual(t.highNote, 64, accuracy: 2)
        XCTAssertGreaterThan(t.notesPerSecond, 1)
        XCTAssertGreaterThan(t.beatStrength, VocalTraits.steadyBeat, "notes land on the beat")
        XCTAssertFalse(t.freeTime)
        XCTAssertGreaterThan(t.noiseBelowVoiceDb, 20)
    }

    func input(_ t: VocalTraits, free: Bool = false) -> IdeaInput {
        var song = Arrangement.for(.lofi, key: MusicalKey(root: 9, minor: true), bpm: 90)
        song.sections = VocalForm.sections(leadBars: 1, lastSungBar: 17)
        let bars = song.totalBars
        var chords: [ChordFinder.Style: [Chord]] = [:]
        for s in ChordFinder.Style.allCases {
            let pal = ChordFinder.palette(song.key, style: s)
            chords[s] = (0..<bars).map { pal[$0 / 2 % pal.count] }
        }
        return IdeaInput(traits: t, song: song, chords: chords, chordFit: [.follow: 0.6, .simple: 0.55, .rich: 0.5], freeTime: free)
    }

    func traits() -> VocalTraits {
        var t = VocalTraits()
        t.phrases = [Phrase(start: 1, end: 5, levelDb: -20)]
        t.lowNote = 55; t.midNote = 62; t.highNote = 70
        t.notesPerSecond = 2.2; t.longNotes = 0.3; t.dynamicsDb = 9; t.beatStrength = 0.4
        return t
    }

    func testThreeIdeasDifferFromEachOther() {
        let i = input(traits())
        let ideas = IdeaRecommender.three(i, IdeaChoices())
        XCTAssertEqual(ideas.count, 3)
        XCTAssertEqual(ideas.map(\.role), [.closest, .differentFeel, .surprise])
        XCTAssertEqual(Set(ideas.map(\.title)).count, 3, "no two cards share a name")
        XCTAssertEqual(Set(ideas.map(\.id)).count, 3)
        for (a, b) in [(0, 1), (0, 2), (1, 2)] {
            XCTAssertFalse(IdeaRecommender.differences(ideas[a].spec, ideas[b].spec, i).isEmpty)
        }
        XCTAssertNotEqual(ideas[2].spec.genre, ideas[0].spec.genre, "the surprise leaves the genre when it may")
        for idea in ideas {
            XCTAssertEqual(idea.arrangement.key, i.song.key)
            XCTAssertEqual(idea.arrangement.sections, i.song.sections)
            XCTAssertFalse(idea.why.isEmpty)
            XCTAssert(idea.lanes.contains { $0.role == .keys })
        }
        // The same vocal and choices always give the same ideas.
        XCTAssertEqual(IdeaRecommender.three(i, IdeaChoices()).map(\.id), ideas.map(\.id))
    }

    func testALockedGenreHoldsForAllThree() {
        var c = IdeaChoices()
        c.genre = .house
        c.locked = [.genre]
        let ideas = IdeaRecommender.three(input(traits()), c)
        XCTAssertFalse(ideas.isEmpty)
        for idea in ideas { XCTAssertEqual(idea.spec.genre, .house) }
        XCTAssert(ideas[0].why.contains("What you asked for"))
    }

    func testAFreeTimeVocalGetsHeldChordsAndNoDrums() {
        var t = traits()
        t.beatStrength = 0.02
        let ideas = IdeaRecommender.three(input(t, free: true), IdeaChoices())
        XCTAssertFalse(ideas.isEmpty)
        for idea in ideas {
            XCTAssertNil(idea.spec.groove)
            XCTAssert(idea.arrangement.heldKeys)
            XCTAssert(idea.lanes.first { $0.role == .drums }?.muted == true)
        }
    }

    func testMoreLikeThisStaysInTheGenre() {
        let i = input(traits())
        let first = IdeaRecommender.three(i, IdeaChoices())[0]
        let more = IdeaRecommender.moreLike(i, IdeaChoices(), first.spec)
        XCTAssertFalse(more.isEmpty)
        for idea in more {
            XCTAssertEqual(idea.spec.genre, first.spec.genre)
            XCTAssertNotEqual(idea.spec.signature, first.spec.signature)
            XCTAssertEqual(idea.role, .variation)
        }
    }

    func testTheChorusIsTheTuneThatComesBackLouder() {
        let verse: [[Int?]] = [[57, 57, 59, 60], [60, 59, 57, 55], [57, 57, 59, 60], [62, 60, 59, 57]]
        let verse2: [[Int?]] = [[55, 57, 55, 53], [52, 53, 55, 57], [55, 57, 55, 53], [52, 50, 52, nil]]
        let chorus: [[Int?]] = [[64, 67, 69, 67], [64, 62, 64, nil], [64, 67, 69, 72], [71, 69, 67, nil]]
        let bars = verse + chorus + verse2 + chorus
        let loud = (0..<bars.count).map { b -> Float in (4..<8).contains(b) || (12..<16).contains(b) ? 0.5 : 0.15 }
        let bpm = 90.0, bar = 240 / bpm
        let a = Self.analysis(bars: bars, bpm: bpm, level: loud, lead: bar)
        let r = VocalParts.find(a, barSeconds: bar, offset: 0, lead: 1, lastSungBar: 17)
        XCTAssert(r.found)
        let choruses = r.sections.filter { $0.kind == .chorus }
        XCTAssertEqual(choruses.map(\.startBar), [6, 14])
        XCTAssertEqual(r.sections.first?.kind, .intro)
        XCTAssertEqual(r.sections.last?.kind, .outro)
        for k in 1..<r.sections.count { XCTAssertEqual(r.sections[k - 1].endBar, r.sections[k].startBar) }
        // The audition takes in a chorus arriving.
        let w = VocalParts.strongest(a, r.sections, barSeconds: bar, offset: 0)
        XCTAssertEqual(w.length, (24 / bar).rounded() * bar, accuracy: 1e-9)
    }

    func testWhatBoothHearsFollowsTheVoice() {
        var calm = traits()
        calm.notesPerSecond = 0.8; calm.dynamicsDb = 3; calm.longNotes = 0.7
        let h = IdeaBrief.heard(calm, key: MusicalKey(root: 9, minor: true), bpm: 70)
        XCTAssertEqual(h.mood, .sad)
        XCTAssertEqual(h.ambience, .bigHall)
        XCTAssertEqual(h.style, .halfTime)
        var busy = traits()
        busy.notesPerSecond = 4.5; busy.dynamicsDb = 16
        let e = IdeaBrief.heard(busy, key: MusicalKey(root: 0, minor: false), bpm: 128)
        XCTAssertEqual(e.mood, .energetic)
        XCTAssertEqual(e.ambience, .close)
    }

    func testClipsAreMatchedInLoudness() {
        func tone(_ amp: Float) -> AudioBuffer {
            let x = (0..<48000).map { amp * Float(sin(Double($0) * 2 * .pi * 440 / 48000)) }
            return AudioBuffer(sampleRate: 48000, channels: [x, x])
        }
        var clips = [tone(0.05), tone(0.3), tone(0.12)]
        let reach = Loudness.match(&clips)
        let l = clips.map(Loudness.integrated)
        for x in l { XCTAssertEqual(x, reach, accuracy: 0.2) }
        for c in clips { XCTAssertLessThanOrEqual(c.peak(), 0.9) }
    }

    func testIdeasSurviveSaving() throws {
        var s = IdeasState()
        s.traits = traits()
        s.ideas = IdeaRecommender.three(input(traits()), IdeaChoices())
        s.choices.mood = .calm
        let back = try JSONDecoder().decode(IdeasState.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
}
