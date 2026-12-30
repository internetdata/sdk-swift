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
