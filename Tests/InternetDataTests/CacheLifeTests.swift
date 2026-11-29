import Foundation
import Testing

@testable import InternetData

/// A capped answer ends with a new day or a raised cap, so it is cached for a
/// minute at most rather than the client's TTL, and each hit raises again.
@Suite("Cache life")
struct CacheLifeTests {
    static let answers: [String: StubTransport.Route] = [
        "8.8.8.8": .json(StubTransport.answer(for: "8.8.8.8")),
        "9.9.9.9": .json(StubTransport.answer(for: "9.9.9.9").merging(["cap_reached": false]) { $1 }),
        "1.0.0.1": .json(StubTransport.answer(for: "1.0.0.1").merging(["cap_reached": true]) { $1 }),
    ]

    @Test(
        "each answer stays as long as its flags allow",
        arguments: [
            ("8.8.8.8", 3600, 3600),
            ("9.9.9.9", 3600, 3600),
            ("1.0.0.1", 3600, 60),
            ("1.0.0.1", 10, 10),
            ("8.8.8.8", 10, 10),
        ],
    )
    func answerLife(_ ip: String, _ ttl: Int, _ want: Int) async throws {
        let client = InternetDataClient(options: .init(cache: nil, transport: StubTransport(Self.answers)))
        let result = try await Self.answer(client, ip)
        let cache = ResultCache(CacheOptions(ttl: .seconds(ttl)))

        let before = ContinuousClock.now
        await cache.set(ip, result)
        let after = ContinuousClock.now
        let expiry = try #require(await cache.expiry(ip))

        #expect(expiry >= before.advanced(by: .seconds(want)), "\(ip) under a \(ttl) s TTL")
        #expect(expiry <= after.advanced(by: .seconds(want)), "\(ip) under a \(ttl) s TTL")
    }

    @Test("a client caches a capped answer, so a repeat sends nothing and raises again")
    func cappedAnswerIsCached() async throws {
        let stub = StubTransport(Self.answers)
        let client = InternetDataClient(options: .init(transport: stub))

        for turn in 1...3 {
            let failure = await #expect(throws: InternetDataError.self, "call \(turn)") {
                _ = try await client.lookup("1.0.0.1")
            }
            #expect(failure?.kind == .quotaExceeded, "call \(turn)")
        }

        #expect(await stub.callCount == 1)
    }

    /// The answer a capped lookup raised, as its error carries it.
    static func answer(_ client: InternetDataClient, _ ip: String) async throws -> LookupResult {
        do {
            return try await client.lookup(ip)
        } catch let error as InternetDataError {
            guard case .lookup(let answer)? = error.result else {
                throw error
            }
            return answer
        }
    }
}
