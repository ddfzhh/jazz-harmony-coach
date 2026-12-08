import Foundation
import HarmonyCore

// openrouter-check: sends one jazz-coaching request to OpenRouter and prints the answer.
// Usage: openrouter-check [--model <slug>] [--suggest]
// --suggest sends the sample recorded ii-V-I take and prints the parsed, validated note sequence.

let defaultModel = "anthropic/claude-opus-5.5"

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var model = defaultModel
var modelGiven = false
var suggestMode = false
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let arg = args.removeFirst()
    if arg == "--suggest" {
        suggestMode = true
    } else if arg == "--model", !args.isEmpty {
        model = args.removeFirst()
        modelGiven = true
    } else if arg.hasPrefix("--model=") {
        model = String(arg.dropFirst("--model=".count))
        modelGiven = true
    } else if arg == "--help" || arg == "-h" {
        print("Usage: openrouter-check [--model <slug>] [--suggest]   (default model: \(defaultModel); --suggest defaults to anthropic/claude-sonnet-4.6)")
        exit(0)
    } else {
        fail("Unknown argument: \(arg). Use --help.")
    }
}

let resolved: OpenRouter.ResolvedKey
do {
    guard let key = try OpenRouter.resolveKey() else { fail(OpenRouter.missingKeyMessage, code: 2) }
    resolved = key
} catch {
    fail(error.localizedDescription)
}

if suggestMode {
    if !modelGiven { model = "anthropic/claude-sonnet-4.6" }
    print("Model: \(model)")
    let chords = Clip.sampleTwoFiveOneChords
    let request = CoachRequest(tune: "ii–V–I", key: "C", changes: [["Dm7"], ["G7"], ["Cmaj7"], ["Cmaj7"]], startingChange: 0,
                               recording: Clip.sampleTwoFiveOne, detectedChords: chords,
                               ruleIdeas: Harmony.suggestions(for: chords, key: 0, next: "Cmaj7"))
    print("Sent: \(Clip.sampleTwoFiveOne.notes.count) recorded notes (Dm7 → G7 → Cmaj7)")
    do {
        let suggestion = try await OpenRouter.suggest(request: request, model: model, key: resolved.value)
        let clip = suggestion.clip
        print("Parsed suggestion: \(suggestion.notes.count) notes, \(suggestion.chords.count) chord changes, \(String(format: "%.2f", clip.duration)) s, pitches \(Harmony.pitchLabel(clip.notes.map(\.pitch).min()!))–\(Harmony.pitchLabel(clip.notes.map(\.pitch).max()!))")
        print("Chords: " + suggestion.chords.map { "\($0.symbol)@\(String(format: "%.2f", $0.start))s" }.joined(separator: "  "))
        print("Advice: " + suggestion.advice)
        exit(0)
    } catch {
        fail("\n" + error.localizedDescription)
    }
}

let prompt = """
Key: C major. Tune: ii-V-I exercise in C.
Phrase played, in order:
1. Dm7 voicing: D3 A3 C4 F4 (root position)
2. G7 voicing: G3 B3 D4 F4 (root position)
3. Cmaj7 voicing: C3 G3 B3 E4
Suggest up to three better voicings, substitutions or target notes for this phrase, each with one sentence on why it works.
"""

print("Model: \(model)")
print("Key source: \(resolved.source == .environment ? "OPENROUTER_API_KEY environment variable" : "macOS Keychain (saved in Settings)")")
do {
    let answer = try await OpenRouter.complete(prompt: prompt, model: model, key: resolved.value)
    print("\n" + answer)
} catch {
    fail("\n" + error.localizedDescription)
}
