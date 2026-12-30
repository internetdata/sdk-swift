import Foundation
import Testing

@testable import InternetData

/// Foundation reads any run of digits as a port, and one past 65535 ended the
/// process once a request was made.
@Suite("A base URL with no such port")
struct BaseURLPortTests {
    @Test(
        "every call refuses it as a bad request, not retried",
        arguments: ["65536", "99999", "99999999999999999999"],
    )
    func everyCallRefusesIt(_ port: String) async throws {
        let base = try #require(URL(string: "http://127.0.0.1:\(port)"))
        let client = InternetDataClient(options: .init(apiKey: "key", baseURL: base))
        let calls: [(String, () async throws -> Void)] = [
            ("lookup", { _ = try await client.lookup("9.9.9.9") }),
            ("myIP", { _ = try await client.myIP() }),
            ("lookupASN", { _ = try await client.lookupASN(9009) }),
            ("lookupDomain", { _ = try await client.lookupDomain("example.com") }),
            ("myEntitlement", { _ = try await client.myEntitlement() }),
            ("batch", {
                for case (_, .failure(let error)) in try await client.lookupBatch(["9.9.9.9", "1.1.1.1"]) {
                    throw error
                }
            }),
            ("list", { _ = try await client.database.list() }),
            ("download", { _ = try await client.database.downloadBytes("vpn_ip_v1", format: .mmdb) }),
            ("metadata", { _ = try await client.oauth.metadata() }),
            ("revoke", { try await client.oauth.revoke("t", clientID: "c") }),
        ]

        for (name, call) in calls {
            let failure = await #expect(throws: InternetDataError.self, "\(name)") { try await call() }

            #expect(failure?.kind == .badRequest, "\(name)")
            #expect(failure?.status == nil, "\(name)")
            #expect(failure?.message == "the base URL's port is past 65535", "\(name)")
        }
    }

    // The default transport takes the brackets off a host, and ended the process on the empty one left.
    @Test("a host of brackets alone is a bad request", arguments: ["http://%5B", "https://%5B", "http://%5B%5D"])
    func aHostOfBracketsIsRefused(_ text: String) async throws {
        let base = try #require(URL(string: text))
        let client = InternetDataClient(options: .init(apiKey: "key", baseURL: base, retries: 0))

        let failure = await #expect(throws: InternetDataError.self) { try await client.lookup("9.9.9.9") }

        #expect(failure?.kind == .badRequest)
    }

    // RFC 3986 lets a port be empty, which means the scheme's own.
    @Test("an empty port is no port", arguments: ["http://[::1]:", "http://127.0.0.1:", "http://localhost:"])
    func anEmptyPortIsTaken(_ text: String) async throws {
        let base = try #require(URL(string: text))
        let client = InternetDataClient(options: .init(baseURL: base, transport: StubTransport.answering("9.9.9.9")))

        #expect(try await client.lookup("9.9.9.9").ip == "9.9.9.9")
    }

    @Test("the last port there is is dialed")
    func theLastPortIsTaken() async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = InternetDataClient(options: .init(
            baseURL: URL(string: "http://127.0.0.1:65535")!, transport: stub,
        ))

        #expect(try await client.lookup("9.9.9.9").ip == "9.9.9.9")
    }
}
