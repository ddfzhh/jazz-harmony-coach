import Foundation
import XCTest
@testable import JazzHarmonyCoach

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
