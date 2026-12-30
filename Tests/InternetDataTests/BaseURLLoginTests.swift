import Foundation
import Testing

@testable import InternetData

/// A password holding a raw `/`, `?` or `#` ends the host early: `https://alice:123/456@host` names the host
/// `alice` and port 123, where the API key would go.
@Suite("A password past the host")
struct BaseURLLoginTests {
    // Past the corpus: a password ending at a `/` before the `@`, an `@` in a path, a query or a
    // fragment, and a backslash, a `//` or a second `@` ahead of one.
    @Test(
        "every call refuses it as a bad request and sends nothing",
        arguments: Corpus.shared.baseUrlLogin.refused + [
            "https://alice:123/x/@gateway/v1", "https://alice:/x/@gateway",
            "https://proxy.example.test/v1/@edge", "https://user:pw@proxy.example.test/v1/@edge",
            "https://[::1]/v1/@edge", "https://proxy.example.test/a@b", "https://proxy.example.test/@v1",
            "https://proxy.example.test?key=a@b", "https://proxy.example.test/v1#a@b",
            "https://alice:12/3\\@gateway", "https://alice://456@gateway", "https://alice:123//@gateway",
            "https://alice:p@ss/word@gateway", "https://alice:12/3\t@gateway", "http:alice:123@gateway",
            // The OAuth calls go to the host with its `api.` dropped, which must not lose the `@`.
            "https://api.alice:12/3@gateway", "https://api.alice:12?3@gateway", "https://api-a.alice:12#3@gateway",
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

    // A literal `@` in a path is written `%40`, and the one that ends a login before the host stays.
    @Test(
        "a base URL with a login before its host, or an @ written %40, is used",
        arguments: Corpus.shared.baseUrlLogin.accepted + [
            "https://proxy.example.test/v1/%40edge", "https://user:p%40ss@proxy.example.test/v1/%40edge",
            "https://[::1]/v1/%40edge",
        ],
    )
    func aLoginOrAnEncodedAtIsTaken(_ text: String) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = InternetDataClient(options: .init(
            baseURL: try #require(URL(string: text)), transport: stub,
        ))

        #expect(try await client.lookup("9.9.9.9").ip == "9.9.9.9")
        await #expect(stub.callCount == 1)
    }
}
