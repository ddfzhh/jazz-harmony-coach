import Foundation

/// The take's tempo as the app sends it to the coach.
public struct TempoSetting: Equatable, Sendable {
    public var bpm: Double
    /// True when the notes were snapped to the eighth-note grid at `bpm`.
    public var quantized: Bool

    public init(bpm: Double, quantized: Bool) {
        self.bpm = bpm
        self.quantized = quantized
    }

    /// One eighth note in seconds.
    public var eighth: Double { 30 / bpm }
}

public struct TempoEstimate: Equatable, Sendable {
    public var bpm: Double
    /// 0...1, how well the onsets sit on the eighth-note grid at `bpm`, compared with chance.
    public var confidence: Double
}

/// A take snapped to an eighth-note grid.
public struct QuantizedClip: Equatable, Sendable {
    public var clip: Clip
    public var bpm: Double
    /// Where grid point 0 lies in the original take's time, in seconds. Draw the original's grid from here.
    public var origin: Double
}

/// How closely a coach reply stayed on the take's eighth-note grid.
public struct GridReport: Equatable, Sendable {
    public var notes: Int
    /// Notes whose start and end were already within 10 ms of the grid.
    public var onGrid: Int
    /// Notes the app moved onto the grid because they were slightly off.
    public var snapped: Int
    public var eighth: Double

    public init(notes: Int, onGrid: Int, snapped: Int, eighth: Double) {
        self.notes = notes
        self.onGrid = onGrid
        self.snapped = snapped
        self.eighth = eighth
    }
}

public enum Quantizer {
    /// Notes struck within this many seconds of the first note of a group count as one chord.
    public static let chordWindow = 0.07
    public static let estimateRange = 50.0...200.0
    public static let manualRange = 30.0...240.0
    static let sigma = 0.035
    static let defaultBPM = 100.0

    // MARK: Tempo

    /// Indices (into `clip.notes`, which is sorted by start) grouped into chords.
    static func clusters(_ clip: Clip) -> [[Int]] {
        var result: [[Int]] = []
        for index in clip.notes.indices {
            if let first = result.last?.first, clip.notes[index].start - clip.notes[first].start <= chordWindow {
                result[result.count - 1].append(index)
            } else {
                result.append([index])
            }
        }
        return result
    }

    /// One time per chord or single note: the mean start of the group.
    public static func onsets(_ clip: Clip) -> [Double] {
        clusters(clip).map { group in group.map { clip.notes[$0].start }.reduce(0, +) / Double(group.count) }
    }

    /// Best grid offset (seconds, within half an eighth either side of 0) for the onsets at this tempo.
    public static func bestOffset(onsets: [Double], bpm: Double) -> Double {
        let eighth = 30 / bpm
        var cosine = 0.0, sine = 0.0
        for time in onsets {
            let angle = 2 * Double.pi * time / eighth
            cosine += Foundation.cos(angle)
            sine += Foundation.sin(angle)
        }
        return atan2(sine, cosine) / (2 * Double.pi) * eighth
    }

    /// Log-likelihood that the onsets sit on this tempo's eighth-note grid rather than anywhere at random. An onset near a
    /// grid line scores well, one between lines scores badly, and a finer grid earns less for the same fit, so double-time
    /// readings don't win just because everything lands on a dense grid. Grids coarser than 0.25 s earn no extra credit,
    /// so a plain quarter-note take reads as 120 BPM and not 60.
    private static func fit(_ onsets: [Double], bpm: Double) -> Double {
        let eighth = 30 / bpm
        let offset = bestOffset(onsets: onsets, bpm: bpm)
        let density = min(eighth, 0.25) / (sigma * (2 * Double.pi).squareRoot())
        let stray = 0.08  // chance that a note is played off the grid on purpose
        var score = 0.0
        for time in onsets {
            var residual = (time - offset).truncatingRemainder(dividingBy: eighth)
            if residual > eighth / 2 { residual -= eighth } else if residual < -eighth / 2 { residual += eighth }
            score += log((1 - stray) * density * exp(-0.5 * (residual / sigma) * (residual / sigma)) + stray)
        }
        return score
    }

    /// Share of onsets within 40 ms of the grid at this tempo.
    static func gridFraction(_ onsets: [Double], bpm: Double) -> Double {
        let eighth = 30 / bpm
        let offset = bestOffset(onsets: onsets, bpm: bpm)
        let near = onsets.filter { time in
            var residual = (time - offset).truncatingRemainder(dividingBy: eighth)
            if residual > eighth / 2 { residual -= eighth } else if residual < -eighth / 2 { residual += eighth }
            return abs(residual) <= 0.04
        }
        return Double(near.count) / Double(max(onsets.count, 1))
    }

    /// Estimates the tempo from the note onsets: scores every tempo from 50 to 200 BPM by how well the onsets sit on its
    /// eighth-note grid, adds a mild liking for tempos near 105 BPM so double-time and half-time readings lose ties, then refines the winner with a line fit through the onsets.
    public static func estimateTempo(_ clip: Clip) -> TempoEstimate {
        let times = onsets(clip)
        guard times.count >= 2 else { return TempoEstimate(bpm: defaultBPM, confidence: 0) }
        var best = defaultBPM, bestTotal = -Double.infinity
        var candidate = estimateRange.lowerBound
        while candidate <= estimateRange.upperBound {
            let score = fit(times, bpm: candidate)
            let logRatio = log(candidate / 105) / 0.4
            let total = score - 0.5 * logRatio * logRatio
            if total > bestTotal { bestTotal = total; best = candidate }
            candidate += 0.25
        }
        var bpm = best
        for _ in 0..<3 {
            let eighth = 30 / bpm
            let offset = bestOffset(onsets: times, bpm: bpm)
            let index = times.map { ((($0 - offset) / eighth).rounded()) }
            guard Set(index).count >= 3 else { break }
            let n = Double(times.count)
            let meanX = index.reduce(0, +) / n, meanY = times.reduce(0, +) / n
            var covariance = 0.0, variance = 0.0
            for (x, y) in zip(index, times) { covariance += (x - meanX) * (y - meanY); variance += (x - meanX) * (x - meanX) }
            guard variance > 0, covariance > 0 else { break }
            let refined = 30 / (covariance / variance)
            guard abs(refined - bpm) / bpm < 0.04, estimateRange.contains(refined) else { break }
            bpm = refined
        }
        return TempoEstimate(bpm: bpm, confidence: gridFraction(times, bpm: bpm))
    }

    // MARK: Snapping

    private static func round4(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }

    /// Snaps starts and lengths to whole eighths at `bpm`. Chords land on one grid point, lengths are at least one
    /// eighth, repeated same-pitch notes never overlap, pedal spans and chord labels snap too, velocities stay.
    public static func quantize(_ clip: Clip, bpm: Double, offset: Double? = nil) -> QuantizedClip {
        guard !clip.notes.isEmpty else { return QuantizedClip(clip: clip, bpm: bpm, origin: 0) }
        let eighth = 30 / bpm
        let times = onsets(clip)
        let origin0 = offset ?? bestOffset(onsets: times, bpm: bpm)
        func index(_ time: Double) -> Int { Int(((time - origin0) / eighth).rounded()) }

        let groups = clusters(clip)
        var start = [Int](repeating: 0, count: clip.notes.count)
        for (group, time) in zip(groups, times) { for note in group { start[note] = index(time) } }
        let shift = start.min() ?? 0
        struct Slot { var pitch: Int; var start: Int; var end: Int; var velocity: Int }
        var slots = clip.notes.indices.map { note -> Slot in
            let first = start[note] - shift
            let last = index(clip.notes[note].end) - shift
            return Slot(pitch: clip.notes[note].pitch, start: first, end: max(first + 1, last), velocity: clip.notes[note].velocity)
        }
        // Same pitch twice at one grid point is one note; a later strike cuts the earlier note short.
        var kept: [Slot] = []
        for pitch in Set(slots.map(\.pitch)) {
            let line = slots.filter { $0.pitch == pitch }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            var merged: [Slot] = []
            for slot in line {
                if var last = merged.last, last.start == slot.start {
                    last.end = max(last.end, slot.end)
                    last.velocity = max(last.velocity, slot.velocity)
                    merged[merged.count - 1] = last
                } else {
                    if var last = merged.last, last.end > slot.start {
                        last.end = slot.start
                        merged[merged.count - 1] = last
                    }
                    merged.append(slot)
                }
            }
            kept += merged
        }
        slots = kept

        var spans: [(Int, Int)] = []
        for span in clip.pedal {
            let first = max(0, index(span.start) - shift)
            let last = max(first + 1, index(span.end) - shift)
            if let previous = spans.last, first <= previous.1 { spans[spans.count - 1].1 = max(previous.1, last) }
            else { spans.append((first, last)) }
        }
        let marks = clip.chords.map { mark -> ChordMark in
            var grid = index(mark.start) - shift
            if let near = zip(groups, times).min(by: { abs($0.1 - mark.start) < abs($1.1 - mark.start) }),
               abs(near.1 - mark.start) <= chordWindow * 1.5 { grid = start[near.0[0]] - shift }
            return ChordMark(symbol: mark.symbol, start: round4(Double(max(0, grid)) * eighth))
        }
        let result = Clip(
            notes: slots.map { NoteEvent(pitch: $0.pitch, start: round4(Double($0.start) * eighth),
                                         duration: round4(Double($0.end - $0.start) * eighth), velocity: $0.velocity) },
            pedal: spans.map { PedalSpan(start: round4(Double($0.0) * eighth), end: round4(Double($0.1) * eighth)) },
            chords: marks)
        return QuantizedClip(clip: result, bpm: bpm, origin: origin0 + Double(shift) * eighth)
    }

    /// Detected chords moved onto the same grid, using the take's grid origin.
    public static func snap(_ events: [ChordEvent], bpm: Double, origin: Double) -> [ChordEvent] {
        let eighth = 30 / bpm
        return events.map { event in
            let first = max(0, Int(((event.start - origin) / eighth).rounded()))
            let length = max(1, Int((event.duration / eighth).rounded()))
            return ChordEvent(symbol: event.symbol, voicing: event.voicing, start: round4(Double(first) * eighth),
                              duration: round4(Double(length) * eighth))
        }
    }

    /// Gently pulls a coach reply onto the take's eighth-note grid (time 0 is grid point 0). Starts and ends within
    /// `tolerance` of an eighth (as a fraction of an eighth) move to it; anything further off, such as an intended
    /// triplet or swing feel, is left alone. Never rejects.
    public static func snapToGrid(_ suggestion: CoachSuggestion, bpm: Double, tolerance: Double = 0.3)
        -> (suggestion: CoachSuggestion, report: GridReport) {
        let eighth = 30 / bpm
        func distance(_ time: Double) -> Double { abs(time - (time / eighth).rounded() * eighth) }
        func pull(_ time: Double) -> Double { distance(time) <= tolerance * eighth ? round4((time / eighth).rounded() * eighth) : time }
        var onGrid = 0, snapped = 0
        let notes = suggestion.notes.map { note -> NoteEvent in
            if distance(note.start) <= 0.01 && distance(note.end) <= 0.01 { onGrid += 1; return note }
            guard distance(note.start) <= tolerance * eighth else { return note }  // an intended off-grid feel stays
            let first = pull(note.start)
            var last = pull(note.end)
            if last <= first { last = note.end + (first - note.start) }
            var moved = note
            moved.start = first
            moved.duration = round4(max(0.01, last - first))
            if first != note.start || abs(last - note.end) > 1e-9 { snapped += 1 }
            return moved
        }
        let chords = suggestion.chords.map { ChordMark(symbol: $0.symbol, start: pull($0.start)) }
        let result = CoachSuggestion(advice: suggestion.advice, chords: chords, notes: notes)
        return (result, GridReport(notes: notes.count, onGrid: onGrid, snapped: snapped, eighth: eighth))
    }
}

// MARK: Take JSON

/// The take as the coach sees it: seconds and beats side by side, plus the tempo.
struct TakeJSON: Encodable {
    struct Note: Encodable {
        let pitch: Int, start: Double, duration: Double, velocity: Int
        let start_beat: Double, duration_beats: Double
    }
    struct Pedal: Encodable {
        let start: Double, end: Double
        let start_beat: Double, end_beat: Double
    }
    struct Chord: Encodable {
        let symbol: String, start: Double, start_beat: Double
    }
    let tempo_bpm: Double
    let quantized: Bool
    let grid: String?
    let eighth_seconds: Double
    let notes: [Note]
    let pedal: [Pedal]
    let chords: [Chord]

    init(clip: Clip, tempo: TempoSetting) {
        func beats(_ seconds: Double) -> Double { ((seconds * tempo.bpm / 60) * 1000).rounded() / 1000 }
        tempo_bpm = (tempo.bpm * 100).rounded() / 100
        quantized = tempo.quantized
        grid = tempo.quantized ? "eighth" : nil
        eighth_seconds = (tempo.eighth * 10_000).rounded() / 10_000
        notes = clip.notes.map { Note(pitch: $0.pitch, start: $0.start, duration: $0.duration, velocity: $0.velocity,
                                      start_beat: beats($0.start), duration_beats: beats($0.duration)) }
        pedal = clip.pedal.map { Pedal(start: $0.start, end: $0.end, start_beat: beats($0.start), end_beat: beats($0.end)) }
        chords = clip.chords.map { Chord(symbol: $0.symbol, start: $0.start, start_beat: beats($0.start)) }
    }
}

extension TempoSetting {
    /// The context line placed in the first message, outside the editable prompt.
    var contextNote: String {
        let bpm = (self.bpm * 10).rounded() / 10
        let eighth = (self.eighth * 10_000).rounded() / 10_000
        if quantized {
            return "This take is quantized to eighth notes at \(bpm) BPM (4/4): one beat is \(eighth * 2) s and one eighth is \(eighth) s. "
                + "Note times in the JSON are seconds from the take’s first note, and start_beat / duration_beats give the same positions in beats (0.5 = one eighth). "
                + "Your reply must stay at this tempo and on the same eighth-note grid: every note start and duration is a whole number of eighths (multiples of \(eighth) s), starting from time 0."
        }
        return "This take’s timing is raw and may be uneven. Its estimated tempo is about \(bpm) BPM, one eighth ≈ \(eighth) s; start_beat / duration_beats show positions in beats at that tempo."
    }
}
