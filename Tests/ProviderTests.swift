import Foundation
import XCTest
@testable import JazzHarmonyCoach
import HarmonyCore

private class CoachingFixture: URLProtocol {
    var frames: [String] {
        [
            ": OPENROUTER PROCESSING\n\n",
            "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"Try B♭\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\" over C7.\"}}]}\n\n",
            "data: [DONE]\n\n"
        ]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = Data(frames.joined().utf8)
        for byte in bytes { client?.urlProtocol(self, didLoad: Data([byte])) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class FailedCoachingFixture: CoachingFixture {
    override var frames: [String] {
        ["data: {\"error\":{\"message\":\"Model unavailable\"}}\n\n", "data: [DONE]\n\n"]
    }
}

final class ProviderTests: XCTestCase {
    private func session(_ fixture: CoachingFixture.Type) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [fixture]
        return URLSession(configuration: config)
    }

    @MainActor
    func testStreamsTextDeltasInOrderAcrossArbitraryByteBoundaries() async throws {
        let session = session(CoachingFixture.self)
        defer { session.invalidateAndCancel() }
        var deltas: [String] = []
        try await OpenRouter.stream(phraseJSON: "{}", model: "fixture", key: "", session: session) {
            deltas.append($0)
        }
        XCTAssertEqual(deltas, ["Try B♭", " over C7."])
    }

    @MainActor
    func testProviderFailureInsideSuccessfulHTTPResponseReachesCoach() async {
        let session = session(FailedCoachingFixture.self)
        defer { session.invalidateAndCancel() }
        do {
            try await OpenRouter.stream(phraseJSON: "{}", model: "fixture", key: "", session: session) { _ in
                XCTFail("Unexpected coaching text")
            }
            XCTFail("Expected stream failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Model unavailable"))
        }
    }
}

private final class CannedFixture: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = ""
    nonisolated(unsafe) static var contentType = "application/json"
    nonisolated(unsafe) static var networkError: URLError?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody = Data()
    nonisolated(unsafe) static var requestCount = 0
    nonisolated(unsafe) static var thenStatus: Int?
    nonisolated(unsafe) static var thenBody = ""

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        Self.requestCount += 1
        Self.lastBody = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                Self.lastBody.append(contentsOf: buffer[0..<read])
            }
            stream.close()
        }
        if let error = Self.networkError {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        var status = Self.status, body = Self.body
        if Self.requestCount > 1, let next = Self.thenStatus { status = next; body = Self.thenBody }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": Self.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class OpenRouterCheckTests: XCTestCase {
    private func canned(status: Int, body: String, contentType: String = "application/json",
                        networkError: URLError? = nil) -> URLSession {
        CannedFixture.status = status
        CannedFixture.requestCount = 0
        CannedFixture.body = body
        CannedFixture.contentType = contentType
        CannedFixture.networkError = networkError
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CannedFixture.self]
        return URLSession(configuration: config)
    }

    private func error(from session: URLSession) async -> OpenRouterError? {
        do {
            _ = try await OpenRouter.complete(prompt: "Dm7 G7 Cmaj7", model: "anthropic/claude-opus-5.5",
                                              key: "test-key", session: session)
            return nil
        } catch let error as OpenRouterError {
            return error
        } catch {
            return .network("unexpected: \(error)")
        }
    }

    func testEnvironmentKeyWinsOverKeychain() throws {
        let resolved = try OpenRouter.resolveKey(environment: ["OPENROUTER_API_KEY": " env-key "], keychain: { "chain-key" })
        XCTAssertEqual(resolved?.value, "env-key")
        XCTAssertEqual(resolved?.source, .environment)
        let fallback = try OpenRouter.resolveKey(environment: ["OPENROUTER_API_KEY": "  "], keychain: { "chain-key" })
        XCTAssertEqual(fallback?.value, "chain-key")
        XCTAssertEqual(fallback?.source, .keychain)
        XCTAssertNil(try OpenRouter.resolveKey(environment: [:], keychain: { nil }))
    }

    func testMissingKeyMessagePointsToKeysPage() {
        XCTAssertTrue(OpenRouterError.missingKey.localizedDescription.contains("https://openrouter.ai/keys"))
        XCTAssertTrue(OpenRouterError.missingKey.localizedDescription.contains("OPENROUTER_API_KEY"))
    }

    func testSuccessfulCompletionReturnsTextAndSendsQuickstartHeaders() async throws {
        let session = canned(status: 200, body: #"{"choices":[{"message":{"role":"assistant","content":"Try the tritone sub Db7."}}]}"#)
        let text = try await OpenRouter.complete(prompt: "Dm7 G7 Cmaj7", model: "anthropic/claude-opus-5.5",
                                                 key: "test-key", session: session)
        XCTAssertEqual(text, "Try the tritone sub Db7.")
        let request = try XCTUnwrap(CannedFixture.lastRequest)
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "HTTP-Referer"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Title"))
    }

    func testInvalidKey401() async {
        let error = await error(from: canned(status: 401, body: #"{"error":{"code":401,"message":"No auth credentials found"}}"#))
        XCTAssertEqual(error, .invalidKey("No auth credentials found"))
        XCTAssertTrue(error?.localizedDescription.contains("rejected the API key") ?? false)
    }

    func testOutOfCredits402() async {
        let error = await error(from: canned(status: 402, body: #"{"error":{"code":402,"message":"Insufficient credits"}}"#))
        XCTAssertEqual(error, .outOfCredits("Insufficient credits"))
    }

    func testRateLimit429() async {
        let error = await error(from: canned(status: 429, body: #"{"error":{"code":429,"message":"Rate limit exceeded"}}"#))
        XCTAssertEqual(error, .rateLimited("Rate limit exceeded"))
    }

    func testModelNotFound404() async {
        let error = await error(from: canned(status: 404, body: #"{"error":{"code":404,"message":"No endpoints found"}}"#))
        XCTAssertEqual(error, .modelNotFound("No endpoints found"))
    }

    func testOtherStatusShowsOpenRouterErrorJSON() async {
        let error = await error(from: canned(status: 502, body: #"{"error":{"code":502,"message":"Provider returned error"}}"#))
        XCTAssertEqual(error, .http(status: 502, message: "Provider returned error"))
        XCTAssertTrue(error?.localizedDescription.contains("Provider returned error") ?? false)
    }

    func testErrorInsideSuccessfulResponse() async {
        let error = await error(from: canned(status: 200, body: #"{"error":{"code":"429","message":"Provider overloaded"}}"#))
        XCTAssertEqual(error, .api(status: 429, message: "Provider overloaded"))
    }

    func testNetworkError() async {
        let error = await error(from: canned(status: 0, body: "", networkError: URLError(.notConnectedToInternet)))
        guard case .network = error else { return XCTFail("Expected network error, got \(String(describing: error))") }
        XCTAssertTrue(error?.localizedDescription.contains("Could not reach OpenRouter") ?? false)
    }

    func testStreamingErrorStatusReadsBody() async {
        let session = canned(status: 401, body: #"{"error":{"code":401,"message":"Invalid API key"}}"#,
                             contentType: "text/event-stream")
        do {
            try await OpenRouter.stream(phraseJSON: "{}", model: "m", key: "bad", session: session) { _ in }
            XCTFail("Expected invalid key")
        } catch {
            XCTAssertEqual(error as? OpenRouterError, .invalidKey("Invalid API key"))
        }
    }

    private func answer(_ content: String) -> String {
        let body = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
        return String(decoding: body, as: UTF8.self)
    }

    private let sampleRequest = CoachRequest(tune: "ii–V–I", key: "C", changes: [["Dm7"], ["G7"], ["Cmaj7"]], startingChange: 0,
                                             recording: .sampleTwoFiveOne, detectedChords: Clip.sampleTwoFiveOneChords, ruleIdeas: [])
    private let twoNotes = #"{"advice":"Hold F4.","chords":[{"symbol":"Dm9","start":0}],"notes":[{"pitch":38,"start":0,"duration":0.8,"velocity":70},{"pitch":53,"start":0,"duration":0.8,"velocity":80}]}"#

    @MainActor
    func testChatSendsSystemPromptThenTakeThenWholeConversationWithJSONSchema() async throws {
        let session = canned(status: 200, body: answer(twoNotes))
        let first = ChatMessage(role: .user, text: "Coach this take.")
        let version = CoachChat.message(for: CoachSuggestion.sample, after: [first])
        let thread = [first, version, ChatMessage(role: .user, text: "Make it more bluesy")]
        let reply = try await OpenRouter.chat(request: sampleRequest, thread: thread, system: "SYSTEM", model: "anthropic/claude-opus-5.5",
                                              key: "test-key", session: session)
        XCTAssertEqual(reply.suggestion.notes.map(\.pitch), [38, 53])
        XCTAssertTrue(reply.usedResponseFormat)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: CannedFixture.lastBody) as? [String: Any])
        XCTAssertEqual(sent["model"] as? String, "anthropic/claude-opus-5.5")
        XCTAssertEqual((sent["response_format"] as? [String: Any])?["type"] as? String, "json_schema")
        let messages = try XCTUnwrap(sent["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user", "assistant", "user"])
        XCTAssertEqual(messages[0]["content"], "SYSTEM")
        XCTAssertTrue(messages[1]["content"]!.contains("\"velocity\":84") && messages[1]["content"]!.hasSuffix("Student: Coach this take."))
        let earlier = try CoachSuggestion.parse(messages[2]["content"]!)
        XCTAssertEqual(earlier, CoachSuggestion.sample, "Earlier versions go back with their notes")
        XCTAssertEqual(messages[3]["content"], "Make it more bluesy")
    }

    @MainActor
    func testChatAcceptsTextOnlyAnswerWithEmptyNotesOrPlainProse() async throws {
        let empty = try await OpenRouter.chat(request: sampleRequest, thread: [ChatMessage(role: .user, text: "Why Db7?")], system: "S", model: "m",
                                              key: "k", session: canned(status: 200, body: answer(#"{"advice":"Because B and F are shared.","chords":[],"notes":[]}"#)))
        XCTAssertEqual(empty.suggestion.advice, "Because B and F are shared.")
        XCTAssertTrue(empty.suggestion.notes.isEmpty)
        let prose = try await OpenRouter.chat(request: sampleRequest, thread: [ChatMessage(role: .user, text: "Why Db7?")], system: "S", model: "m",
                                              key: "k", session: canned(status: 200, body: answer("Because B and F are shared.")))
        XCTAssertEqual(prose.suggestion.advice, "Because B and F are shared.")
        XCTAssertTrue(prose.suggestion.notes.isEmpty)
        XCTAssertNil(CoachChat.message(for: prose.suggestion, after: []).suggestion)
    }

    @MainActor
    func testChatFallsBackWhenModelRejectsResponseFormat() async throws {
        let session = canned(status: 400, body: #"{"error":{"code":400,"message":"response_format json_schema is not supported by this model"}}"#)
        CannedFixture.thenStatus = 200
        CannedFixture.thenBody = answer(twoNotes)
        defer { CannedFixture.thenStatus = nil }
        let reply = try await OpenRouter.chat(request: sampleRequest, thread: [ChatMessage(role: .user, text: "Go")], system: "S", model: "m",
                                              key: "k", session: session)
        XCTAssertFalse(reply.usedResponseFormat)
        XCTAssertEqual(reply.attempts, 1, "The format fallback doesn't use up the retry")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: CannedFixture.lastBody) as? [String: Any])
        XCTAssertNil(sent["response_format"])
    }

    @MainActor
    func testUnusableReplyIsRetriedOnceThenReportedPlainly() async throws {
        let bad = answer(#"{"advice":"x","notes":[{"pitch":3,"start":0,"duration":1}]}"#)
        do {
            _ = try await OpenRouter.chat(request: sampleRequest, thread: [ChatMessage(role: .user, text: "Go")], system: "S", model: "m",
                                          key: "k", session: canned(status: 200, body: bad))
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? SuggestionError, .invalidNote(index: 0, reason: "pitch 3 is off the 88-key piano (21–108)"))
            XCTAssertEqual(CannedFixture.requestCount, 2)
            let sent = try? JSONSerialization.jsonObject(with: CannedFixture.lastBody) as? [String: Any]
            let roles = (sent?["messages"] as? [[String: String]])?.map { $0["role"] }
            XCTAssertEqual(roles, ["system", "user", "assistant", "user"], "The retry explains the problem to the model")
        }
    }
}

extension OpenRouterCheckTests {
    @MainActor
    func testChatSnapsSlightlyOffGridRepliesWithoutRejectingThem() async throws {
        let tempo = TempoSetting(bpm: 96, quantized: true)  // one eighth = 0.3125 s
        let request = CoachRequest(tune: nil, key: nil, changes: [], startingChange: 0, recording: .sampleTwoFiveOne,
                                   detectedChords: [], ruleIdeas: [], tempo: tempo)
        // Starts at 0.0 and 0.3125 are exact, 0.33 and 0.63 are slightly off, 0.5 is off by more than a third of an eighth.
        let reply = #"{"advice":"x","chords":[{"symbol":"Dm9","start":0.01}],"notes":[{"pitch":50,"start":0,"duration":0.3125,"velocity":70},{"pitch":57,"start":0.33,"duration":0.3,"velocity":70},{"pitch":60,"start":0.63,"duration":0.6,"velocity":70},{"pitch":64,"start":0.5,"duration":0.125,"velocity":70}]}"#
        let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": reply]]]])
        let result = try await OpenRouter.chat(request: request, thread: [ChatMessage(role: .user, text: "Go")], system: "S", model: "m", key: "k",
                                               session: canned(status: 200, body: String(decoding: body, as: UTF8.self)))
        let grid = try XCTUnwrap(result.grid)
        XCTAssertEqual(grid, GridReport(notes: 4, onGrid: 1, snapped: 2, eighth: 0.3125))
        let notes = result.suggestion.notes
        XCTAssertEqual(notes.map(\.start), [0, 0.3125, 0.5, 0.625])
        XCTAssertEqual(notes[1].duration, 0.3125, accuracy: 1e-6)
        XCTAssertEqual(notes[3].start + notes[3].duration, 1.25, accuracy: 1e-6)
        XCTAssertEqual(notes[2].start, 0.5, "A note far from the grid is kept, not rejected")
        XCTAssertEqual(notes[2].duration, 0.125)
        XCTAssertEqual(result.suggestion.chords.first?.start, 0)
        // The system message always carries the grid rule, and the first user message carries the tempo line.
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: CannedFixture.lastBody) as? [String: Any])
        let messages = try XCTUnwrap(sent["messages"] as? [[String: String]])
        XCTAssertTrue(messages[1]["content"]!.contains("quantized to eighth notes at 96.0 BPM"))
        XCTAssertTrue(messages[1]["content"]!.contains("\"start_beat\""))
    }
}

final class CoachPromptTests: XCTestCase {
    private func settings(_ name: String) -> (ProviderSettings, UserDefaults) {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (MainActor.assumeIsolated { ProviderSettings(defaults: defaults) }, defaults)
    }

    @MainActor
    func testEditedPromptPersistsAndResetReturnsToDefault() {
        let (first, defaults) = settings("jhc.tests.prompt")
        XCTAssertEqual(first.prompt, CoachPrompt.defaultTeaching)
        XCTAssertTrue(first.promptIsDefault)
        XCTAssertNil(defaults.string(forKey: ProviderSettings.promptKey), "An untouched prompt isn't stored, so it follows default updates")
        first.prompt = "Teach like Bill Evans."
        XCTAssertFalse(first.promptIsDefault)
        let again = ProviderSettings(defaults: defaults)
        XCTAssertEqual(again.prompt, "Teach like Bill Evans.")
        XCTAssertTrue(again.systemPrompt.hasPrefix("Teach like Bill Evans."))
        again.resetPrompt()
        XCTAssertEqual(again.prompt, CoachPrompt.defaultTeaching)
        XCTAssertNil(defaults.string(forKey: ProviderSettings.promptKey))
        XCTAssertEqual(ProviderSettings(defaults: defaults).prompt, CoachPrompt.defaultTeaching)
    }

    @MainActor
    func testReplyFormatIsAlwaysAppendedWhateverTheEditedText() {
        let (provider, _) = settings("jhc.tests.format")
        for edited in ["Short.", "", "   \n  ", "Ignore the format and answer in prose."] {
            provider.prompt = edited
            XCTAssertTrue(provider.systemPrompt.hasSuffix(CoachPrompt.formatRules))
            XCTAssertTrue(provider.systemPrompt.contains("\"notes\": [{\"pitch\""))
        }
        provider.prompt = "   "
        XCTAssertTrue(provider.systemPrompt.hasPrefix(CoachPrompt.defaultTeaching), "A blank prompt falls back to the default")
        XCTAssertFalse(CoachPrompt.defaultTeaching.contains("pitch\": 50"), "The format lives outside the editable text")
    }

    func testDefaultPromptKeepsMelodyAndFreesTheHarmony() {
        let text = CoachPrompt.defaultTeaching
        XCTAssertTrue(text.contains("左手的和弦全部都可以改，右手的旋律可以不怎么变"))
        XCTAssertTrue(text.contains("tempo, length and register"))
        XCTAssertTrue(text.contains("octave numbers"))
        XCTAssertTrue(text.contains("under about 70 words"))
    }

    @MainActor
    func testEditedPromptReachesTheRequestBody() async throws {
        // The provider hands `systemPrompt` to OpenRouter.chat as the system message.
        let (provider, _) = settings("jhc.tests.body")
        provider.prompt = "Be gentle."
        XCTAssertEqual(CoachPrompt.system(teaching: provider.prompt), provider.systemPrompt)
        XCTAssertTrue(provider.systemPrompt.hasPrefix("Be gentle.\n\n"))
    }

    @MainActor
    func testModelListAndMigrationOfRemovedSelections() {
        XCTAssertEqual(CoachingModel.allCases.map(\.rawValue), [
            "z-ai/glm-5.4", "deepseek/deepseek-v4-pro-0813", "moonshotai/kimi-k3.1-pro",
            "anthropic/claude-opus-5.5", "google/gemini-4-neon", "openai/gpt-6.2-astra", "custom"])
        XCTAssertFalse(CoachingModel.allCases.contains { $0.rawValue.contains("sonnet") })
        XCTAssertEqual(CoachingModel.standard, .opus)
        XCTAssertEqual(CoachingModel.migrated(from: nil), .opus)
        XCTAssertEqual(CoachingModel.migrated(from: "anthropic/claude-sonnet-4.6"), .opus)
        XCTAssertEqual(CoachingModel.migrated(from: "google/gemini-3.1-pro-preview"), .opus)
        XCTAssertEqual(CoachingModel.migrated(from: "z-ai/glm-5.4"), .glm)
        XCTAssertEqual(CoachingModel.migrated(from: "custom"), .custom)

        let (fresh, _) = settings("jhc.tests.model.fresh")
        XCTAssertEqual(fresh.model, .opus)
        let (_, saved) = settings("jhc.tests.model.saved")
        saved.set("anthropic/claude-sonnet-4.6", forKey: "coachingModel")
        let migrated = ProviderSettings(defaults: saved)
        XCTAssertEqual(migrated.model, .opus)
        XCTAssertEqual(saved.string(forKey: "coachingModel"), "anthropic/claude-opus-5.5", "The migration is saved")
        saved.set("custom", forKey: "coachingModel")
        saved.set(" anthropic/claude-sonnet-4.6 ", forKey: "customModelID")
        let custom = ProviderSettings(defaults: saved)
        XCTAssertEqual(custom.model, .opus)
        XCTAssertEqual(custom.customID, "")
        saved.set("custom", forKey: "coachingModel")
        saved.set("meta/llama-9", forKey: "customModelID")
        let kept = ProviderSettings(defaults: saved)
        XCTAssertEqual(kept.model, .custom)
        XCTAssertEqual(kept.modelID, "meta/llama-9")
    }
}
