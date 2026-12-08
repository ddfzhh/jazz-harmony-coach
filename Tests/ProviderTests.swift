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

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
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
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": Self.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class OpenRouterCheckTests: XCTestCase {
    private func canned(status: Int, body: String, contentType: String = "application/json",
                        networkError: URLError? = nil) -> URLSession {
        CannedFixture.status = status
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

    @MainActor
    func testSuggestSendsRecordingWithJSONSchemaAndReturnsValidatedNotes() async throws {
        let answer = #"{"advice":"Hold F4.","chords":[{"symbol":"Dm9","start":0}],"notes":[{"pitch":38,"start":0,"duration":0.8,"velocity":70},{"pitch":53,"start":0,"duration":0.8,"velocity":80}]}"#
        let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": answer]]]])
        let session = canned(status: 200, body: String(decoding: body, as: UTF8.self))
        let chords = Clip.sampleTwoFiveOneChords
        let request = CoachRequest(tune: "ii–V–I", key: "C", changes: [["Dm7"], ["G7"], ["Cmaj7"]], startingChange: 0,
                                   recording: .sampleTwoFiveOne, detectedChords: chords, ruleIdeas: [])
        let suggestion = try await OpenRouter.suggest(request: request, model: "anthropic/claude-sonnet-4.6", key: "test-key", session: session)
        XCTAssertEqual(suggestion.notes.map(\.pitch), [38, 53])
        XCTAssertEqual(suggestion.chords.map(\.symbol), ["Dm9"])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: CannedFixture.lastBody) as? [String: Any])
        let format = try XCTUnwrap(sent["response_format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        let messages = try XCTUnwrap(sent["messages"] as? [[String: String]])
        let recording = try XCTUnwrap(messages.last?["content"])
        XCTAssertTrue(recording.contains("\"velocity\":84"))
        XCTAssertTrue(recording.contains("\"recording\""))
    }
}
