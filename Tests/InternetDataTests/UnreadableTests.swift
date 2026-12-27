import Foundation
import Testing

@testable import InternetData

/// The shared cases for a 200 that is not the answer a lookup returns, and a null
/// at every depth of one that is.
@Suite("Answers that can't be read")
struct UnreadableTests {
    struct Shared: Decodable, Sendable {
        let unreadable: Cases

        struct Cases: Decodable, Sendable {
            let expect: Expect
            let controls: [Case]
            let cases: [Case]
        }

        struct Expect: Decodable, Sendable {
            let kind: String
            let retryable: Bool
        }

        struct Case: Decodable, Sendable, CustomTestStringConvertible {
            let name: String
            let text: String

            var testDescription: String { name }
        }
    }

    private static let shared = Corpus.section(Shared.self).unreadable
    private static let ip = "146.70.116.130"

    // Serves one body as the lookup's, `myIP`'s and the batch entry's.
    private static func serving(_ text: String) -> StubTransport {
        let route = StubTransport.Route(body: Data(text.utf8))
        let batch = StubTransport.Route(body: Data(#"{"results":{"\#(ip)":\#(text)},"errors":{}}"#.utf8))
        return StubTransport([ip: route, "myip": route, "batch": batch])
    }

    private static func client(_ stub: StubTransport, retries: Int) -> InternetDataClient {
        InternetDataClient(options: .init(cache: nil, retries: retries, transport: stub))
    }

    @Test("a lookup, myIP and a batch entry refuse it as a retried server error", arguments: shared.cases)
    func anUnreadableAnswerFails(_ item: Shared.Case) async throws {
        let stub = Self.serving(item.text)
        let client = Self.client(stub, retries: 1)
        let calls: [() async throws -> LookupResult] = [
            { try await client.lookup(Self.ip) },
            { try await client.myIP() },
        ]

        for call in calls {
            let failure = await #expect(throws: InternetDataError.self) { try await call() }

            #expect(failure?.kind.rawValue == Self.shared.expect.kind)
            #expect(failure?.isRetryable == Self.shared.expect.retryable)
            #expect(failure?.status == 200)
        }
        await #expect(stub.callCount == 4, "each call is sent twice")

        let results = try await client.lookupBatch([Self.ip])

        guard case .failure(let error)? = results[Self.ip] else {
            Issue.record("the batch entry was read")
            return
        }
        #expect(error.kind.rawValue == Self.shared.expect.kind)
        #expect(error.isRetryable == Self.shared.expect.retryable)
        #expect(error.status == 200)
    }

    @Test("each control is read, so a refusal is the body's doing", arguments: shared.controls)
    func aControlIsRead(_ item: Shared.Case) async throws {
        let client = Self.client(Self.serving(item.text), retries: 0)

        #expect(try await client.lookup(Self.ip).ip == Self.ip)
        #expect(try await client.myIP().ip == Self.ip)
        let results = try await client.lookupBatch([Self.ip])
        guard case .success? = results[Self.ip] else {
            Issue.record("the batch entry was refused")
            return
        }
    }

    // One member at a time of an answer holding all of them, at any depth.
    @Test("a null anywhere but a place's point is refused")
    func aNullAnywhereButAPointIsRefused() async throws {
        var whole = LookupTests.wholeAnswer()
        whole["web"] = [[
            "port": 443, "tls_ok": true, "session_ok": true, "status_code": 200, "server": "s",
            "location": "l", "title": "t", "cert_subject_cn": "cn", "cert_subject_o": "o",
            "cert_issuer_dn": "dn", "cert_browser_trusted": true, "tls_version": "1.3",
            "first_seen": "2025-08-01", "last_seen": "2026-08-01",
        ] as [String: Any]]
        whole["user_agent"] = ["agent": "Googlebot", "kind": "bot", "verdict": "verified"]
        let answer = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: whole))
        let served = StubTransport(["1.1.1.1": .init(body: Data(try Self.text(answer).utf8))])
        _ = try await Self.client(served, retries: 0).lookup("1.1.1.1", userAgent: "ua")
        let paths = Self.paths(answer, at: "")
        #expect(paths.count > 200, "the answer holds too little to show anything: \(paths.count)")

        var read: [String] = []
        for path in paths {
            let stub = StubTransport(["1.1.1.1": .init(body: Data(try Self.text(answer.setting(path, to: .null)).utf8))])
            do {
                _ = try await Self.client(stub, retries: 0).lookup("1.1.1.1", userAgent: "ua")
                read.append(path)
            } catch let error as InternetDataError {
                #expect(error.kind == .serverError && error.status == 200, "\(path): \(error)")
            }
        }

        #expect(read.sorted() == ["place.latitude", "place.longitude"])
    }

    // The AS and domain answers allow a null nowhere, so every member of every shared
    // one is served as null, one at a time.
    @Test("a null anywhere in an AS or a domain answer is refused as a retried server error")
    func aNullInAnASOrADomainAnswerIsRefused() async throws {
        let cases = Corpus.shared.lookup.filter { ["lookupAsn", "lookupDomain"].contains($0.call) }
        var read: [String] = []
        var refused = 0
        for item in cases {
            let (path, call) = try #require(ConformanceTests.route(item), "\(item.name)")
            for member in Self.paths(item.body, at: "") {
                let body = item.body.setting(member, to: .null).encoded
                let stub = StubTransport([path: .init(body: body)])
                do {
                    _ = try await call(Self.client(stub, retries: 0))
                    read.append("\(item.name): \(member)")
                } catch let error as InternetDataError {
                    #expect(
                        error.kind == .serverError && error.isRetryable && error.status == 200,
                        "\(item.name) \(member): \(error)",
                    )
                    refused += 1
                }
            }
            let first = try #require(Self.paths(item.body, at: "").first)
            let stub = StubTransport([path: .init(body: item.body.setting(first, to: .null).encoded)])
            await #expect(throws: InternetDataError.self) { _ = try await call(Self.client(stub, retries: 1)) }
            await #expect(stub.callCount == 2, "\(item.name) is asked again")
        }

        #expect(read == [])
        #expect(refused > 300, "the answers hold too little to show anything: \(refused)")
    }

    // The API may add a member, and one this release does not read may hold anything.
    @Test("a null in a member this release does not know is ignored")
    func aNullInAnUnknownMemberIsIgnored() async throws {
        var answer = StubTransport.answer(for: Self.ip)
        answer["not_yet"] = NSNull()
        answer["new_list"] = [NSNull()]
        var location = try #require(answer["location"] as? [String: Any])
        location["elevation"] = NSNull()
        answer["location"] = location
        answer["vpn"] = ["provider": "p", "not_yet": NSNull()] as [String: Any]
        answer["place"] = ["latitude": NSNull(), "longitude": NSNull(), "altitude": NSNull()]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self)
        let client = Self.client(Self.serving(text), retries: 0)

        #expect(try await client.lookup(Self.ip).vpn?.provider == "p")
        #expect(try await client.myIP().ip == Self.ip)
        let results = try await client.lookupBatch([Self.ip])
        guard case .success? = results[Self.ip] else {
            Issue.record("the batch entry was refused")
            return
        }
        for item in Corpus.shared.lookup where ["asn-free-answer", "domain-free-answer"].contains(item.name) {
            let (path, call) = try #require(ConformanceTests.route(item))
            let stub = StubTransport([path: .init(body: item.body.setting("not_yet", to: .null).encoded)])
            _ = try await call(Self.client(stub, retries: 0))
        }
    }

    private static func text(_ value: JSONValue) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    // Every member's dotted path, and every list item's.
    private static func paths(_ value: JSONValue, at path: String) -> [String] {
        let children: [(String, JSONValue)] = switch value {
        case .object(let members): members.map { ($0.key, $0.value) }
        case .array(let items): items.enumerated().map { (String($0.offset), $0.element) }
        default: []
        }
        return children.flatMap { name, child in
            let there = path.isEmpty ? name : "\(path).\(name)"
            return [there] + paths(child, at: there)
        }
    }
}
