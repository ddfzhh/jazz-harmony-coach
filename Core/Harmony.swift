import Foundation

public struct Chord: Equatable, Sendable {
    public let symbol: String
    public let root: Int
    public let isRootless: Bool
}

public struct ChordEvent: Codable, Equatable, Sendable {
    public let symbol: String
    public let voicing: [Int]
    public let start: Double
    public let duration: Double

    public init(symbol: String, voicing: [Int], start: Double, duration: Double) {
        self.symbol = symbol
        self.voicing = voicing
        self.start = start
        self.duration = duration
    }
}

struct ChordLabel {
    let root: Int
    let quality: String
    let bass: Int?

    static func splitPitch(_ text: Substring) -> (Int, Substring)? {
        let naturals: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard let letter = text.first, var pitch = naturals[letter] else { return nil }
        var rest = text.dropFirst()
        if rest.first == "b" || rest.first == "#" {
            pitch += rest.first == "b" ? -1 : 1
            rest = rest.dropFirst()
        }
        return (Harmony.pc(pitch), rest)
    }

    init?(_ text: String) {
        guard let (pitch, suffix) = Self.splitPitch(text[...]) else { return nil }
        root = pitch
        if let slash = suffix.lastIndex(of: "/"),
           let (pitch, tail) = Self.splitPitch(suffix.suffix(from: suffix.index(after: slash))), tail.isEmpty {
            quality = String(suffix[..<slash])
            bass = pitch
        } else {
            quality = String(suffix)
            bass = nil
        }
    }

    func transposed(_ distance: Int) -> String {
        Harmony.noteName(root + distance) + quality + (bass.map { "/" + Harmony.noteName($0 + distance) } ?? "")
    }
}

public struct Tune: Codable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let tonic: Int
    public let bars: [[String]]

    public func changes(in key: Int) -> [[String]] {
        bars.map { bar in
            bar.map { ChordLabel($0)?.transposed(key - tonic) ?? $0 }
        }
    }
}

public enum Harmony {
    static func pc(_ value: Int) -> Int { (value % 12 + 12) % 12 }

    public static func noteName(_ midi: Int) -> String {
        ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"][pc(midi)]
    }

    private struct Shape {
        let quality: String
        let tones: Set<Int>
        let optional: Set<Int>
        let rootless: Bool

        init(_ quality: String, _ tones: Set<Int>, optional: Set<Int> = [], rootless: Bool = false) {
            self.quality = quality
            self.tones = tones
            self.optional = optional
            self.rootless = rootless
        }
    }

    // Required intervals identify the quality. Optional intervals survive the
    // common practice of omitting the fifth or an intermediate extension.
    private static let shapes = [
        Shape("maj7", [0, 4, 11], optional: [7]), Shape("m7", [0, 3, 10], optional: [7]),
        Shape("7", [0, 4, 10], optional: [7]), Shape("m7b5", [0, 3, 6, 10]),
        Shape("dim7", [0, 3, 6, 9]), Shape("7b9", [0, 1, 4, 10], optional: [7]),
        Shape("7#9", [0, 3, 4, 10], optional: [7]), Shape("7#5", [0, 4, 8, 10]),
        Shape("7#11", [0, 4, 6, 10], optional: [2, 7]),
        Shape("13", [0, 4, 9, 10], optional: [2, 5, 7]), Shape("6/9", [0, 2, 4, 9], optional: [7]),
        Shape("9", [0, 2, 4, 10], optional: [7]), Shape("m9", [0, 2, 3, 10], optional: [7]),
        Shape("maj9", [0, 2, 4, 11], optional: [7]), Shape("6", [0, 4, 7, 9]),
        Shape("m6", [0, 3, 7, 9]), Shape("mMaj7", [0, 3, 11], optional: [7]),
        Shape("7sus4", [0, 5, 7, 10]), Shape("", [0, 4, 7]), Shape("m", [0, 3, 7]),
        Shape("dim", [0, 3, 6]), Shape("aug", [0, 4, 8]), Shape("sus4", [0, 5, 7]),
        Shape("9", [2, 4, 7, 10], rootless: true), Shape("13", [2, 4, 9, 10], rootless: true),
        Shape("maj9", [2, 4, 7, 11], rootless: true), Shape("m9", [2, 3, 7, 10], rootless: true),
        Shape("7b9", [1, 4, 7, 10], rootless: true)
    ]

    static func family(_ quality: String) -> String {
        if quality == "m7b5" { return "half diminished" }
        if quality.hasPrefix("maj") || ["", "6", "6/9"].contains(quality) { return "major" }
        if quality.hasPrefix("m") { return "minor" }
        if ["7", "9", "13"].contains(where: { quality.hasPrefix($0) }) { return "dominant" }
        return quality
    }

    public static func detect(_ notes: [Int], expected: String? = nil, key: Int? = nil) -> Chord? {
        let pitches = Set(notes.map(pc))
        guard pitches.count >= 3, let lowest = notes.min() else { return nil }
        let bass = pc(lowest)
        let context = expected.flatMap(ChordLabel.init)
        var winner: Chord?
        var best = Int.min
        for root in 0..<12 {
            let intervals = Set(pitches.map { pc($0 - root) })
            for shape in shapes where shape.tones.isSubset(of: intervals)
                && intervals.isSubset(of: shape.tones.union(shape.optional)) {
                let chartMatch = context?.root == root && context.map { family($0.quality) == family(shape.quality) } == true
                let impliedDominant = key.map { pc($0 + 7) == root && family(shape.quality) == "dominant" } == true
                if shape.rootless && !chartMatch && !impliedDominant { continue }
                var score = root == bass ? 16 : 0
                if chartMatch { score += 60 }
                if context?.quality == shape.quality && chartMatch { score += 4 }
                if impliedDominant { score += 22 }
                if shape.rootless { score -= 4 }
                if score > best {
                    best = score
                    let slash = bass == root || shape.rootless ? "" : "/" + noteName(bass)
                    winner = Chord(symbol: noteName(root) + shape.quality + slash, root: root, isRootless: shape.rootless)
                }
            }
        }
        return winner
    }
}
