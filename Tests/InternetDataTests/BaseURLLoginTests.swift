import Foundation
import Testing

@testable import InternetData

/// A password holding a raw `/`, `?` or `#` ends the host early: `https://alice:123/456@host` names the host
/// `alice` and port 123, where the API key would go.
@Suite("A password past the host")
struct BaseURLLoginTests {
    // The last two end the password at a `/` just before the `@`, in front of a host with no dot.
    @Test(
        "every call refuses it as a bad request and sends nothing",
        arguments: Corpus.shared.baseUrlLogin.refused + [
            "https://alice:123/x/@gateway/v1", "https://alice:/x/@gateway",
        ],
    )
    func everyCallRefusesIt(_ text: String) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = InternetDataClient(options: .init(
            apiKey: "key", baseURL: try #require(URL(string: text)), transport: stub,
        ))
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
            // No request, but the link it makes is one a browser would open.
            ("authorizationURL", {
                _ = try client.oauth.authorizationURL(
                    clientID: "c", redirectURI: "http://127.0.0.1/cb", codeChallenge: "x",
                )
            }),
        ]

        for (name, call) in calls {
            let failure = await #expect(throws: InternetDataError.self, "\(name)") { try await call() }

            #expect(failure?.kind == .badRequest, "\(name)")
            #expect(failure?.status == nil, "\(name)")
            let message = failure?.message ?? ""
            for part in ["alice", "123", "456", "internetdata", "gateway", "https:"] {
                #expect(!message.contains(part), "\(name): \(message)")
            }
        }
        await #expect(stub.callCount == 0)
    }

    // A literal `@` in a path goes percent-encoded, and one that opens a later segment stays as it is.
    @Test(
        "a base URL whose @ is a path's own is used",
        arguments: Corpus.shared.baseUrlLogin.accepted + [
            "https://proxy.example.test/v1/@edge", "https://user:pw@proxy.example.test/v1/@edge",
            "https://[::1]/v1/@edge",
        ],
    )
    func aPathsOwnAtIsTaken(_ text: String) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = InternetDataClient(options: .init(
            baseURL: try #require(URL(string: text)), transport: stub,
        ))

        #expect(try await client.lookup("9.9.9.9").ip == "9.9.9.9")
        await #expect(stub.callCount == 1)
    }
}
