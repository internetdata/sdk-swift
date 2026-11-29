import Foundation
import Testing

@testable import InternetData

/// An answer with `cap_reached` true raises `quota_exceeded`, status 200, never
/// retried, carrying the answer as its `result`. The corpus pins it for a lookup and
/// a batch entry (`ConformanceTests`); this is what it leaves open: the other calls,
/// the paths a cache and a shared flight add, and what must NOT raise.
@Suite("A capped answer raises")
struct CappedAnswerTests {
    static let address = "146.70.116.130"
    static let message = "this organization's lookups with every field are used up; this answer has the basics"

    enum Call: String, CaseIterable, Sendable {
        case lookup, myIP, asn, domain

        var route: String {
            switch self {
            case .lookup: CappedAnswerTests.address
            case .myIP: "myip"
            case .asn: "asn/9009"
            case .domain: "domain/example.com"
            }
        }

        func body(capReached: Bool?) -> [String: Any] {
            var answer: [String: Any]
            switch self {
            case .lookup, .myIP:
                answer = StubTransport.answer(for: CappedAnswerTests.address)
            case .asn:
                answer = [
                    "asn": 9009, "name": "M247 Europe SRL", "country": "RO", "registry": "ripe",
                    "allocated": "2005-06-06", "domain": "m247global.com",
                ]
            case .domain:
                answer = [
                    "domain": "example.com", "is_registered": true, "has_a": true, "has_aaaa": false,
                    "has_mx": false, "has_ns": true, "has_cname": false,
                ]
            }
            answer["cap_reached"] = capReached
            return answer
        }

        /// The call, answered or raised, as what it answered.
        func run(_ client: InternetDataClient, retries: Int? = nil) async throws -> CappedAnswer {
            switch self {
            case .lookup: .lookup(try await client.lookup(CappedAnswerTests.address, retries: retries))
            case .myIP: .lookup(try await client.myIP(retries: retries))
            case .asn: .asn(try await client.lookupASN(9009, retries: retries))
            case .domain: .domain(try await client.lookupDomain("example.com", retries: retries))
            }
        }
    }

    @Test("every call raises quota_exceeded once, never retried, with its own answer", arguments: Call.allCases)
    func everyCallRaises(_ call: Call) async throws {
        let stub = StubTransport([call.route: .json(call.body(capReached: true))])
        let client = Self.client(stub, retries: 2)

        for retries in [nil, 5] {
            let failure = await #expect(throws: InternetDataError.self, "\(call) with retries \(String(describing: retries))") {
                _ = try await call.run(client, retries: retries)
            }
            let error = try #require(failure)
            #expect(error.kind == .quotaExceeded)
            #expect(error.status == 200)
            #expect(error.message == Self.message)
            #expect(!error.isRetryable)
            #expect(error.retryAfter == nil)

            switch (call, error.result) {
            case (.lookup, .lookup(let answer)?), (.myIP, .lookup(let answer)?):
                #expect(answer.capReached == true)
                #expect(answer.location.country == "AT", "the basics are still there")
                #expect(answer.isVpn == nil && answer.isBot == nil && answer.company == nil)
            case (.asn, .asn(let answer)?):
                #expect(answer.capReached == true && answer.asn == 9009 && answer.name == "M247 Europe SRL")
            case (.domain, .domain(let answer)?):
                #expect(answer.capReached == true && answer.domain == "example.com" && answer.isRegistered)
            default:
                Issue.record("\(call): the result is \(String(describing: error.result))")
            }
        }
        if call == .lookup {
            await #expect(stub.callCount == 1, "the second call was a cache hit")
        } else {
            await #expect(stub.callCount == 2, "an uncached call is sent once each, never retried")
        }
    }

    @Test("a client without a cache raises on every call, one request each")
    func noCacheRaisesEachTime() async throws {
        let stub = StubTransport([Self.address: .json(Call.lookup.body(capReached: true))])
        let client = Self.client(stub, cache: nil)

        for _ in 1...3 {
            let failure = await #expect(throws: InternetDataError.self) {
                _ = try await client.lookup(Self.address)
            }
            #expect(failure?.kind == .quotaExceeded)
        }

        await #expect(stub.callCount == 3)
    }

    @Test("a catch carries on with the basics")
    func aCatchCarriesOn() async throws {
        let client = Self.client(StubTransport([Self.address: .json(Call.lookup.body(capReached: true))]))

        var country: String?
        do {
            let result = try await client.lookup(Self.address)
            country = result.location.country + " with every field"
        } catch let error as InternetDataError where error.kind == .quotaExceeded {
            if case .lookup(let basics)? = error.result {
                country = basics.location.country + " with the basics"
            }
        }

        #expect(country == "AT with the basics")
    }

    @Test("an answer with every field, or of a keyless call, never raises", arguments: Call.allCases)
    func aFullAnswerDoesNotRaise(_ call: Call) async throws {
        for capReached in [false, nil] {
            let stub = StubTransport([call.route: .json(call.body(capReached: capReached))])

            let answer = try await call.run(Self.client(stub))

            switch answer {
            case .lookup(let result): #expect(result.capReached == capReached)
            case .asn(let result): #expect(result.capReached == capReached)
            case .domain(let result): #expect(result.capReached == capReached)
            }
        }
    }

    @Test("a bogon is answered locally and never raises, a batch's included")
    func aBogonNeverRaises() async throws {
        let stub = StubTransport()
        let client = Self.client(stub)

        let result = try await client.lookup("10.0.0.1")
        let batch = try await client.lookupBatch(["10.0.0.1"])

        #expect(result.isBogon && result.capReached == nil)
        #expect(try batch["10.0.0.1"]?.get().isBogon == true)
        await #expect(stub.callCount == 0)
    }

    @Test("a spent quota that is a 429 is a quota_exceeded with no result")
    func aPlain429HasNoResult() async throws {
        let stub = StubTransport([Self.address: .json(["error": "keyless lookups spent"], status: 429)])

        let failure = await #expect(throws: InternetDataError.self) {
            _ = try await Self.client(stub).lookup(Self.address)
        }

        #expect(failure?.kind == .quotaExceeded && failure?.status == 429 && failure?.result == nil)
    }

    @Test("concurrent lookups of a capped address send one request and each raises")
    func concurrentCallersEachRaise() async throws {
        let stub = StubTransport(
            [Self.address: .json(Call.lookup.body(capReached: true))], delay: .milliseconds(300),
        )
        let client = Self.client(stub)

        let kinds = await withTaskGroup(of: InternetDataErrorKind?.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    do {
                        _ = try await client.lookup(Self.address)
                        return nil
                    } catch {
                        return (error as? InternetDataError)?.kind
                    }
                }
            }
            return await group.reduce(into: [InternetDataErrorKind?]()) { $0.append($1) }
        }

        #expect(kinds == Array(repeating: .quotaExceeded, count: 10), "a waiter was handed the answer")
        await #expect(stub.callCount == 1)
    }

    @Test("a batch waiting on a capped lookup in flight raises that entry, and sends nothing")
    func aBatchWaiterRaises() async throws {
        let stub = StubTransport(
            [Self.address: .json(Call.lookup.body(capReached: true))], delay: .milliseconds(300),
        )
        let client = Self.client(stub)

        let single = Task { try await client.lookup(Self.address) }
        try await Task.sleep(for: .milliseconds(100))
        let batch = try await client.lookupBatch([Self.address])

        let outcome = await single.result
        guard case .failure(let raised) = outcome, let error = raised as? InternetDataError else {
            Issue.record("the lookup was handed an answer: \(outcome)")
            return
        }
        #expect(error.kind == .quotaExceeded)
        guard case .failure(let entry)? = batch[Self.address] else {
            Issue.record("the batch's entry was handed an answer")
            return
        }
        #expect(entry.kind == .quotaExceeded && entry.status == 200 && entry.message == Self.message)
        guard case .lookup(let answer)? = entry.result else {
            Issue.record("the entry carries no answer")
            return
        }
        #expect(answer.ip == Self.address && answer.capReached == true)
        await #expect(stub.callCount == 1, "the batch waited for the lookup")
        #expect(await stub.batchIps.isEmpty)
    }

    @Test("a capped entry fails alone: the others are answers, and it is no value")
    func aCappedEntryIsNotAValue() async throws {
        let stub = StubTransport([
            "1.1.1.1": .json(StubTransport.answer(for: "1.1.1.1")),
            Self.address: .json(Call.lookup.body(capReached: true)),
        ])

        let batch = try await Self.client(stub, cache: nil).lookupBatch(["1.1.1.1", Self.address])

        #expect(batch.values.map(\.ip) == ["1.1.1.1"])
        #expect(batch.failures.map(\.ip) == [Self.address])
        #expect(batch.failures.first?.error.kind == .quotaExceeded)
        await #expect(stub.callCount == 1, "never sent again per entry")
    }

    static func client(_ stub: StubTransport, retries: Int = 2, cache: CacheOptions? = CacheOptions()) -> InternetDataClient {
        InternetDataClient(options: .init(apiKey: "key", cache: cache, retries: retries, transport: stub))
    }
}
