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
        XCTAssertEqual(take.request.recording, take.clip, "The quantized take is both shown and sent by default")
        XCTAssertTrue(take.quantizeOn)
        XCTAssertTrue(take.clip.notes.allSatisfy { $0.velocity == 84 })
        XCTAssertEqual(take.clip.notes.first?.start, 0)
        XCTAssertEqual(take.clip.duration, 2.27, accuracy: 0.35)
        XCTAssertFalse(take.candidates.isEmpty)
        XCTAssertTrue(take.thread.isEmpty)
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
        XCTAssertEqual(take.original.notes.map(\.pitch), [62, 65])
        XCTAssertEqual(take.original.notes.map(\.velocity), [101, 40])
        XCTAssertEqual(take.original.notes[0].duration, 0.25, accuracy: 0.12)
        XCTAssertEqual(take.original.notes[1].start, 0.25, accuracy: 0.12)
        XCTAssertEqual(take.original.pedal.count, 1)
        XCTAssertEqual(take.request.recording, take.sentClip)
        XCTAssertEqual(take.clip.notes.map(\.velocity), [101, 40], "Quantizing keeps velocities")
        XCTAssertTrue(take.thread.isEmpty)
    }

    @MainActor
    func testPlayerSeekLightsTheKeysUnderThePlayhead() {
        let player = ClipPlayer()
        let target = ClipPlayer.Target(take: UUID(), part: .version(UUID()))
        let clip = CoachSuggestion.sample.clip
        player.seek(target, clip: clip, to: 1.0)
        XCTAssertEqual(player.lit, [43, 53, 57, 59, 64])
        XCTAssertEqual(player.position(of: target), 1.0)
        XCTAssertEqual(player.position(of: .init(take: UUID(), part: .mine)), 0)
        XCTAssertFalse(player.isPlaying)
    }

    @MainActor
    private func sessionWithTake(replies: [String]) async throws -> (Session, UUID, () -> [[ChatMessage]]) {
        var queue = replies
        var seen: [[ChatMessage]] = []
        let session = Session(settings: nil, service: { _, thread in
            seen.append(thread)
            let suggestion = try CoachSuggestion.parse(queue.removeFirst(), textOnly: true)
            return CoachReply(suggestion: suggestion, usedResponseFormat: true, attempts: 1)
        })
        session.startRecording()
        session.receive(60, down: true)
        try await Task.sleep(for: .milliseconds(120))
        session.receive(60, down: false)
        session.stopRecording()
        return (session, try XCTUnwrap(session.record).id, { seen })
    }

    @MainActor
    private func settle(_ session: Session) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while session.record?.sending != false && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(session.record?.sending, false)
    }

    @MainActor
    func testChatThreadKeepsEveryVersionAndTextOnlyAnswersMakeNoClip() async throws {
        let version = String(decoding: try JSONEncoder().encode(CoachSuggestion.sample), as: UTF8.self)
        let bluesy = String(decoding: try JSONEncoder().encode(CoachSuggestion.sampleBluesy), as: UTF8.self)
        let (session, id, seen) = try await sessionWithTake(replies: [
            version, bluesy, "The tritone sub swaps G7 for Db7 because both share B and F.",
            #"{"advice": "Short answer.", "chords": [], "notes": []}"#])
        session.send(id)
        try await settle(session)
        session.say(id, "Make it more bluesy")
        try await settle(session)
        session.say(id, "Why a tritone sub?")
        try await settle(session)
        session.say(id, "   ")  // blank messages are ignored
        session.say(id, "And briefly?")
        try await settle(session)

        let thread = try XCTUnwrap(session.record).thread
        XCTAssertEqual(thread.map(\.role), [.user, .assistant, .user, .assistant, .user, .assistant, .user, .assistant])
        XCTAssertEqual(thread.map(\.version), [nil, 1, nil, 2, nil, nil, nil, nil])
        XCTAssertEqual(thread[1].suggestion, CoachSuggestion.sample)
        XCTAssertEqual(thread[3].suggestion, CoachSuggestion.sampleBluesy)
        XCTAssertNil(thread[5].suggestion, "A text-only answer is a message without a clip")
        XCTAssertEqual(thread[5].text, "The tritone sub swaps G7 for Db7 because both share B and F.")
        XCTAssertNil(thread[7].suggestion)
        XCTAssertEqual(session.record?.latestVersion, CoachSuggestion.sampleBluesy)
        XCTAssertEqual(seen().map(\.count), [1, 3, 5, 7], "Each request carries the whole conversation so far")
    }

    @MainActor
    func testFailedReplyKeepsTheStudentsMessageAndRetryRepeatsIt() async throws {
        var calls = 0
        let session = Session(settings: nil, service: { _, _ in
            calls += 1
            if calls == 1 { throw SuggestionError.noJSON }
            return CoachReply(suggestion: CoachSuggestion.sample, usedResponseFormat: false, attempts: 2)
        })
        session.startRecording()
        session.receive(60, down: true)
        session.receive(60, down: false)
        session.stopRecording()
        let id = try XCTUnwrap(session.record).id
        session.say(id, "another version please")
        try await settle(session)
        XCTAssertEqual(session.record?.thread.map(\.role), [.user])
        XCTAssertEqual(session.record?.status, SuggestionError.noJSON.errorDescription)
        session.retry(id)
        try await settle(session)
        XCTAssertEqual(session.record?.thread.map(\.role), [.user, .assistant])
        XCTAssertEqual(session.record?.status, "")
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testTempoOverrideQuantizeToggleAndViewSwitchChangeWhatIsShownAndSent() async throws {
        let session = Session(settings: nil, service: { _, _ in
            CoachReply(suggestion: CoachSuggestion(advice: "ok", chords: [], notes: []), usedResponseFormat: true, attempts: 1)
        })
        session.startRecording()
        session.receive(60, down: true)
        try await Task.sleep(for: .milliseconds(180))
        session.receive(60, down: false)
        session.receive(64, down: true)
        try await Task.sleep(for: .milliseconds(180))
        session.receive(64, down: false)
        session.stopRecording()
        var take = try XCTUnwrap(session.record)
        let id = take.id
        XCTAssertTrue(take.quantizeOn && take.showQuantized)
        XCTAssertEqual(take.bpm, take.estimatedBPM)
        let eighth = 30 / take.bpm
        XCTAssertTrue(take.clip.notes.allSatisfy { ($0.start / eighth).rounded() * eighth - $0.start < 0.001 })

        session.setBPM(id, 60)
        take = try XCTUnwrap(session.record)
        XCTAssertEqual(take.bpm, 60)
        XCTAssertEqual(take.request.tempo, TempoSetting(bpm: 60, quantized: true))
        XCTAssertTrue(take.clip.notes.allSatisfy { abs($0.start / 0.5 - ($0.start / 0.5).rounded()) < 0.01 }, "Eighths at 60 BPM are 0.5 s")
        session.setBPM(id, 1000)
        XCTAssertEqual(session.record?.bpm, Quantizer.manualRange.upperBound, "Typed tempos are clamped")

        session.setShowQuantized(id, false)
        take = try XCTUnwrap(session.record)
        XCTAssertEqual(take.clip, take.original, "The Original view shows the take as played")
        XCTAssertEqual(take.request.recording, take.quantized.clip, "...while the coach still gets the quantized take")

        session.setQuantize(id, false)
        take = try XCTUnwrap(session.record)
        XCTAssertEqual(take.request.recording, take.original)
        XCTAssertEqual(take.request.tempo?.quantized, false)
        session.setQuantize(id, true)
        session.setShowQuantized(id, true)
        XCTAssertEqual(session.record?.clip, session.record?.quantized.clip)

        session.send(id)
        try await Task.sleep(for: .milliseconds(150))
        session.setBPM(id, 90)
        session.setQuantize(id, false)
        XCTAssertEqual(session.record?.bpm, Quantizer.manualRange.upperBound, "Tempo is locked once the coach has the take")
        XCTAssertEqual(session.record?.quantizeOn, true)
    }
}
