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
}
