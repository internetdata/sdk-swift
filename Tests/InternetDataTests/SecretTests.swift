import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import InternetData

/// The API key and a login in the base URL reach nothing this library prints, nor
/// a link meant for a person's browser.
@Suite("Secrets")
struct SecretTests {
    private static let secrets = ["sk-key-4f1c9e", "alice", "pw-77d0aa"]
    private static let base = URL(string: "https://alice:pw-77d0aa@api.example.com")!

    private struct Holder {
        let client: InternetDataClient
    }

    private static func printed(_ value: Any) -> String {
        var dumped = ""
        dump(value, to: &dumped)
        var printed = ""
        print(value, to: &printed)
        return [dumped, printed, String(reflecting: value), String(describing: value)].joined(separator: "\n")
    }

    @Test("printing or dumping the client, its database, its oauth or its options shows neither")
    func printingShowsNoSecret() {
        let options = InternetDataClient.Options(apiKey: Self.secrets[0], baseURL: Self.base)
        let client = InternetDataClient(options: options)
        let values: [(String, Any)] = [
            ("client", client), ("database", client.database), ("oauth", client.oauth), ("options", options),
            ("a value holding the client", Holder(client: client)), ("a list of clients", [client]),
        ]

        for (name, value) in values {
            let text = Self.printed(value)
            for secret in Self.secrets {
                #expect(!text.contains(secret), "\(name) shows \(secret)")
            }
        }
        #expect(Self.printed(client).contains("api.example.com"), "the host is still shown")
    }

    @Test("the authorization URL carries no login from the base URL")
    func theAuthorizationURLCarriesNoLogin() throws {
        let client = InternetDataClient(options: .init(baseURL: Self.base))

        let url = try client.oauth.authorizationURL(
            clientID: "c", redirectURI: "http://127.0.0.1/cb", codeChallenge: "x",
        )

        #expect(url.user == nil && url.password == nil)
        #expect(!url.absoluteString.contains("alice") && !url.absoluteString.contains("pw-77d0aa"))
        #expect(url.absoluteString.hasPrefix("https://example.com/oauth/authorize?"))
    }

    // A transport of the caller's own may quote the whole URL, as URLSession's does.
    @Test("an error from a transport that quotes the URL repeats no login")
    func aQuotingTransportRepeatsNoLogin() async throws {
        let client = InternetDataClient(options: .init(
            baseURL: Self.base, cache: nil, retries: 0, transport: QuotingEveryURL(),
        ))
        let calls: [(String, () async throws -> Void)] = [
            ("lookup", { _ = try await client.lookup("9.9.9.9") }),
            ("myIP", { _ = try await client.myIP() }),
            ("list", { _ = try await client.database.list() }),
            ("metadata", { _ = try await client.oauth.metadata() }),
        ]

        for (name, call) in calls {
            let failure = await #expect(throws: InternetDataError.self, "\(name)") { try await call() }
            let text = failure.map { Self.printed($0) } ?? ""
            #expect(failure?.message.contains("example.com") == true, "\(name): \(text)")
            #expect(!text.contains("alice") && !text.contains("pw-77d0aa"), "\(name): \(text)")
        }
    }

    @Test("dumping a PKCE pair shows no verifier")
    func dumpingAPkcePairShowsNoVerifier() {
        let pkce = InternetDataClient().oauth.createPkce()

        #expect(!Self.printed(pkce).contains(pkce.verifier))
        #expect(Self.printed(pkce).contains(pkce.challenge))
    }

    @Test("calls on a base URL with a login still go out, and no error repeats it")
    func aLoginNeverReachesAnError() async throws {
        let answer = StubTransport.answerJSON(for: "9.9.9.9")
        let api = try await TestOrigin.start { path in
            path == "/9.9.9.9" ? .json(answer) : .init(status: .internalServerError)
        }
        defer { Task { try? await api.stop() } }
        for port in [api.port, 1] {
            let client = InternetDataClient(options: .init(
                apiKey: Self.secrets[0], baseURL: URL(string: "http://alice:pw-77d0aa@127.0.0.1:\(port)")!,
                cache: nil, retries: 0, timeout: port == api.port ? .seconds(30) : .seconds(1),
            ))
            if port == api.port {
                #expect(try await client.lookup("9.9.9.9").ip == "9.9.9.9")
                #expect(api.receivedAuthorizations == ["Bearer \(Self.secrets[0])"])
            }
            let calls: [(String, () async throws -> Void)] = [
                ("myIP", { _ = try await client.myIP() }),
                ("list", { _ = try await client.database.list() }),
                ("download", { _ = try await client.database.downloadBytes("vpn_ip_v1", format: .mmdb) }),
                ("metadata", { _ = try await client.oauth.metadata() }),
                ("revoke", { try await client.oauth.revoke("t", clientID: "c") }),
                ("batch", {
                    for case (_, .failure(let error)) in try await client.lookupBatch(["1.1.1.1"]) {
                        throw error
                    }
                }),
            ]
            for (name, call) in calls {
                let failure = await #expect(throws: (any Error).self, "\(name)") { try await call() }
                let text = failure.map { Self.printed($0) + $0.localizedDescription } ?? ""
                for secret in Self.secrets {
                    #expect(!text.contains(secret), "\(name): \(text)")
                }
            }
        }
    }
}

/// Fails every request with an error holding its whole URL.
private struct QuotingEveryURL: ClientTransport {
    struct Quoting: Error {
        let url: String
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        throw Quoting(url: baseURL.absoluteString + (request.path ?? ""))
    }
}
