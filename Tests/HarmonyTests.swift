import HarmonyCore
import XCTest

final class HarmonyTests: XCTestCase {
    func testSeventhChordsAcrossTwelveRoots() {
        let qualities = [
            ("maj7", [0, 4, 7, 11]), ("m7", [0, 3, 7, 10]), ("7", [0, 4, 7, 10]),
            ("m7b5", [0, 3, 6, 10]), ("dim7", [0, 3, 6, 9])
        ]
        for root in 0..<12 {
            for (suffix, intervals) in qualities {
                let chord = Harmony.detect(intervals.map { 48 + root + $0 })
                XCTAssertEqual(chord?.symbol, Harmony.noteName(root) + suffix)
            }
        }
    }

    func testExtensionsAndAlterations() {
        XCTAssertEqual(Harmony.detect([48, 52, 55, 58, 61])?.symbol, "C7b9")
        XCTAssertEqual(Harmony.detect([48, 52, 56, 58])?.symbol, "C7#5")
        XCTAssertEqual(Harmony.detect([48, 52, 58, 66])?.symbol, "C7#11")
        XCTAssertEqual(Harmony.detect([48, 52, 58, 62, 69])?.symbol, "C13")
        XCTAssertEqual(Harmony.detect([48, 52, 55, 57, 62])?.symbol, "C6/9")
        XCTAssertEqual(Harmony.detect([52, 55, 58, 62])?.symbol, "Em7b5")
    }

    func testBassInversionsIgnoreDoublingsAndInputOrder() {
        XCTAssertEqual(Harmony.detect([60, 55, 52, 59, 64])?.symbol, "Cmaj7/E")
        XCTAssertEqual(Harmony.detect([67, 60, 64, 55])?.symbol, "C/G")
        XCTAssertNil(Harmony.detect([48, 55, 60]))
    }

    func testRootlessDominantRequiresHarmonicEvidence() {
        let notes = [59, 62, 65, 69]
        XCTAssertEqual(Harmony.detect(notes)?.symbol, "Bm7b5")
        let rootless = Harmony.detect(notes, expected: "G7")
        XCTAssertEqual(rootless?.symbol, "G9")
        XCTAssertEqual(rootless?.isRootless, true)
        XCTAssertEqual(Harmony.detect(notes, key: 0)?.symbol, "G9")
        XCTAssertEqual(Harmony.detect(notes, expected: "Bm7b5", key: 0)?.symbol, "Bm7b5")
    }

    func testTranspositionPreservesBarsSlashBassAndSixNine() throws {
        let json = #"{"id":"sample","title":"Sample","tonic":0,"bars":[["Dm7","G7/B"],["C6/9"]]}"#
        let tune = try JSONDecoder().decode(Tune.self, from: Data(json.utf8))
        XCTAssertEqual(tune.changes(in: 2), [["Em7", "A7/Db"], ["D6/9"]])
    }

    func testDominantSuggestionsFollowPlayedVoicingAndDestination() {
        let event = ChordEvent(symbol: "G7", voicing: [55, 59, 62, 65], start: 0, duration: 1)
        let suggestions = Harmony.suggestions(for: [event], key: 0, next: "Cm7")
        XCTAssertTrue(suggestions.contains { $0.title.contains("Db7") })
        XCTAssertTrue(suggestions.contains { $0.detail.contains("Dm7b5 → G7b9") })
        XCTAssertTrue(suggestions.contains { $0.detail.contains("D3 · G3 · B3 · F4") })
        XCTAssertTrue(suggestions.contains { $0.title == "Target note · Eb" })
        XCTAssertTrue(suggestions.contains { $0.title.contains("Rootless") })
        XCTAssertTrue(suggestions.contains { $0.title.contains("Upper structure") })
    }
}
