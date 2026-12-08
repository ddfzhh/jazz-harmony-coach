import XCTest
@testable import JazzHarmonyCoach

final class SessionTests: XCTestCase {
    @MainActor
    func testDemoRecordsOneTimedPhraseAndOffersOfflineCoaching() async throws {
        let session = Session(settings: nil)
        XCTAssertEqual(session.tunes.map(\.id), ["ii-v-i"])
        session.toggleDemo()
        let deadline = ContinuousClock.now + .seconds(7)
        while session.records.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let phrase = try XCTUnwrap(session.record)
        XCTAssertEqual(session.records.count, 1)
        XCTAssertEqual(phrase.events.map(\.symbol), ["Dm7", "G7", "Cmaj7"])
        XCTAssertEqual(phrase.events.first?.voicing, [50, 57, 60, 65])
        XCTAssertTrue(phrase.events.allSatisfy { $0.duration > 0 })
        XCTAssertEqual(phrase.events.map(\.start), phrase.events.map(\.start).sorted())
        XCTAssertFalse(phrase.candidates.isEmpty)
        XCTAssertTrue(session.held.isEmpty)
        XCTAssertEqual(session.position, 2)
    }
}
