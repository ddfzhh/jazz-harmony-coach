import Foundation
import HarmonyCore

// openrouter-check: sends one jazz-coaching request to OpenRouter and prints the answer.
// Usage: openrouter-check [--model <slug>] [--suggest [--followup <text>]]
// --suggest sends the sample recorded ii-V-I take and prints the parsed, validated note sequence.

let defaultModel = "anthropic/claude-opus-5.5"

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var model = defaultModel
var modelGiven = false
var suggestMode = false
var followup: String?
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let arg = args.removeFirst()
    if arg == "--suggest" {
        suggestMode = true
    } else if arg == "--followup", !args.isEmpty {
        followup = args.removeFirst()
    } else if arg == "--model", !args.isEmpty {
        model = args.removeFirst()
        modelGiven = true
    } else if arg.hasPrefix("--model=") {
        model = String(arg.dropFirst("--model=".count))
        modelGiven = true
    } else if arg == "--help" || arg == "-h" {
        print("Usage: openrouter-check [--model <slug>] [--suggest [--followup <text>]]   (default model: \(defaultModel))")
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
    if !modelGiven { model = defaultModel }
    print("Model: \(model)")
    // A loosely played ii-V-I (really 96 BPM, notes up to ~40 ms early or late), tidied the way the app does it.
    let raw = Clip.sampleJittered(bpm: 96)
    let estimate = Quantizer.estimateTempo(raw)
    let tempo = (estimate.bpm * 2).rounded() / 2
    let tidy = Quantizer.quantize(raw, bpm: tempo)
    let chords = Quantizer.snap(Clip.sampleJitteredChords(of: raw), bpm: tempo, origin: tidy.origin)
    let request = CoachRequest(tune: "ii–V–I", key: "C", changes: [["Dm7"], ["G7"], ["Cmaj7"], ["Cmaj7"]], startingChange: 0,
                               recording: tidy.clip, detectedChords: chords,
                               ruleIdeas: Harmony.suggestions(for: chords, key: 0, next: "Cmaj7"),
                               tempo: TempoSetting(bpm: tempo, quantized: true))
    print("Sent: \(raw.notes.count) notes played unevenly at 96 BPM; estimated \(tempo) BPM; quantized to eighths of \(String(format: "%.4f", 30 / tempo)) s")
    let thread = [ChatMessage(role: .user, text: CoachChat.defaultAsk)]
    let started = ContinuousClock.now
    do {
        let reply = try await OpenRouter.chat(request: request, thread: thread, system: CoachPrompt.system(teaching: CoachPrompt.defaultTeaching),
                                              model: model, key: resolved.value)
        let took = started.duration(to: .now)
        let suggestion = reply.suggestion
        let clip = suggestion.clip
        print("Result: VALID playable sequence in \(String(format: "%.1f", Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18)) s")
        if let grid = reply.grid {
            print("Grid: \(grid.onGrid) of \(grid.notes) notes already on the eighth-note grid; \(grid.snapped) slightly off and snapped; \(grid.notes - grid.onGrid - grid.snapped) left as played")
            let starts = suggestion.notes.map { $0.start / grid.eighth }
            print("Starts in eighths: " + Set(starts.map { String(format: "%.2f", $0) }).sorted { Double($0)! < Double($1)! }.joined(separator: " "))
        }
        print("Response format: \(reply.usedResponseFormat ? "json_schema accepted" : "json_schema rejected, prompt-only fallback"), \(reply.attempts) attempt(s)")
        print("Parsed suggestion: \(suggestion.notes.count) notes, \(suggestion.chords.count) chord changes, \(String(format: "%.2f", clip.duration)) s, pitches \(Harmony.pitchLabel(clip.notes.map(\.pitch).min()!))–\(Harmony.pitchLabel(clip.notes.map(\.pitch).max()!))")
        print("Chords: " + suggestion.chords.map { "\($0.symbol)@\(String(format: "%.2f", $0.start))s" }.joined(separator: "  "))
        print("Advice: " + suggestion.advice)
        if let followup {
            let first = CoachChat.message(for: suggestion, after: thread)
            let next = thread + [first, ChatMessage(role: .user, text: followup)]
            let began = ContinuousClock.now
            let second = try await OpenRouter.chat(request: request, thread: next, system: CoachPrompt.system(teaching: CoachPrompt.defaultTeaching),
                                                   model: model, key: resolved.value)
            let took = began.duration(to: .now)
            print("\nFollow-up “\(followup)”: \(second.suggestion.notes.count) notes, \(second.suggestion.chords.map(\.symbol).joined(separator: " ")), in \(String(format: "%.1f", Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18)) s")
            print("Advice: " + second.suggestion.advice)
        }
        exit(0)
    } catch {
        fail("Result: FAILED after \(started.duration(to: .now))\n" + error.localizedDescription)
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
