import Foundation
import HarmonyCore

// openrouter-check: sends one jazz-coaching request to OpenRouter and prints the answer.
// Usage: openrouter-check [--model <slug>]

let defaultModel = "anthropic/claude-opus-5.5"

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var model = defaultModel
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let arg = args.removeFirst()
    if arg == "--model", !args.isEmpty {
        model = args.removeFirst()
    } else if arg.hasPrefix("--model=") {
        model = String(arg.dropFirst("--model=".count))
    } else if arg == "--help" || arg == "-h" {
        print("Usage: openrouter-check [--model <slug>]   (default model: \(defaultModel))")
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
