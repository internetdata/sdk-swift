import Foundation
import Testing

@testable import InternetData

/// One IPv6 address has many spellings: zero groups written out or padded, hex in
/// either case. The cache, the board of requests in the air and the request
/// itself read the one text the API answers it in, so a spelling is no new entry
/// and no new request. The groups are the corpus's `ipv6Spellings`.
@Suite("IPv6 spellings")
struct IPv6SpellingTests {
    let corpus = Corpus.shared

    @Test("every spelling of an address is one request, for its canonical text")
    func everySpellingIsOneRequest() async throws {
        for group in corpus.ipv6Spellings {
            let stub = Self.origin(group)
            let client = Self.client(stub)
            var answered: [String] = []
            for ip in group.ips {
                answered.append(try await client.lookup(ip).ip)
            }
            let calls = await stub.calls
            #expect(calls == [group.carries], "\(group.carries) (\(group.why)): \(calls.count) requests, \(calls)")
            #expect(answered == Array(repeating: group.carries, count: group.ips.count), "\(group.carries): answers")
        }
    }

    @Test("spellings looked up at once share one request")
    func concurrentSpellingsShareOneRequest() async throws {
        for group in corpus.ipv6Spellings {
            let stub = Self.origin(group, delay: .milliseconds(300))
            let client = Self.client(stub)
            try await withThrowingTaskGroup(of: Void.self) { tasks in
                for ip in group.ips {
                    tasks.addTask { _ = try await client.lookup(ip) }
                }
                try await tasks.waitForAll()
            }
            let calls = await stub.calls
            #expect(calls == [group.carries], "\(group.carries): \(calls.count) requests, \(calls)")
        }
    }

    @Test("a batch of spellings sends the address once and keys each answer as passed")
    func aBatchSendsTheAddressOnce() async throws {
        for group in corpus.ipv6Spellings {
            let stub = Self.origin(group)
            let client = Self.client(stub)
            let results = try await client.lookupBatch(group.ips)
            let sent = await stub.batchIps
            #expect(sent == [group.carries], "\(group.carries): the batch body held \(sent.count) addresses, \(sent)")
            #expect(results.keys == group.ips, "\(group.carries): keyed as passed")
            for ip in group.ips {
                #expect(try results[ip]?.get().ip == group.carries, "\(ip): batch answer")
            }
            // Landed under the canonical text, so a lookup of any spelling is a hit.
            _ = try await client.lookup(group.ips[group.ips.count - 1])
            #expect(await stub.callCount == 1, "\(group.carries): a lookup after the batch")
        }
    }

    @Test("a batch sends the first spelling's agent under the canonical text")
    func aBatchKeysTheAgentByTheTextItSends() async throws {
        for group in corpus.ipv6Spellings {
            let origin = AgentOrigin()
            let client = InternetDataClient(options: .init(apiKey: "key", retries: 0, transport: origin))
            let agent = LookupUserAgentTests.googlebot
            let results = try await client.lookupBatch(group.ips, userAgents: [group.ips[0]: agent])
            let bodies = await origin.batchBodies
            #expect(bodies.count == 1, "\(group.carries): one request")
            #expect(bodies.first?["ips"] as? [String] == [group.carries], "\(group.carries): the batch body")
            #expect(
                bodies.first?["user_agents"] as? [String: String] == [group.carries: agent],
                "\(group.carries): the agents are keyed as the address is sent",
            )
            #expect(results.keys == group.ips)
            for ip in group.ips {
                #expect(try results[ip]?.get().userAgent?.agent == agent, "\(ip): carries the verdict")
            }
        }
    }

    // RFC 5952: lowercase hex, no leading zeros, the first longest run of two or
    // more zero groups as `::`, and no `::` for one zero group. What is no plain
    // IPv6 address is sent as given, for the API to judge.
    @Test("the text sent is RFC 5952's, and a zoned address is sent as given")
    func theTextSentIsCanonical() async throws {
        let cases: [(passed: String, sent: String)] = [
            ("2606:4700:0:0:1:0:0:1111", "2606:4700::1:0:0:1111"),
            ("2606:4700:0:1:0:0:0:1111", "2606:4700:0:1::1111"),
            ("2606:4700:4700:1:0:0:0:0", "2606:4700:4700:1::"),
            ("2606:4700:0:4700:1:2:3:4", "2606:4700:0:4700:1:2:3:4"),
            ("2A00:1450:4001:0801:0000:0000:0000:200E", "2a00:1450:4001:801::200e"),
            ("2606:4700:4700::1111", "2606:4700:4700::1111"),
            ("0:0:0:0:0:ffff:808:808", "8.8.8.8"),
            ("::FFFF:8.8.8.8", "8.8.8.8"),
            ("8.8.8.8", "8.8.8.8"),
            ("2A00:1450::1%eth0", "2A00:1450::1%eth0"),
        ]
        for (passed, sent) in cases {
            let route = StubTransport.Route.json(StubTransport.answer(for: sent))
            let stub = StubTransport(Dictionary(
                [passed, sent].map { ($0, route) }, uniquingKeysWith: { first, _ in first },
            ))
            _ = try await Self.client(stub).lookup(passed)
            #expect(await stub.calls == [sent], "\(passed) is sent as \(sent)")
        }
    }

    @Test("a bogon is answered locally, with the ip it was passed as")
    func aBogonKeepsTheIpItWasPassedAs() async throws {
        let stub = StubTransport()
        let client = Self.client(stub)
        let spelling = "FE80:0:0:0:0:0:0:1"
        let lookup = try await client.lookup(spelling)
        #expect(lookup.isBogon)
        #expect(lookup.ip == spelling)
        let results = try await client.lookupBatch([spelling, "fe80::1"])
        #expect(results.keys == [spelling, "fe80::1"])
        #expect(try results[spelling]?.get().ip == spelling)
        #expect(try results["fe80::1"]?.get().ip == "fe80::1")
        await #expect(stub.callCount == 0, "a bogon must not reach the network")
    }

    /// An origin answering every spelling of the group, so that what counts is how
    /// many requests arrive and for which text, never whether one was answered.
    static func origin(_ group: Corpus.SpellingCase, delay: Duration? = nil) -> StubTransport {
        let route = StubTransport.Route.json(StubTransport.answer(for: group.carries))
        return StubTransport(
            Dictionary(([group.carries] + group.ips).map { ($0, route) }, uniquingKeysWith: { first, _ in first }),
            delay: delay,
        )
    }

    static func client(_ transport: StubTransport) -> InternetDataClient {
        InternetDataClient(options: .init(retries: 0, transport: transport))
    }
}
