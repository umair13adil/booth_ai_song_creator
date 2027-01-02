import Foundation
import XCTest
@testable import BoothOrchestra

/// A stand-in for the local model: answers after a short wait, the way a busy llama-server would.
final class SlowWriter: PhraseWriter, @unchecked Sendable {
    func write(_ instrument: Instrument, palette: OrchestraPalette, board: String, bars: Int) async -> AgentAnswer<Phrase> {
        try? await Task.sleep(nanoseconds: UInt64.random(in: 5_000_000...60_000_000))
        let p = RuleWriter.write(instrument, bars: bars, energy: Int.random(in: 0...10), role: .support, holdsMotif: false, motif: [1, 5, 4, 3],
                                 seed: Int.random(in: 1...100))
        var q = p
        q.signals = PhraseSignals(offerMotif: Instrument.allCases.randomElement()?.id, answerMe: Instrument.allCases.randomElement()?.id,
                                  pushEnergy: Int.random(in: -1...1))
        return AgentAnswer(value: q, seconds: 0.03, tokensOut: 40, error: nil)
    }
}

/// The app's threads at once: the audio thread rendering, the agents writing, and the screen reading and cueing.
final class OrchestraStressTests: XCTestCase {
    func testPlaybackWithAgentsAndControlsTogether() async {
        let plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 32))
        let board = ScoreBoard(plan)
        let conductor = Conductor(board, writer: SlowWriter())
        let band = OrchestraBand(board, sampleRate: 48000)
        let done = DispatchSemaphore(value: 0)
        let audio = Thread {
            var l = [Float](repeating: 0, count: 512), r = [Float](repeating: 0, count: 512)
            // About 40 seconds of music, as fast as it renders.
            for _ in 0..<(48000 * 40 / 512) {
                l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in band.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 512) } }
                usleep(300)
            }
            done.signal()
        }
        audio.start()
        let run = Task.detached {
            await conductor.rehearse(limit: 0.5)
            await conductor.run { band.nextPlanBar }
        }
        // The screen: 30 looks a second, plus cues, mutes and jumps.
        var k = 0
        while done.wait(timeout: .now()) == .timedOut {
            k += 1
            _ = band.drainStarted()
            _ = band.tap.envelope(360)
            _ = band.beat
            for i in Instrument.allCases {
                _ = band.level(i)
                _ = conductor.stats(i)
                _ = board.phraseAt(i, max(1, band.currentPlanBar))
            }
            if k % 20 == 0 { board.give(Instrument.allCases.randomElement()!, Cue.allCases.randomElement()!, nowBar: max(1, band.currentPlanBar)) }
            if k % 45 == 0 { conductor.rewrite(from: band.nextPlanBar + 1) }
            if k % 60 == 0 { board.setEnergy(Int.random(in: 0...10)) }
            // A jump past the last phrase edge ends the piece, so the jumps stay inside it.
            if k % 70 == 0 { band.jump(to: Int.random(in: 1...(plan.totalBars - 8))) }
            if k % 33 == 0 { board.setMuted(.strings, k % 66 == 0) }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        conductor.stop()
        run.cancel()
        XCTAssertFalse(band.playedNotes.isEmpty)
    }
}
