import Foundation

/// One key press: MIDI pitch, start and length in seconds from the first note of the take, and how hard it was hit.
public struct NoteEvent: Codable, Equatable, Sendable {
    public var pitch: Int
    public var start: Double
    public var duration: Double
    public var velocity: Int

    public init(pitch: Int, start: Double, duration: Double, velocity: Int = 80) {
        self.pitch = pitch
        self.start = start
        self.duration = duration
        self.velocity = velocity
    }

    public var end: Double { start + duration }
}

/// Sustain pedal (CC64) held down from `start` to `end`.
public struct PedalSpan: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

/// A chord name shown above the piano roll where the chord begins.
public struct ChordMark: Codable, Equatable, Sendable {
    public var symbol: String
    public var start: Double
    public init(symbol: String, start: Double) {
        self.symbol = symbol
        self.start = start
    }
}

/// A playable, timed passage: a recorded take or the coach's version.
public struct Clip: Codable, Equatable, Sendable {
    public var notes: [NoteEvent]
    public var pedal: [PedalSpan]
    public var chords: [ChordMark]

    public init(notes: [NoteEvent], pedal: [PedalSpan] = [], chords: [ChordMark] = []) {
        self.notes = notes.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        self.pedal = pedal.sorted { $0.start < $1.start }
        self.chords = chords.sorted { $0.start < $1.start }
    }

    /// When the note stops sounding: a key released while the pedal is down rings until the pedal lifts.
    public func soundEnd(_ note: NoteEvent) -> Double {
        for span in pedal where span.start <= note.end && note.end < span.end { return span.end }
        return note.end
    }

    public var duration: Double { notes.map { soundEnd($0) }.max() ?? 0 }

    /// Indices of notes under the playhead. `sustain` includes notes still ringing on the pedal.
    public func active(at time: Double, sustain: Bool) -> [Int] {
        notes.indices.filter { index in
            let note = notes[index]
            return note.start <= time && time < (sustain ? soundEnd(note) : note.end)
        }
    }

    /// Keys pressed at `time`.
    public func pitches(at time: Double) -> Set<Int> {
        Set(active(at: time, sustain: false).map { notes[$0].pitch })
    }
}

/// Captures every note on/off with its velocity, plus the sustain pedal, while a take is recording.
/// Times are absolute seconds while recording; `finish` shifts them so the first note starts at 0.
public struct Recorder {
    private var open: [Int: (start: Double, velocity: Int)] = [:]
    private var notes: [NoteEvent] = []
    private var pedalDown: Double?
    private var pedals: [PedalSpan] = []

    public init() {}

    public var noteCount: Int { notes.count + open.count }

    public mutating func noteOn(_ pitch: Int, velocity: Int, at time: Double) {
        if open[pitch] != nil { noteOff(pitch, at: time) }
        open[pitch] = (time, min(127, max(1, velocity)))
    }

    public mutating func noteOff(_ pitch: Int, at time: Double) {
        guard let held = open.removeValue(forKey: pitch) else { return }
        notes.append(NoteEvent(pitch: pitch, start: held.start, duration: max(0.01, time - held.start), velocity: held.velocity))
    }

    public mutating func pedal(_ down: Bool, at time: Double) {
        if down {
            if pedalDown == nil { pedalDown = time }
        } else if let start = pedalDown {
            pedals.append(PedalSpan(start: start, end: time))
            pedalDown = nil
        }
    }

    /// Releases anything still held and returns the take. `chords` are already relative to the first note.
    public mutating func finish(at time: Double, chords: [ChordMark] = []) -> Clip {
        for pitch in Array(open.keys) { noteOff(pitch, at: time) }
        pedal(false, at: time)
        defer { self = Recorder() }
        guard let origin = notes.map(\.start).min() else { return Clip(notes: []) }
        func ms(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        let shifted = notes.map {
            NoteEvent(pitch: $0.pitch, start: ms($0.start - origin), duration: max(0.01, ms($0.duration)), velocity: $0.velocity)
        }
        let spans = pedals.compactMap { span -> PedalSpan? in
            let start = ms(max(0, span.start - origin)), end = ms(span.end - origin)
            return end > start ? PedalSpan(start: start, end: end) : nil
        }
        return Clip(notes: shifted, pedal: spans, chords: chords.map { ChordMark(symbol: $0.symbol, start: ms(max(0, $0.start))) })
    }
}

/// The full 88-key piano, A0 (MIDI 21) to C8 (MIDI 108).
public enum PianoRange {
    public static let low = 21
    public static let high = 108
    public static let keys = Array(low...high)
    public static func isBlack(_ pitch: Int) -> Bool { [1, 3, 6, 8, 10].contains(Harmony.pc(pitch)) }
    public static let whiteKeys = keys.filter { !isBlack($0) }
    public static func contains(_ pitch: Int) -> Bool { (low...high).contains(pitch) }
}

extension Harmony {
    /// Note name with octave, middle C = C4.
    public static func pitchLabel(_ midi: Int) -> String { noteName(midi) + String(midi / 12 - 1) }
}

// MARK: Coach suggestion

public enum SuggestionError: LocalizedError, Equatable {
    case noJSON
    case malformed(String)
    case noNotes
    case tooManyNotes(Int)
    case invalidNote(index: Int, reason: String)
    case tooLong(Double)

    public var errorDescription: String? {
        switch self {
        case .noJSON: return "The coach didn’t send back notes to play. Press Send again."
        case .malformed(let detail): return "The coach’s answer wasn’t in the expected format (\(detail)). Press Send again."
        case .noNotes: return "The coach’s answer had no notes to play. Press Send again."
        case .tooManyNotes(let count): return "The coach sent \(count) notes, more than the \(CoachSuggestion.maxNotes) the player accepts. Press Send again."
        case .invalidNote(let index, let reason): return "The coach’s note \(index + 1) is unplayable: \(reason). Press Send again."
        case .tooLong(let seconds): return "The coach’s version runs \(Int(seconds)) seconds, longer than \(Int(CoachSuggestion.maxSeconds)). Press Send again."
        }
    }
}

/// The coach's answer: short advice, chord names, and a timed note sequence the app plays back.
public struct CoachSuggestion: Codable, Equatable, Sendable {
    public var advice: String
    public var chords: [ChordMark]
    public var notes: [NoteEvent]

    public static let maxNotes = 400
    public static let maxSeconds = 60.0

    public init(advice: String, chords: [ChordMark], notes: [NoteEvent]) {
        self.advice = advice
        self.chords = chords
        self.notes = notes
    }

    public var clip: Clip { Clip(notes: notes, chords: chords) }

    private struct Raw: Decodable {
        struct Note: Decodable { let pitch: Double; let start: Double; let duration: Double; let velocity: Double? }
        struct Mark: Decodable { let symbol: String; let start: Double }
        let advice: String?
        let chords: [Mark]?
        let notes: [Note]?
    }

    /// Accepts the model's reply (bare JSON, or JSON wrapped in prose or a code fence), then validates every note.
    /// With `textOnly`, a reply may have no notes (`"notes": []` or missing), and plain prose without JSON counts as advice.
    public static func parse(_ text: String, textOnly: Bool = false) throws -> CoachSuggestion {
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if textOnly, !plain.isEmpty, !(plain.contains("\"notes\"") || plain.contains("\"advice\"")) {
            return CoachSuggestion(advice: plain, chords: [], notes: [])
        }
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else {
            throw SuggestionError.noJSON
        }
        let raw: Raw
        do {
            raw = try JSONDecoder().decode(Raw.self, from: Data(text[open...close].utf8))
        } catch let DecodingError.keyNotFound(key, _) {
            throw SuggestionError.malformed("missing “\(key.stringValue)”")
        } catch let DecodingError.typeMismatch(_, context) {
            throw SuggestionError.malformed("wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch {
            throw SuggestionError.malformed("not valid JSON")
        }
        if raw.notes == nil && !textOnly { throw SuggestionError.malformed("missing “notes”") }
        let rawNotes = raw.notes ?? []
        if rawNotes.isEmpty {
            guard textOnly else { throw SuggestionError.noNotes }
            let advice = (raw.advice ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !advice.isEmpty else { throw SuggestionError.malformed("no advice and no notes") }
            return CoachSuggestion(advice: advice, chords: [], notes: [])
        }
        guard rawNotes.count <= maxNotes else { throw SuggestionError.tooManyNotes(rawNotes.count) }
        var notes: [NoteEvent] = []
        for (index, note) in rawNotes.enumerated() {
            guard note.pitch.isFinite, note.start.isFinite, note.duration.isFinite else {
                throw SuggestionError.invalidNote(index: index, reason: "not a number")
            }
            let pitch = Int(note.pitch.rounded())
            guard PianoRange.contains(pitch) else {
                throw SuggestionError.invalidNote(index: index, reason: "pitch \(pitch) is off the 88-key piano (21–108)")
            }
            guard note.start >= 0 else { throw SuggestionError.invalidNote(index: index, reason: "starts before 0 s") }
            guard note.duration > 0 else { throw SuggestionError.invalidNote(index: index, reason: "has no length") }
            guard note.start + note.duration <= maxSeconds else { throw SuggestionError.tooLong(note.start + note.duration) }
            let velocity = note.velocity.map { Int($0.rounded()) } ?? 80
            notes.append(NoteEvent(pitch: pitch, start: note.start, duration: note.duration, velocity: min(127, max(1, velocity))))
        }
        let chords = (raw.chords ?? []).compactMap { mark -> ChordMark? in
            let symbol = mark.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !symbol.isEmpty, mark.start.isFinite else { return nil }
            return ChordMark(symbol: symbol, start: max(0, mark.start))
        }
        let clip = Clip(notes: notes, chords: chords)
        return CoachSuggestion(advice: (raw.advice ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                               chords: clip.chords, notes: clip.notes)
    }
}

/// What the app sends to the coach for one take.
public struct CoachRequest: Encodable, Sendable {
    public let tune: String?
    public let key: String?
    public let changes: [[String]]
    public let startingChange: Int
    public let recording: Clip
    public let detectedChords: [ChordEvent]
    public let ruleIdeas: [Suggestion]
    /// When set, the recording is sent with the tempo and with positions in beats as well as seconds.
    public let tempo: TempoSetting?

    public init(tune: String?, key: String?, changes: [[String]], startingChange: Int, recording: Clip,
                detectedChords: [ChordEvent], ruleIdeas: [Suggestion], tempo: TempoSetting? = nil) {
        self.tune = tune
        self.key = key
        self.changes = changes
        self.startingChange = startingChange
        self.recording = recording
        self.detectedChords = detectedChords
        self.ruleIdeas = ruleIdeas
        self.tempo = tempo
    }

    /// The same request with a different recording, chords and tempo.
    public func with(recording: Clip, detectedChords: [ChordEvent], tempo: TempoSetting?) -> CoachRequest {
        CoachRequest(tune: tune, key: key, changes: changes, startingChange: startingChange, recording: recording,
                     detectedChords: detectedChords, ruleIdeas: ruleIdeas, tempo: tempo)
    }

    enum CodingKeys: String, CodingKey {
        case tune, key, changes, startingChange, recording, detectedChords, ruleIdeas
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(tune, forKey: .tune)
        try container.encodeIfPresent(key, forKey: .key)
        try container.encode(changes, forKey: .changes)
        try container.encode(startingChange, forKey: .startingChange)
        if let tempo { try container.encode(TakeJSON(clip: recording, tempo: tempo), forKey: .recording) }
        else { try container.encode(recording, forKey: .recording) }
        try container.encode(detectedChords, forKey: .detectedChords)
        try container.encode(ruleIdeas, forKey: .ruleIdeas)
    }
}

extension Clip {
    /// The demo phrase: Dm7 → G7 → Cmaj7 in root position, as the demo button plays it.
    public static let sampleTwoFiveOne: Clip = {
        let voicings = [[50, 57, 60, 65], [55, 59, 62, 65], [48, 55, 59, 64]]
        var notes: [NoteEvent] = []
        for (index, voicing) in voicings.enumerated() {
            for pitch in voicing { notes.append(NoteEvent(pitch: pitch, start: Double(index) * 0.81, duration: 0.65, velocity: 84)) }
        }
        return Clip(notes: notes, chords: [ChordMark(symbol: "Dm7", start: 0), ChordMark(symbol: "G7", start: 0.81),
                                           ChordMark(symbol: "Cmaj7", start: 1.62)])
    }()

    public static var sampleTwoFiveOneChords: [ChordEvent] {
        [ChordEvent(symbol: "Dm7", voicing: [50, 57, 60, 65], start: 0, duration: 0.65),
         ChordEvent(symbol: "G7", voicing: [55, 59, 62, 65], start: 0.81, duration: 0.65),
         ChordEvent(symbol: "Cmaj7", voicing: [48, 55, 59, 64], start: 1.62, duration: 0.65)]
    }
}

extension CoachSuggestion {
    /// A worked example (rootless voicings over a left-hand bass note), used by the screenshot hook and tests.
    public static let sample: CoachSuggestion = {
        let chords: [(String, Double, Double, [Int])] = [
            ("Dm9", 0, 0.75, [38, 53, 57, 60, 64]),
            ("G13", 0.8, 0.75, [43, 53, 57, 59, 64]),
            ("Cmaj9", 1.6, 1.2, [36, 52, 55, 59, 62])
        ]
        var notes: [NoteEvent] = []
        for (_, start, length, pitches) in chords {
            for pitch in pitches { notes.append(NoteEvent(pitch: pitch, start: start, duration: length, velocity: pitch < 48 ? 70 : 82)) }
        }
        return CoachSuggestion(
            advice: "Drop the root from your right hand and let the left hand play it low. Keep F and B moving by a half step: F4 stays, C4 slides to B3, then B3 rests while E4 resolves.",
            chords: chords.map { ChordMark(symbol: $0.0, start: $0.1) },
            notes: Clip(notes: notes).notes)
    }()
}

extension CoachSuggestion {
    /// A second worked example for "make it more bluesy, slower": same top notes, dominant colors and a plain bass.
    public static let sampleBluesy: CoachSuggestion = {
        let chords: [(String, Double, Double, [Int])] = [
            ("Dm11", 0, 1.1, [38, 48, 53, 57, 60]),
            ("G7#9", 1.2, 1.1, [31, 53, 59, 63, 65]),
            ("C7", 2.4, 1.6, [36, 52, 58, 62, 64])
        ]
        var notes: [NoteEvent] = []
        for (_, start, length, pitches) in chords {
            for pitch in pitches { notes.append(NoteEvent(pitch: pitch, start: start, duration: length, velocity: pitch < 48 ? 66 : 78)) }
        }
        return CoachSuggestion(
            advice: "Slower and bluesier. The left hand plays one low note, G1 under the G7#9. Eb4 against B3 is the blue crunch; let it fall to Bb3 on C7.",
            chords: chords.map { ChordMark(symbol: $0.0, start: $0.1) },
            notes: Clip(notes: notes).notes)
    }()
}

extension Clip {
    /// A human-sounding take at `bpm`: a ii-V-I with a right-hand line, every note a little early or late, chord notes
    /// slightly spread, lengths uneven. Deterministic for a seed. The first note starts at 0.
    public static func sampleJittered(bpm: Double = 96, seed: UInt64 = 7) -> Clip {
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func jitter(_ range: Double) -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 33) / Double(1 << 31) * 2 - 1) * range
        }
        let eighth = 30 / bpm
        // (grid start, length in eighths, pitches)
        let parts: [(Int, Int, [Int])] = [
            (0, 4, [50, 57, 60]), (4, 4, [55, 59, 62]), (8, 6, [48, 55, 59]),
            (0, 2, [65]), (2, 1, [69]), (3, 1, [67]), (4, 3, [65]), (7, 1, [62]), (8, 6, [64])
        ]
        var notes: [NoteEvent] = []
        for (start, length, pitches) in parts {
            let hit = jitter(0.028)
            for pitch in pitches {
                notes.append(NoteEvent(pitch: pitch, start: max(0, Double(start) * eighth + hit + jitter(0.012)),
                                       duration: max(0.05, Double(length) * eighth * 0.92 + jitter(0.05)), velocity: 70 + Int(jitter(10))))
            }
        }
        let first = notes.map(\.start).min() ?? 0
        let marks = [("Dm7", 0), ("G7", 4), ("Cmaj7", 8)].map { ChordMark(symbol: $0.0, start: max(0, Double($0.1) * eighth + jitter(0.02) - first)) }
        return Clip(notes: notes.map { var note = $0; note.start = ($0.start - first); return note }, chords: marks)
    }

    /// The chords of `sampleJittered`, as the detector would report them.
    public static func sampleJitteredChords(of clip: Clip) -> [ChordEvent] {
        let voicings = [("Dm7", [50, 57, 60, 65]), ("G7", [55, 59, 62, 65]), ("Cmaj7", [48, 55, 59, 64])]
        return zip(voicings, clip.chords).map { ChordEvent(symbol: $0.0.0, voicing: $0.0.1, start: $0.1.start, duration: 1.0) }
    }
}
