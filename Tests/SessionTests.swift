import XCTest
@testable import JazzHarmonyCoach
import HarmonyCore

final class SessionTests: XCTestCase {
    @MainActor
    func testDemoRecordsOneTimedTakeWithoutAskingTheCoach() async throws {
        let session = Session(settings: nil)
        XCTAssertEqual(session.tunes.map(\.id), ["ii-v-i"])
        session.toggleDemo()
        XCTAssertTrue(session.isRecording)
        let deadline = ContinuousClock.now + .seconds(7)
        while session.records.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let take = try XCTUnwrap(session.record)
        XCTAssertFalse(session.isRecording)
        XCTAssertEqual(session.records.count, 1)
        XCTAssertEqual(take.events.map(\.symbol), ["Dm7", "G7", "Cmaj7"])
        XCTAssertEqual(take.events.first?.voicing, [50, 57, 60, 65])
        XCTAssertEqual(take.clip.chords.map(\.symbol), ["Dm7", "G7", "Cmaj7"])
        XCTAssertEqual(take.clip.notes.count, 12)
        XCTAssertTrue(take.clip.notes.allSatisfy { $0.velocity == 84 })
        XCTAssertEqual(take.clip.notes.first?.start, 0)
        XCTAssertEqual(take.clip.duration, 2.27, accuracy: 0.35)
        XCTAssertFalse(take.candidates.isEmpty)
        XCTAssertNil(take.coach)
        XCTAssertFalse(take.sending)
        XCTAssertTrue(session.held.isEmpty)
        XCTAssertEqual(session.position, 2)
    }

    @MainActor
    func testRecordingCapturesTimingVelocityAndPedalAndPausesNeverCreateTakes() async throws {
        let session = Session(settings: nil)
        session.receive(60, down: true, velocity: 99)
        session.receive(60, down: false)
        try await Task.sleep(for: .milliseconds(1700))
        XCTAssertTrue(session.records.isEmpty, "Playing without Record must not save a take, even after a pause")

        session.toggleRecording()
        session.receive(62, down: true, velocity: 101)
        session.pedal(true)
        try await Task.sleep(for: .milliseconds(250))
        session.receive(62, down: false)
        session.receive(65, down: true, velocity: 40)
        try await Task.sleep(for: .milliseconds(100))
        session.pedal(false)
        session.toggleRecording()

        let take = try XCTUnwrap(session.record)
        XCTAssertEqual(take.clip.notes.map(\.pitch), [62, 65])
        XCTAssertEqual(take.clip.notes.map(\.velocity), [101, 40])
        XCTAssertEqual(take.clip.notes[0].duration, 0.25, accuracy: 0.12)
        XCTAssertEqual(take.clip.notes[1].start, 0.25, accuracy: 0.12)
        XCTAssertEqual(take.clip.pedal.count, 1)
        XCTAssertEqual(take.request.recording, take.clip)
        XCTAssertNil(take.coach)
    }

    @MainActor
    func testPlayerSeekLightsTheKeysUnderThePlayhead() {
        let player = ClipPlayer()
        let target = ClipPlayer.Target(take: UUID(), part: .coach)
        let clip = CoachSuggestion.sample.clip
        player.seek(target, clip: clip, to: 1.0)
        XCTAssertEqual(player.lit, [43, 53, 57, 59, 64])
        XCTAssertEqual(player.position(of: target), 1.0)
        XCTAssertEqual(player.position(of: .init(take: UUID(), part: .mine)), 0)
        XCTAssertFalse(player.isPlaying)
    }
}
