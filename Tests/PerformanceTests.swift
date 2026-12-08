import XCTest
import HarmonyCore

final class PerformanceTests: XCTestCase {
    func testRecorderCapturesNotesVelocityTimingAndPedalFromFirstNote() {
        var recorder = Recorder()
        recorder.pedal(true, at: 9.0)
        recorder.pedal(false, at: 9.5)
        recorder.noteOn(60, velocity: 100, at: 10.0)
        recorder.noteOn(64, velocity: 70, at: 10.25)
        recorder.noteOff(60, at: 10.5)
        recorder.pedal(true, at: 10.6)
        recorder.noteOff(64, at: 10.7)
        recorder.pedal(false, at: 11.2)
        let clip = recorder.finish(at: 12)
        XCTAssertEqual(clip.notes, [NoteEvent(pitch: 60, start: 0, duration: 0.5, velocity: 100),
                                    NoteEvent(pitch: 64, start: 0.25, duration: 0.45, velocity: 70)])
        // The early pedal press before the first note is clipped away; the second one is kept.
        XCTAssertEqual(clip.pedal, [PedalSpan(start: 0.6, end: 1.2)])
        XCTAssertEqual(clip.duration, 1.2, accuracy: 1e-9, "E4 is released under the pedal, so it rings until 1.2 s")
        XCTAssertEqual(clip.pitches(at: 0.3), [60, 64])
        XCTAssertEqual(clip.pitches(at: 0.9), [])
        XCTAssertEqual(clip.active(at: 0.9, sustain: true).map { clip.notes[$0].pitch }, [64])
    }

    func testRecorderClosesHeldNotesRetriggersAndClampsVelocity() {
        var recorder = Recorder()
        recorder.noteOn(48, velocity: 300, at: 1)
        recorder.noteOn(48, velocity: 0, at: 1.4)
        recorder.noteOn(55, velocity: 60, at: 1.2)
        let clip = recorder.finish(at: 2, chords: [ChordMark(symbol: "C5", start: 0)])
        XCTAssertEqual(clip.notes.count, 3)
        XCTAssertEqual(clip.notes.map(\.pitch), [48, 55, 48])
        XCTAssertEqual(clip.notes.map(\.start), [0, 0.2, 0.4])
        XCTAssertEqual(clip.notes.map(\.velocity), [127, 60, 1])
        XCTAssertEqual(clip.notes.last?.duration ?? 0, 0.6, accuracy: 1e-9)
        XCTAssertEqual(clip.chords.map(\.symbol), ["C5"])
        var empty = Recorder()
        XCTAssertTrue(empty.finish(at: 3).notes.isEmpty)
    }

    func testParsesFencedSuggestionSortsNotesAndDefaultsVelocity() throws {
        let reply = """
        Here you go:
        ```json
        {"advice": " Keep F4 and let C4 fall to B3. ",
         "chords": [{"symbol": "G13", "start": 0.8}, {"symbol": "Dm9", "start": 0}, {"symbol": " ", "start": 1}],
         "notes": [{"pitch": 59, "start": 0.8, "duration": 0.7, "velocity": 90},
                   {"pitch": 38, "start": 0, "duration": 0.75},
                   {"pitch": 64.0, "start": 0, "duration": 0.75, "velocity": 200}]}
        ```
        """
        let suggestion = try CoachSuggestion.parse(reply)
        XCTAssertEqual(suggestion.advice, "Keep F4 and let C4 fall to B3.")
        XCTAssertEqual(suggestion.chords.map(\.symbol), ["Dm9", "G13"])
        XCTAssertEqual(suggestion.notes.map(\.pitch), [38, 64, 59])
        XCTAssertEqual(suggestion.notes.map(\.velocity), [80, 127, 90])
        XCTAssertEqual(suggestion.clip.duration, 1.5, accuracy: 1e-9)
    }

    func testRejectsUnplayableSuggestions() {
        func error(_ text: String) -> SuggestionError? {
            do { _ = try CoachSuggestion.parse(text); return nil } catch { return error as? SuggestionError }
        }
        XCTAssertEqual(error("Sorry, I can’t help."), .noJSON)
        XCTAssertEqual(error(#"{"advice": "x"}"#), .malformed("missing “notes”"))
        XCTAssertEqual(error(#"{"notes": []}"#), .noNotes)
        XCTAssertEqual(error(#"{"notes": [{"pitch": 20, "start": 0, "duration": 1}]}"#),
                       .invalidNote(index: 0, reason: "pitch 20 is off the 88-key piano (21–108)"))
        XCTAssertEqual(error(#"{"notes": [{"pitch": 60, "start": 0, "duration": 1}, {"pitch": 109, "start": 0, "duration": 1}]}"#),
                       .invalidNote(index: 1, reason: "pitch 109 is off the 88-key piano (21–108)"))
        XCTAssertEqual(error(#"{"notes": [{"pitch": 60, "start": -1, "duration": 1}]}"#), .invalidNote(index: 0, reason: "starts before 0 s"))
        XCTAssertEqual(error(#"{"notes": [{"pitch": 60, "start": 0, "duration": 0}]}"#), .invalidNote(index: 0, reason: "has no length"))
        XCTAssertEqual(error(#"{"notes": [{"pitch": 60, "start": 59, "duration": 2}]}"#), .tooLong(61))
        let many = (0...CoachSuggestion.maxNotes).map { _ in #"{"pitch": 60, "start": 0, "duration": 1}"# }.joined(separator: ",")
        XCTAssertEqual(error(#"{"notes": ["# + many + "]}"), .tooManyNotes(CoachSuggestion.maxNotes + 1))
    }

    func testSampleSuggestionRoundTripsThroughValidation() throws {
        let json = String(decoding: try JSONEncoder().encode(CoachSuggestion.sample), as: UTF8.self)
        XCTAssertEqual(try CoachSuggestion.parse(json), CoachSuggestion.sample)
        XCTAssertEqual(CoachSuggestion.sample.notes.count, 15)
    }

    func testKeyboardCoversAll88PianoKeys() {
        XCTAssertEqual(PianoRange.keys.count, 88)
        XCTAssertEqual(PianoRange.whiteKeys.count, 52)
        XCTAssertEqual(PianoRange.keys.filter(PianoRange.isBlack).count, 36)
        XCTAssertEqual(Harmony.pitchLabel(PianoRange.low), "A0")
        XCTAssertEqual(Harmony.pitchLabel(PianoRange.high), "C8")
        XCTAssertEqual(Harmony.pitchLabel(60), "C4")
        XCTAssertTrue(PianoRange.contains(21) && PianoRange.contains(108))
        XCTAssertFalse(PianoRange.contains(20) || PianoRange.contains(109))
    }

    func testTextOnlyRepliesAreAcceptedOnlyWhenAsked() throws {
        let question = #"{"advice": "Db7 shares B and F with G7.", "chords": [], "notes": []}"#
        XCTAssertEqual(try CoachSuggestion.parse(question, textOnly: true).advice, "Db7 shares B and F with G7.")
        XCTAssertTrue(try CoachSuggestion.parse(question, textOnly: true).notes.isEmpty)
        XCTAssertTrue(try CoachSuggestion.parse(#"{"advice": "Nothing to play."}"#, textOnly: true).notes.isEmpty)
        XCTAssertEqual(try CoachSuggestion.parse("Plain words, no JSON.", textOnly: true).advice, "Plain words, no JSON.")
        XCTAssertThrowsError(try CoachSuggestion.parse(question)) { XCTAssertEqual($0 as? SuggestionError, .noNotes) }
        XCTAssertThrowsError(try CoachSuggestion.parse("Plain words, no JSON.")) { XCTAssertEqual($0 as? SuggestionError, .noJSON) }
        XCTAssertThrowsError(try CoachSuggestion.parse(#"{"notes": []}"#, textOnly: true))
        // Notes that are present are still fully validated in chat mode.
        XCTAssertThrowsError(try CoachSuggestion.parse(#"{"advice":"x","notes":[{"pitch":120,"start":0,"duration":1}]}"#, textOnly: true))
    }

    func testChatMessagesCarryTheTakeFirstThenEveryEarlierVersionWithItsNotes() throws {
        let request = CoachRequest(tune: nil, key: nil, changes: [], startingChange: 0, recording: .sampleTwoFiveOne,
                                   detectedChords: [], ruleIdeas: [])
        var thread = [ChatMessage(role: .user, text: "Coach this take.")]
        thread.append(CoachChat.message(for: CoachSuggestion.sample, after: thread))
        thread.append(ChatMessage(role: .user, text: "Why Db7?"))
        thread.append(CoachChat.message(for: CoachSuggestion(advice: "Shared tritone.", chords: [], notes: []), after: thread))
        thread.append(ChatMessage(role: .user, text: "Another version, 更慢一点"))
        thread.append(CoachChat.message(for: CoachSuggestion.sampleBluesy, after: thread))
        XCTAssertEqual(thread.compactMap(\.version), [1, 2], "Text-only answers don't use up a version number")
        let messages = try CoachChat.apiMessages(request: request, thread: Array(thread.dropLast()))
        XCTAssertEqual(messages.map { $0["role"] }, ["user", "assistant", "user", "assistant", "user"])
        XCTAssertTrue(messages[0]["content"]!.hasPrefix("Student’s take (JSON):"))
        XCTAssertTrue(messages[0]["content"]!.contains("\"recording\""))
        XCTAssertEqual(messages[2]["content"], "Why Db7?")
        XCTAssertEqual(try CoachSuggestion.parse(messages[1]["content"]!), CoachSuggestion.sample)
        XCTAssertEqual(try CoachSuggestion.parse(messages[3]["content"]!, textOnly: true).advice, "Shared tritone.")
        XCTAssertEqual(messages[4]["content"], "Another version, 更慢一点")
    }
}
