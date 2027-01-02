import Foundation
import XCTest
@testable import BoothOrchestra

/// The whole score is written before the band plays, and the band plays it without writing more.
final class ComposeTests: XCTestCase {
    func testComposeWritesEveryPhraseWithAgents() async {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 32))
        let board = ScoreBoard(plan)
        let conductor = Conductor(board, writer: SlowWriter())
        await conductor.compose(workers: 6)
        for start in stride(from: 1, through: plan.totalBars, by: board.phraseBars) {
            for i in board.band { XCTAssertTrue(board.has(i, start), "\(i) bar \(start)") }
        }
        XCTAssertEqual(conductor.composedCount, board.band.count * plan.totalBars / board.phraseBars)
        XCTAssertTrue(board.keepsScore)
        let agent = board.band.map { conductor.stats($0).written + conductor.stats($0).repeats }.reduce(0, +)
        XCTAssertGreaterThan(agent, 0, "the agents wrote the score")
    }

    func testComposeByRuleIsImmediate() {
        let plan = RulePlanner.plan(OrchestraBrief(style: .elegy, bars: 24))
        let board = ScoreBoard(plan)
        Conductor(board, writer: nil).composeByRule()
        for i in board.band { XCTAssertNotNil(board.phraseAt(i, plan.totalBars)) }
    }

    func testComposedScoreSurvivesThePerformanceAndPlaysAgain() {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 24))
        let board = ScoreBoard(plan)
        Conductor(board, writer: nil).composeByRule()
        let count = board.phraseCount
        for _ in 0..<2 {
            board.resetLive()
            let band = OrchestraBand(board, sampleRate: 22050)
            var l = [Float](repeating: 0, count: 1024), r = [Float](repeating: 0, count: 1024)
            var guardrail = 0
            while !band.isFinished && guardrail < 4000 {
                l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in band.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 1024) } }
                guardrail += 1
            }
            XCTAssertTrue(band.isFinished)
            XCTAssertFalse(band.playedNotes.isEmpty)
            XCTAssertEqual(board.phraseCount, count, "the band kept the whole score")
        }
    }

    func testKnobPlaysTheScoreSofterWithoutRewriting() {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 16))
        let board = ScoreBoard(plan)
        Conductor(board, writer: nil).composeByRule()
        let bar = plan.totalBars / 2 + 1
        let loud = board.notesFor(bar).map(\.velocity).reduce(0, +)
        board.setEnergy(0)
        let soft = board.notesFor(bar).map(\.velocity).reduce(0, +)
        XCTAssertLessThan(soft, loud)
        board.setEnergy(nil)
        XCTAssertEqual(board.notesFor(bar).map(\.velocity).reduce(0, +), loud)
    }

    func testCueRewritesOnlyToTheSectionEnd() {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 32))
        let board = ScoreBoard(plan)
        let conductor = Conductor(board, writer: nil)
        conductor.composeByRule()
        conductor.rewrite(from: 2, through: 8, only: .brass)
        XCTAssertFalse(board.has(.brass, 1))
        XCTAssertFalse(board.has(.brass, 5))
        XCTAssertTrue(board.has(.brass, 9))
        XCTAssertTrue(board.has(.strings, 1))
    }

    /// The band starts on the first rows while the rest is still written; the reflex covers any gap, nothing is trimmed.
    func testBandPlaysWhileTheScoreIsStillWritten() async {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 24))
        let board = ScoreBoard(plan)
        let conductor = Conductor(board, writer: SlowWriter())
        let composing = Task.detached { await conductor.compose(workers: 3) }
        while !board.band.allSatisfy({ board.has($0, 1) }) { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(conductor.isComposing)
        let band = OrchestraBand(board, sampleRate: 22050)
        let run = Task.detached { await conductor.run { band.nextPlanBar } }
        var l = [Float](repeating: 0, count: 1024), r = [Float](repeating: 0, count: 1024)
        var k = 0
        while !band.isFinished && k < 20000 {
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in band.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 1024) } }
            k += 1
            if k % 8 == 0 { try? await Task.sleep(nanoseconds: 2_000_000) }
        }
        await composing.value
        conductor.stop()
        run.cancel()
        XCTAssertTrue(band.isFinished)
        XCTAssertFalse(band.playedNotes.isEmpty)
        for start in stride(from: 1, through: plan.totalBars, by: board.phraseBars) {
            for i in board.band { XCTAssertTrue(board.has(i, start), "\(i) bar \(start)") }
        }
    }
}
