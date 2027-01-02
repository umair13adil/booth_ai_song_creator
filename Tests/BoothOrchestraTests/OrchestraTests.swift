import XCTest
@testable import BoothOrchestra

/// The same checks as windows/tests for the orchestra core: plans, the checker, the board, the fallback parts and the audio.
final class OrchestraTests: XCTestCase {
    func testRulePlanIsExactLengthForEveryStyle() {
        for style in OrchestraStyle.allCases {
            for bars in [32, 64, 96, 128] {
                let plan = RulePlanner.plan(OrchestraBrief(style: style, bars: bars))
                XCTAssertEqual(plan.totalBars, min(max(Int((Double(bars) / 8).rounded(.toNearestOrEven)) * 8, 24), 256), "\(style) \(bars)")
                XCTAssertTrue(plan.sections.allSatisfy { $0.bars % 4 == 0 && $0.chords.count == $0.bars })
                XCTAssertFalse(plan.motif.isEmpty)
            }
        }
    }

    func testCheckerFixesLengthCapsAndRange() {
        let p = Phrase(bars: 4, rhythm: "xxxxxxxxxxxxxxxx", degrees: [1, 15, 3], octave: 9, dynamic: 4)
        let c = PhraseChecker.check(p, .brass, bars: 4, energy: 2, role: .support)!
        XCTAssertEqual(c.phrase.rhythm.count, 64)
        let cap = PhraseChecker.cap(.brass, 2, .support)
        for bar in 0..<4 {
            let slice = Array(c.phrase.rhythm)[bar * 16..<(bar + 1) * 16]
            XCTAssertLessThanOrEqual(slice.filter { $0 == "x" || $0 == "X" }.count, cap)
        }
        XCTAssertEqual(c.phrase.dynamic, 1)
        let plan = RulePlanner.plan(OrchestraBrief())
        for n in PhraseChecker.notes(c, .brass, startBar: 1, plan: plan) {
            XCTAssertTrue((34...67).contains(n.midi))
        }
    }

    func testUnreadablePhraseIsNilAndRestIsSilent() {
        XCTAssertNil(PhraseChecker.check(Phrase(bars: 4, rhythm: "...."), .strings, bars: 4, energy: 5, role: .support))
        let rest = PhraseChecker.check(Phrase(bars: 4, rhythm: "x..."), .strings, bars: 4, energy: 5, role: .rest)!
        XCTAssertEqual(rest.hits, 0)
    }

    func testPitchFollowsChord() {
        let d = OrchestraKey(root: 2, minor: true)
        XCTAssertEqual(PhraseChecker.pitch(d, chord: 1, degree: 1, octave: 4), 62)   // D4
        XCTAssertEqual(PhraseChecker.pitch(d, chord: 1, degree: 3, octave: 4), 65)   // F4
        XCTAssertEqual(PhraseChecker.pitch(d, chord: 6, degree: 1, octave: 4), 70)   // Bb4 (VI)
    }

    func testRuleWriterFitsEveryInstrumentAndStyle() {
        for style in OrchestraStyle.allCases {
            for i in Instrument.allCases {
                for e in [0, 3, 6, 10] {
                    for role in [PartRole.lead, .support] {
                        let p = RuleWriter.write(i, bars: 4, energy: e, role: role, holdsMotif: false, motif: [1, 5, 4, 3], seed: e + 1, style: style)
                        XCTAssertEqual(p.rhythm.count, 64, "\(i) \(style) \(e)")
                        XCTAssertNotNil(PhraseChecker.check(p, i, bars: 4, energy: e, role: role), "\(i) \(style) \(e)")
                    }
                }
            }
        }
    }

    func testParsePhraseAndPlan() {
        let json = "Here: {\"rhythm\":\"x...x...x...x...\",\"degrees\":[1,5],\"octave\":3,\"dynamic\":0.6,\"offer_motif\":\"horns\",\"answer_me\":\"none\",\"push_energy\":1}"
        let p = OrchestraPrompts.parsePhrase(json, bars: 1)!
        XCTAssertEqual(p.degrees, [1, 5])
        XCTAssertEqual(p.signals.offerMotif, "horns")
        XCTAssertNil(p.signals.answerMe)
        XCTAssertEqual(p.signals.pushEnergy, 1)

        let plan = """
        {"sections":[{"name":"Intro","bars":8,"energy":2,"chords":[1,6],"lead":["piano"],"rest":["percussion"]},
        {"name":"Peak","bars":16,"energy":9,"chords":[1,6,3,7],"lead":["brass"],"rest":[]},
        {"name":"End","bars":8,"energy":3,"chords":[1],"lead":[],"rest":[]}],"motif":[1,5,4,3]}
        """
        let brief = OrchestraBrief(bars: 32)
        let sp = OrchestraPrompts.parsePlan(plan, brief: brief)!
        XCTAssertEqual(sp.totalBars, 32)
        XCTAssertEqual(sp.sections[0].roleOf(.percussion), .rest)
        XCTAssertEqual(sp.sections[1].roleOf(.brass), .lead)
        XCTAssertEqual(sp.sections[1].chords.count, 16)
    }

    func testBoardCuesAndReflex() {
        let board = ScoreBoard(RulePlanner.plan(OrchestraBrief(bars: 32)))
        let conductor = Conductor(board, writer: nil)
        conductor.tick(1)
        for i in board.band { XCTAssertNotNil(board.phraseAt(i, 1), "\(i)") }
        board.setMuted(.strings, true)
        XCTAssertFalse(board.notesFor(1).contains { $0.instrument == .strings })
        board.give(.timpani, .accent, nowBar: 1)
        XCTAssertTrue(board.notesFor(2).contains { $0.instrument == .timpani && $0.accent && $0.step == 16 })
        XCTAssertEqual(board.phraseStart(2), 5)
        XCTAssertTrue(board.snapshot(.horns, 5).contains("Chords, one per bar"))
    }

    func testBandPlaysWithoutAgentsAndStaysInHeadroom() {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 24))
        let board = ScoreBoard(plan)
        let conductor = Conductor(board, writer: nil)
        let band = OrchestraBand(board, sampleRate: 24000)
        var l = [Float](repeating: 0, count: 512), r = [Float](repeating: 0, count: 512)
        var peak: Float = 0
        // Twelve seconds: the count-in and the first bars.
        for _ in 0..<(24000 * 12 / 512) {
            conductor.tick(band.nextPlanBar)
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in band.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 512) } }
            peak = max(peak, l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)
        }
        XCTAssertGreaterThan(band.currentBar, 0)
        XCTAssertFalse(band.playedNotes.isEmpty)
        XCTAssertGreaterThan(peak, 0.01)
        XCTAssertLessThan(peak, 1)
        conductor.stop()
    }

    func testMidiAndWavExport() throws {
        let notes = [PlayedNote(.strings, bar: 1, step: 0, steps: 4, midi: 50, velocity: 90, accent: false),
                     PlayedNote(.percussion, bar: 1, step: 8, steps: 1, midi: 35, velocity: 100, accent: true)]
        let midi = OrchestraExport.midi(title: "Test", notes, brief: OrchestraBrief())
        XCTAssertEqual(Array(midi.prefix(4)), Array("MThd".utf8))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("booth-orchestra-test.wav")
        try OrchestraExport.saveWav(url, notes, bpm: 100, sampleRate: 22050)
        XCTAssertGreaterThan((try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0, 1000)
        try? FileManager.default.removeItem(at: url)
    }
}
