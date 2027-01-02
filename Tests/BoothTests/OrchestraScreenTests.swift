import BoothOrchestra
import XCTest
@testable import Booth

/// The Orchestra screen's Play, as the button runs it: the audio engine, the band, the conductor and the screen's timer.
@MainActor
final class OrchestraScreenTests: XCTestCase {
    func testPlayPauseAndStop() async throws {
        let model = OrchestraModel()
        model.plan = RulePlanner.plan(OrchestraBrief(style: .epicHybrid, bars: 32))
        model.togglePlay()
        if model.phase != .playing {
            // No sound output on this machine: Booth says so instead of playing.
            XCTAssertNotNil(model.error)
            throw XCTSkip("No audio output here: \(model.error ?? "")")
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        if (model.band?.position ?? 0) == 0 {
            // Build machines often have no speakers that ask for sound; the engine starts but never pulls.
            model.stop()
            throw XCTSkip("This machine's output never asked the band for audio")
        }
        model.give(.timpani, .accent)
        model.energyTurned(9)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        model.togglePlay()          // pause
        XCTAssertTrue(model.paused)
        try await Task.sleep(nanoseconds: 300_000_000)
        model.togglePlay()          // carry on
        try await Task.sleep(nanoseconds: 1_500_000_000)
        // The count-in is two bars; under the race checker the band can take a while to reach the first note.
        var waited = 0
        while (model.band?.currentBar ?? 0) == 0 && waited < 40 { try await Task.sleep(nanoseconds: 500_000_000); waited += 1 }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let played = !(model.band?.playedNotes.isEmpty ?? true)
        model.stop()
        XCTAssertEqual(model.phase, played ? .done : .planned)
        XCTAssertTrue(played, "the composed score played")
    }
}
