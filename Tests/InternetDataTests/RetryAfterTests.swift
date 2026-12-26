import Foundation
import Testing

@testable import InternetData

/// The shared cases for the `Retry-After` a 429 carries.
@Suite("Retry-After values")
struct RetryAfterTests {
    struct Shared: Decodable, Sendable {
        let retryAfter: Cases

        struct Cases: Decodable, Sendable {
            let status: Int
            let body: JSONValue
            let cases: [Case]
        }

        struct Case: Decodable, Sendable, CustomTestStringConvertible {
            let value: String
            /// `wait`, `backoff` or `quota`.
            let expect: String

            var testDescription: String { "\(expect): \(value)" }
        }
    }

    private static let shared = Corpus.section(Shared.self).retryAfter

    @Test("is a wait only in the forms HTTP has, and never slept past the bound", arguments: shared.cases)
    func aRetryAfterIsReadStrictly(_ item: Shared.Case) async throws {
        var route = StubTransport.Route(
            status: Self.shared.status, body: try JSONEncoder().encode(Self.shared.body),
        )
        route.headers = ["Retry-After": item.value]
        let stub = StubTransport(["9.9.9.9": route])
        let client = InternetDataClient(options: .init(cache: nil, retries: 1, transport: stub))
        let started = ContinuousClock.now

        let failure = await #expect(throws: InternetDataError.self) { try await client.lookup("9.9.9.9") }

        switch item.expect {
        case "wait", "backoff":
            #expect(failure?.kind == .rateLimited)
            await #expect(stub.callCount == 2)
        case "quota":
            #expect(failure?.kind == .quotaExceeded)
            await #expect(stub.callCount == 1)
        default:
            Issue.record("unknown expectation \(item.expect)")
        }
        #expect(ContinuousClock.now - started < .seconds(10))
    }
}
