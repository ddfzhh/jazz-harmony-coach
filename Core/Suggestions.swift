import Foundation

public struct Suggestion: Codable, Equatable, Sendable {
    public let title: String
    public let detail: String
}

extension Harmony {
    public static func suggestions(for events: [ChordEvent], key: Int?, next: String?) -> [Suggestion] {
        guard let last = events.last, let ending = ChordLabel(last.symbol) else { return [] }
        var ideas: [Suggestion] = []
        if let dominant = events.reversed().compactMap({ ChordLabel($0.symbol) })
            .first(where: { family($0.quality) == "dominant" }) {
            let root = dominant.root
            let chord = noteName(root) + dominant.quality
            let substitute = noteName(root + 6) + "7"
            let resolution = noteName(root + 5)
            ideas.append(Suggestion(title: "Tritone substitute · " + substitute,
                detail: "Replace \(chord) with \(substitute). Keep \(noteName(root + 4)) and \(noteName(root + 10)) as guide tones, then move the bass down a semitone to \(resolution)."))
            ideas.append(Suggestion(title: "Upper structure · " + noteName(root + 2) + " major",
                detail: "Hold the third and seventh of \(chord) in your left hand. Add \(pitchList(root, [2, 6, 9])) above them for 9, #11 and 13."))
        }
        let target = next.flatMap(ChordLabel.init) ?? key.flatMap { ChordLabel(noteName($0) + "maj7") } ?? ending
        let minorTarget = ["minor", "half diminished"].contains(family(target.quality))
        let arrival = noteName(target.root) + target.quality
        let approach = noteName(target.root + 2) + (minorTarget ? "m7b5" : "m7")
            + " → " + noteName(target.root + 7) + (minorTarget ? "7b9" : "7")
        ideas.append(Suggestion(title: "Lead into " + arrival,
            detail: "Split the bar before \(arrival) between \(approach). Give each chord two beats, then land on \(arrival)."))

        let endingFamily = family(ending.quality)
        let chordName = last.symbol
        if ["minor", "major", "dominant"].contains(endingFamily) {
            let third = endingFamily == "minor" ? 3 : 4
            let seventh = endingFamily == "major" ? 11 : 10
            let extensionInterval = endingFamily == "dominant" ? 1 : 2
            let extensionName = endingFamily == "dominant" ? "flat ninth" : "ninth"
            ideas.append(Suggestion(title: "Color tone · " + noteName(ending.root + extensionInterval),
                detail: "Place \(noteName(ending.root + extensionInterval)) above \(chordName) to hear its \(extensionName). Resolve it down to \(noteName(ending.root)) on the next repetition."))
            ideas.append(Suggestion(title: "Rootless ninth · " + noteName(ending.root),
                detail: "Let the bass carry \(noteName(ending.root)). Play \(pitchList(ending.root, [third, 7, seventh, 14])) in ascending order to keep both guide tones."))
        }
        let notes = last.voicing.sorted()
        if let top = notes.last {
            if Set(notes.map(pc)).count == 4 {
                // Close position immediately beneath the melody, then lower voice two.
                var drop = Set(notes.map { top - pc(top - $0) }).sorted()
                drop[2] -= 12
                let labels = drop.sorted().map(octaveName).joined(separator: " · ")
                ideas.append(Suggestion(title: "Drop 2 · " + chordName,
                    detail: "Try \(labels). Lowering the second voice from the top opens space under \(octaveName(top))."))
            }
            let targetInterval: Int
            switch target.quality {
            case let quality where quality.hasPrefix("dim") || (quality.hasPrefix("m") && !quality.hasPrefix("maj")):
                targetInterval = 3
            case "sus4", "7sus4": targetInterval = 5
            default: targetInterval = 4
            }
            let targetPitch = target.root + targetInterval
            let distanceUp = pc(targetPitch - top)
            let targetNote = top + (distanceUp > 6 ? distanceUp - 12 : distanceUp)
            let motion = top == targetNote ? "Hold" : (targetNote > top ? "Move up to" : "Move down to")
            ideas.append(Suggestion(title: "Target note · " + noteName(targetNote),
                detail: "\(motion) \(octaveName(targetNote)) from your top note \(octaveName(top)) as \(arrival) arrives."))
        }
        return ideas
    }

    private static func pitchList(_ root: Int, _ intervals: [Int]) -> String {
        intervals.map { noteName(root + $0) }.joined(separator: " · ")
    }

    private static func octaveName(_ midi: Int) -> String { noteName(midi) + String(midi / 12 - 1) }
}
