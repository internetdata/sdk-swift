import Foundation
import Testing

@testable import InternetData

/// Retried inside AsyncHTTPClient, a connection that failed held each attempt for ten seconds, and a
/// shorter timeout said only that the request had timed out.
@Suite("An API that can't be reached")
struct UnreachableTests {
    @Test("a refused connection fails at once, and not as a timeout")
    func aRefusedConnectionFailsAtOnce() async throws {
        let origin = try await TestOrigin.start { _ in .listing }
        let port = origin.port
        try await origin.stop()

        try await Self.expectAPromptFailure("http://127.0.0.1:\(port)")
    }

    @Test("a name with no address fails at once, and not as a timeout")
    func aNameWithNoAddressFailsAtOnce() async throws {
        try await Self.expectAPromptFailure("http://no-such-host.invalid")
    }

    // Nothing retries a token call, so a connection that fails once must not end a device sign-in.
    @Test("a token call keeps trying to connect")
    func aTokenCallKeepsTryingToConnect() async throws {
        let first = try await TestOrigin.start { _ in .listing }
        let port = first.port
        try await first.stop()
        // Room for the ten seconds an Apple platform may hold the first try.
        let client = InternetDataClient(options: .init(
            baseURL: try #require(URL(string: "http://127.0.0.1:\(port)")), retries: 0, timeout: .seconds(30),
        ))

        let exchange = Task { try await client.oauth.exchangeRefreshToken("token", clientID: "client") }
        try await Task.sleep(for: .milliseconds(500))
        let back = try await TestOrigin.start(port: port) { _ in
            .json(#"{"access_token":"a","token_type":"Bearer","expires_in":60}"#)
        }
        defer { Task { try? await back.stop() } }

        #expect(try await exchange.value.accessToken == "a")
    }

    private static func expectAPromptFailure(_ base: String) async throws {
        let client = InternetDataClient(options: .init(
            baseURL: try #require(URL(string: base)), retries: 0, timeout: .seconds(8),
        ))
        let started = ContinuousClock.now

        let failure = await #expect(throws: InternetDataError.self) { try await client.lookup("9.9.9.9") }

        #expect(failure?.kind == .network)
        #expect(failure?.message.hasPrefix("the request timed out") == false, "\(failure?.message ?? "")")
        #expect(ContinuousClock.now - started < .seconds(6))
    }
}
