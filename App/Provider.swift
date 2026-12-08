import Foundation
import HarmonyCore
import SwiftUI

enum CoachingModel: String, CaseIterable {
    case opus = "anthropic/claude-opus-5.5"
    case sonnet = "anthropic/claude-sonnet-4.6"
    case gemini = "google/gemini-3.1-pro-preview"
    case custom

    var title: String {
        switch self {
        case .opus: "Claude Opus 5.5"
        case .sonnet: "Claude Sonnet 4.6"
        case .gemini: "Gemini 3.1 Pro Preview"
        case .custom: "Custom model"
        }
    }
}

private struct CoachingFailure: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class ProviderSettings: ObservableObject {
    @Published private(set) var keySource: OpenRouter.KeySource?
    @Published private(set) var keychainError: String?
    var hasKey: Bool { keySource != nil }
    @Published var model: CoachingModel {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "coachingModel") }
    }
    @Published var customID: String {
        didSet { UserDefaults.standard.set(customID, forKey: "customModelID") }
    }

    init() {
        let defaults = UserDefaults.standard
        model = defaults.string(forKey: "coachingModel").flatMap(CoachingModel.init(rawValue:)) ?? .sonnet
        customID = defaults.string(forKey: "customModelID") ?? ""
        refreshKey()
    }

    /// Re-reads the key: OPENROUTER_API_KEY first, then the Keychain.
    func refreshKey() {
        do {
            keySource = try OpenRouter.resolveKey()?.source
            keychainError = nil
        } catch {
            keySource = nil
            keychainError = error.localizedDescription
        }
    }

    func saveKey(_ input: String) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw CoachingFailure("Enter an OpenRouter key first.") }
        try OpenRouterKeychain.write(key)
        refreshKey()
    }

    func removeKey() throws {
        try OpenRouterKeychain.remove()
        refreshKey()
    }

    func stream(phraseJSON: String, onDelta: (String) -> Void) async throws {
        guard let key = try OpenRouter.resolveKey() else {
            keySource = nil
            throw OpenRouterError.missingKey
        }
        keySource = key.source
        let modelID = model == .custom ? customID.trimmingCharacters(in: .whitespacesAndNewlines) : model.rawValue
        guard !modelID.isEmpty else { throw CoachingFailure("Enter a custom model ID in Settings.") }
        try await OpenRouter.stream(phraseJSON: phraseJSON, model: modelID, key: key.value, onDelta: onDelta)
    }
}

struct ProviderSettingsView: View {
    @ObservedObject var settings: ProviderSettings
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section("OpenRouter") {
                SecureField(settings.hasKey ? "Replace saved API key" : "API key", text: $draft)
                HStack {
                    Button("Save key") {
                        update { try settings.saveKey(draft) }
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if settings.hasKey {
                        Button("Remove key", role: .destructive) { update { try settings.removeKey() } }
                    }
                }
                Text(keyStatusText)
                    .font(.callout).foregroundStyle(.secondary)
                Link("Create a key at openrouter.ai/keys", destination: URL(string: "https://openrouter.ai/keys")!)
                    .font(.callout)
                if let problem = error ?? settings.keychainError {
                    Text(problem).foregroundStyle(.red)
                }
            }
            Section("Coaching model") {
                Picker("Model", selection: $settings.model) {
                    ForEach(CoachingModel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if settings.model == .custom { TextField("Model ID", text: $settings.customID, prompt: Text("provider/model-name")) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 365)
        .onDisappear { draft = "" }
    }

    private var keyStatusText: String {
        switch settings.keySource {
        case .environment:
            return "Using the OPENROUTER_API_KEY environment variable. Each finished phrase sends its voicings, tune changes and rule suggestions to OpenRouter for coaching."
        case .keychain:
            return "Key saved in macOS Keychain. Each finished phrase sends its voicings, tune changes and rule suggestions to OpenRouter for coaching."
        case nil:
            return "No API key found. Chord names and rule suggestions work offline. Create a key at openrouter.ai/keys, then paste it here or set the OPENROUTER_API_KEY environment variable."
        }
    }

    private func update(_ operation: () throws -> Void) {
        do {
            try operation()
            draft = ""
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
