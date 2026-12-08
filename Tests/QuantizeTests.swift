import XCTest
import HarmonyCore

final class QuantizeTests: XCTestCase {
    /// A take at `bpm` with a mix of quarter and eighth onsets (so double-time can't pass for it), notes a little early
    /// or late, and every other onset a three-note chord with the notes struck a few milliseconds apart.
    private func take(bpm: Double, jitter: Double = 0.025, seed: UInt64 = 1) -> Clip {
        var state = seed &* 2862933555777941757 &+ 3037000493
        func noise(_ range: Double) -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 33) / Double(1 << 31) * 2 - 1) * range
        }
        let eighth = 30 / bpm
        let grid = [0, 1, 2, 4, 5, 6, 8, 10, 11, 12, 14, 16, 17, 18, 20, 22, 24, 25, 26, 28]
        var notes: [NoteEvent] = []
        for (n, step) in grid.enumerated() {
            let hit = Double(step) * eighth + noise(jitter)
            for (k, pitch) in (n % 2 == 0 ? [48, 55, 64] : [67]).enumerated() {
                notes.append(NoteEvent(pitch: pitch, start: max(0, hit + Double(k) * 0.006), duration: eighth * 0.9 + noise(0.03), velocity: 80))
            }
        }
        let first = notes.map(\.start).min()!
        return Clip(notes: notes.map { var note = $0; note.start -= first; return note })
    }

    func testEstimatesTheTempoOfJitteredTakesAtSeveralSpeeds() {
        for bpm in [84.0, 96, 108, 120, 132, 144, 156] {
            for seed in [1, 2, 3] as [UInt64] {
                let estimate = Quantizer.estimateTempo(take(bpm: bpm, seed: seed)).bpm
                XCTAssertEqual(estimate, bpm, accuracy: bpm * 0.03, "true \(bpm) BPM, seed \(seed), got \(estimate)")
            }
        }
        let human = Quantizer.estimateTempo(.sampleJittered(bpm: 96))
        XCTAssertEqual(human.bpm, 96, accuracy: 3)
        XCTAssertGreaterThan(human.confidence, 0.3)
    }

    func testTempoEstimateNeedsTwoOnsetsAndStaysInRange() {
        XCTAssertEqual(Quantizer.estimateTempo(Clip(notes: [])).bpm, 100)
        XCTAssertEqual(Quantizer.estimateTempo(Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 1)])).bpm, 100)
        let two = Quantizer.estimateTempo(Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 0.4), NoteEvent(pitch: 62, start: 0.62, duration: 0.4)])).bpm
        XCTAssertTrue(Quantizer.estimateRange.contains(two))
    }

    func testQuantizedStartsAndLengthsAreWholeEighthsAndChordsStayTogether() {
        let bpm = 120.0, eighth = 0.25
        let raw = take(bpm: bpm, jitter: 0.03)
        let result = Quantizer.quantize(raw, bpm: bpm)
        let clip = result.clip
        XCTAssertEqual(clip.notes.count, raw.notes.count)
        XCTAssertEqual(clip.notes.map(\.start).min(), 0)
        for note in clip.notes {
            XCTAssertEqual(note.start / eighth, (note.start / eighth).rounded(), accuracy: 0.001, "start \(note.start)")
            XCTAssertEqual(note.duration / eighth, (note.duration / eighth).rounded(), accuracy: 0.001, "length \(note.duration)")
            XCTAssertGreaterThanOrEqual(note.duration, eighth - 1e-6)
        }
        // Each chord's three notes, struck up to ~12 ms apart, share one grid point.
        let chordStarts = Dictionary(grouping: clip.notes.filter { [48, 55, 64].contains($0.pitch) }, by: { Int(($0.start / eighth).rounded()) })
        XCTAssertTrue(chordStarts.values.allSatisfy { $0.count == 3 })
        // The original rhythm comes back: onsets at the played eighth positions.
        let played = [0, 1, 2, 4, 5, 6, 8, 10, 11, 12, 14, 16, 17, 18, 20, 22, 24, 25, 26, 28]
        XCTAssertEqual(Set(clip.notes.map { Int(($0.start / eighth).rounded()) }), Set(played))
        XCTAssertEqual(clip.notes.map(\.velocity), clip.notes.map { _ in 80 })
    }

    func testShortNotesGetAtLeastOneEighthAndLongOnesKeepTheirLength() {
        let raw = Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 0.02), NoteEvent(pitch: 62, start: 0.51, duration: 0.03),
                               NoteEvent(pitch: 64, start: 1.0, duration: 0.98)])
        let result = Quantizer.quantize(raw, bpm: 120, offset: 0).clip
        XCTAssertEqual(result.notes.map(\.start), [0, 0.5, 1.0])
        XCTAssertEqual(result.notes.map(\.duration), [0.25, 0.25, 1.0])
    }

    func testSamePitchNotesNeverOverlapAfterSnapping() {
        // The first C is held past the second strike; a repeated C lands on the same grid point and merges.
        let raw = Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 0.9, velocity: 60), NoteEvent(pitch: 60, start: 0.48, duration: 0.2, velocity: 90),
                               NoteEvent(pitch: 62, start: 1.0, duration: 0.3), NoteEvent(pitch: 62, start: 1.02, duration: 0.2, velocity: 100)])
        let notes = Quantizer.quantize(raw, bpm: 120, offset: 0).clip.notes
        let c = notes.filter { $0.pitch == 60 }
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c[0].start + c[0].duration, c[1].start, accuracy: 1e-9, "The held C is cut where the next strike begins")
        let d = notes.filter { $0.pitch == 62 }
        XCTAssertEqual(d.count, 1, "Two strikes on one grid point become one note")
        XCTAssertEqual(d[0].velocity, 100)
        for pitch in Set(notes.map(\.pitch)) {
            let line = notes.filter { $0.pitch == pitch }.sorted { $0.start < $1.start }
            for (a, b) in zip(line, line.dropFirst()) { XCTAssertLessThanOrEqual(a.start + a.duration, b.start + 1e-9) }
        }
    }

    func testPedalSpansAndChordLabelsSnapToTheGridToo() {
        let raw = Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 0.4), NoteEvent(pitch: 64, start: 0.76, duration: 0.4)],
                       pedal: [PedalSpan(start: 0.02, end: 0.74), PedalSpan(start: 0.76, end: 0.78), PedalSpan(start: 1.1, end: 1.12)],
                       chords: [ChordMark(symbol: "C", start: 0.01), ChordMark(symbol: "Em", start: 0.77)])
        let result = Quantizer.quantize(raw, bpm: 120, offset: 0).clip
        XCTAssertEqual(result.pedal, [PedalSpan(start: 0, end: 1.25)], "Spans snap to eighths, get at least one eighth, and touching spans merge")
        XCTAssertEqual(result.chords, [ChordMark(symbol: "C", start: 0), ChordMark(symbol: "Em", start: 0.75)])
    }

    func testGridOriginLetsTheOriginalShowItsGrid() {
        let raw = Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 0.4), NoteEvent(pitch: 64, start: 0.52, duration: 0.4),
                               NoteEvent(pitch: 67, start: 0.98, duration: 0.4)])
        let result = Quantizer.quantize(raw, bpm: 120)
        XCTAssertEqual(result.clip.notes.map(\.start), [0, 0.5, 1.0])
        XCTAssertEqual(result.origin, Quantizer.bestOffset(onsets: Quantizer.onsets(raw), bpm: 120), accuracy: 1e-9)
        XCTAssertLessThan(abs(result.origin), 0.125)
    }

    func testSnapToGridPullsNearbyNotesAndLeavesFarOnesAlone() {
        let reply = CoachSuggestion(advice: "a", chords: [ChordMark(symbol: "C", start: 0.51)], notes: [
            NoteEvent(pitch: 60, start: 0, duration: 0.5), NoteEvent(pitch: 62, start: 0.52, duration: 0.47), NoteEvent(pitch: 64, start: 0.38, duration: 0.1)])
        let (result, report) = Quantizer.snapToGrid(reply, bpm: 120)
        XCTAssertEqual(result.notes.map(\.start), [0, 0.5, 0.38])
        XCTAssertEqual(result.notes[1].duration, 0.5, accuracy: 1e-9)
        XCTAssertEqual(result.chords.first?.start, 0.5)
        XCTAssertEqual(report, GridReport(notes: 3, onGrid: 1, snapped: 1, eighth: 0.25))
        XCTAssertEqual(result.advice, "a")
    }

    func testTakeJSONCarriesTempoSecondsAndBeats() throws {
        let clip = Clip(notes: [NoteEvent(pitch: 60, start: 0, duration: 0.5, velocity: 90), NoteEvent(pitch: 64, start: 0.25, duration: 0.75, velocity: 80)],
                        pedal: [PedalSpan(start: 0, end: 1)], chords: [ChordMark(symbol: "C", start: 0)])
        let request = CoachRequest(tune: nil, key: nil, changes: [], startingChange: 0, recording: clip, detectedChords: [], ruleIdeas: [],
                                   tempo: TempoSetting(bpm: 120, quantized: true))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        let recording = try XCTUnwrap(object["recording"] as? [String: Any])
        XCTAssertEqual(recording["tempo_bpm"] as? Double, 120)
        XCTAssertEqual(recording["quantized"] as? Bool, true)
        XCTAssertEqual(recording["grid"] as? String, "eighth")
        XCTAssertEqual(recording["eighth_seconds"] as? Double, 0.25)
        let notes = try XCTUnwrap(recording["notes"] as? [[String: Any]])
        XCTAssertEqual(notes[1]["start"] as? Double, 0.25)
        XCTAssertEqual(notes[1]["start_beat"] as? Double, 0.5)
        XCTAssertEqual(notes[1]["duration_beats"] as? Double, 1.5)
        XCTAssertEqual(notes[0]["velocity"] as? Int, 90)
        XCTAssertEqual((recording["pedal"] as? [[String: Any]])?.first?["end_beat"] as? Double, 2)
        XCTAssertEqual((recording["chords"] as? [[String: Any]])?.first?["start_beat"] as? Double, 0)

        let plain = CoachRequest(tune: nil, key: nil, changes: [], startingChange: 0, recording: clip, detectedChords: [], ruleIdeas: [])
        let old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        XCTAssertNil((old["recording"] as? [String: Any])?["tempo_bpm"], "Without a tempo the take is sent as before")
    }

    func testGridRuleLivesInTheFixedPartNotTheEditablePrompt() throws {
        XCTAssertTrue(CoachPrompt.formatRules.contains("\"quantized\": true"))
        XCTAssertTrue(CoachPrompt.formatRules.contains("eighth_seconds"))
        XCTAssertFalse(CoachPrompt.defaultTeaching.contains("quantized"))
        let clip = Clip.sampleTwoFiveOne
        let on = CoachRequest(tune: nil, key: nil, changes: [], startingChange: 0, recording: clip, detectedChords: [], ruleIdeas: [],
                              tempo: TempoSetting(bpm: 96, quantized: true))
        let first = try CoachChat.apiMessages(request: on, thread: [ChatMessage(role: .user, text: "Go")])[0]["content"]!
        XCTAssertTrue(first.contains("quantized to eighth notes at 96.0 BPM"))
        XCTAssertTrue(first.contains("0.3125"), "The eighth-note length in seconds is spelled out")
        XCTAssertTrue(first.contains("must stay at this tempo and on the same eighth-note grid"))
        let off = CoachRequest(tune: nil, key: nil, changes: [], startingChange: 0, recording: clip, detectedChords: [], ruleIdeas: [],
                               tempo: TempoSetting(bpm: 96, quantized: false))
        let raw = try CoachChat.apiMessages(request: off, thread: [ChatMessage(role: .user, text: "Go")])[0]["content"]!
        XCTAssertTrue(raw.contains("raw and may be uneven"))
        XCTAssertFalse(raw.contains("must stay at this tempo"))
    }
}
