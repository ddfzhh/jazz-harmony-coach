import Foundation
import HarmonyCore
import SwiftUI

enum CoachingModel: String, CaseIterable {
    case glm = "z-ai/glm-5.4"
    case deepseek = "deepseek/deepseek-v4-pro-0813"
    case kimi = "moonshotai/kimi-k3.1-pro"
    case opus = "anthropic/claude-opus-5.5"
    case gemini = "google/gemini-4-neon"
    case gpt = "openai/gpt-6.2-astra"
    case custom

    static let standard = CoachingModel.opus
    /// The one removed model Ky asked to drop; anything saved under a removed slug moves to the default.
    static let removedSonnet = "anthropic/claude-sonnet-4.6"

    var title: String {
        switch self {
        case .glm: "GLM 5.4"
        case .deepseek: "DeepSeek V4 Pro"
        case .kimi: "Kimi K3.1 Pro"
        case .opus: "Claude Opus 5.5"
        case .gemini: "Gemini 4 Neon"
        case .gpt: "GPT-6.2 Astra"
        case .custom: "Custom model"
        }
    }

    /// Reads a saved selection. Missing, unknown or removed slugs (Sonnet 4.6, Gemini 3.1…) become Opus 5.5.
    static func migrated(from stored: String?) -> CoachingModel {
        stored.flatMap(CoachingModel.init(rawValue:)) ?? standard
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
        didSet { defaults.set(model.rawValue, forKey: "coachingModel") }
    }
    @Published var customID: String {
        didSet { defaults.set(customID, forKey: "customModelID") }
    }
    /// The editable teaching part of the system prompt. Only stored when it differs from the default,
    /// so an untouched prompt follows future updates to the default.
    @Published var prompt: String {
        didSet {
            if prompt == CoachPrompt.defaultTeaching { defaults.removeObject(forKey: Self.promptKey) }
            else { defaults.set(prompt, forKey: Self.promptKey) }
        }
    }
    private let defaults: UserDefaults
    static let promptKey = "coachSystemPrompt"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var chosen = CoachingModel.migrated(from: defaults.string(forKey: "coachingModel"))
        var custom = defaults.string(forKey: "customModelID") ?? ""
        if chosen == .custom, custom.trimmingCharacters(in: .whitespacesAndNewlines) == CoachingModel.removedSonnet {
            chosen = .standard
            custom = ""
        }
        if defaults.string(forKey: "coachingModel") != chosen.rawValue { defaults.set(chosen.rawValue, forKey: "coachingModel") }
        if defaults.string(forKey: "customModelID") != custom { defaults.set(custom, forKey: "customModelID") }
        model = chosen
        customID = custom
        prompt = defaults.string(forKey: Self.promptKey) ?? CoachPrompt.defaultTeaching
        refreshKey()
    }

    func resetPrompt() { prompt = CoachPrompt.defaultTeaching }
    var promptIsDefault: Bool { prompt == CoachPrompt.defaultTeaching }

    /// Teaching text plus the always-appended reply format. A blank prompt falls back to the default.
    var systemPrompt: String { CoachPrompt.system(teaching: prompt) }
    var modelID: String { model == .custom ? customID.trimmingCharacters(in: .whitespacesAndNewlines) : model.rawValue }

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

    func chat(_ request: CoachRequest, thread: [ChatMessage]) async throws -> CoachReply {
        guard let key = try OpenRouter.resolveKey() else {
            keySource = nil
            throw OpenRouterError.missingKey
        }
        keySource = key.source
        let id = modelID
        guard !id.isEmpty else { throw CoachingFailure("Enter a custom model ID in Settings.") }
        return try await OpenRouter.chat(request: request, thread: thread, system: systemPrompt, model: id, key: key.value)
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
                else { Text(settings.model.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary) }
            }
            Section("Coach’s system prompt") {
                TextEditor(text: $settings.prompt)
                    .font(.system(size: 12.5))
                    .frame(height: 250)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Coach system prompt")
                HStack {
                    Button("Reset to default") { settings.resetPrompt() }.disabled(settings.promptIsDefault)
                    Spacer()
                    Text(settings.promptIsDefault ? "Using the default prompt" : "Edited · saved automatically")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup("Always added after your prompt (not editable)") {
                    Text(CoachPrompt.formatRules).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 760)
        .onDisappear { draft = "" }
    }

    private var keyStatusText: String {
        switch settings.keySource {
        case .environment:
            return "Using the OPENROUTER_API_KEY environment variable. When you send a take or a chat message to the coach, the take’s notes, timing, pedal, chords and tune go to OpenRouter."
        case .keychain:
            return "Key saved in macOS Keychain. When you send a take or a chat message to the coach, the take’s notes, timing, pedal, chords and tune go to OpenRouter."
        case nil:
            return "No API key found. Recording, playback and chord names work offline. Create a key at openrouter.ai/keys, then paste it here or set the OPENROUTER_API_KEY environment variable."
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
