import Foundation
import Testing

@testable import InternetData

// The basics do not carry eight flags, the AS's type, `company` or `abuse`. An answer
// without one reads it `nil`, never `false`, an empty string or an empty object, and one
// with it reads as served; what is refused for a present member, a `null` included, is
// refused still.
@Suite("The members the basics do not answer")
struct HeldFlagTests {
    static let flags: [(String, @Sendable (LookupResult) -> Bool?)] = [
        ("is_bot", { $0.isBot }), ("is_carrier", { $0.isCarrier }), ("is_satellite", { $0.isSatellite }),
        ("is_ssh", { $0.isSsh }), ("is_smtp", { $0.isSmtp }), ("is_web", { $0.isWeb }),
        ("is_dns_resolver", { $0.isDnsResolver }), ("is_bittorrent", { $0.isBittorrent }),
    ]

    static let objects = ["company", "abuse"]

    @Test("the library refuses a null for the members the tests read as absent")
    func theListsAgree() {
        #expect(Set(HeldMembers.flags) == Set(Self.flags.map(\.0)))
        #expect(Set(HeldMembers.objects) == Set(Self.objects))
        #expect(HeldMembers.asnMembers == ["type"])
    }

    @Test("an answer without them reads each nil, never false, on every lookup")
    func absentReadsAbsent() async throws {
        let answer = StubTransport.answer(for: "1.1.1.1")
        for name in Self.flags.map(\.0) + Self.objects {
            #expect(answer[name] == nil, "\(name) is in the stub's answer of the basics")
        }
        let stub = StubTransport([
            "1.1.1.1": .json(answer), "myip": .json(answer),
            "8.8.8.8": .json(StubTransport.answer(for: "8.8.8.8")),
        ])
        let client = Self.client(stub)

        let batch = try await client.lookupBatch(["8.8.8.8"])
        let results = [
            try await client.lookup("1.1.1.1"), try await client.myIP(), try #require(batch["8.8.8.8"]).get(),
        ]
        for result in results {
            for (name, read) in Self.flags {
                #expect(read(result) == nil, "\(name) of \(result.ip) is absent, not false")
            }
            #expect(result.bot == nil && result.carrier == nil && result.satellite == nil)
            #expect(result.ssh == nil && result.smtp == nil && result.web == nil)
            #expect(result.dnsResolver == nil && result.bittorrent == nil)
            #expect(result.isHosting == nil, "a member held optional stays absent")
        }
    }

    // An absent company or abuse is nil: "not in this answer", never an object that says "checked,
    // and none".
    @Test("an answer without company or abuse reads each nil, on every lookup")
    func absentObjectsReadAbsent() async throws {
        let answer = StubTransport.answer(for: "1.1.1.1")
        let stub = StubTransport([
            "1.1.1.1": .json(answer), "myip": .json(answer),
            "8.8.8.8": .json(StubTransport.answer(for: "8.8.8.8")),
        ])
        let client = Self.client(stub)

        let batch = try await client.lookupBatch(["8.8.8.8"])
        let results = [
            try await client.lookup("1.1.1.1"), try await client.myIP(), try #require(batch["8.8.8.8"]).get(),
        ]
        for result in results {
            #expect(result.company == nil, "\(result.ip)")
            #expect(result.abuse == nil, "\(result.ip)")
            #expect(result.hostname == "", "a member the basics carry reads as served")
        }
    }

    @Test("a company or abuse served beside its absent neighbor reads as served, and the neighbor stays nil")
    func eachObjectReadsAsServedAlone() async throws {
        var company = StubTransport.answer(for: "1.1.1.1")
        company["company"] = ["name": "M247", "domain": "m247.ro", "type": "hosting", "country": "RO"]
        var abuse = StubTransport.answer(for: "1.1.1.2")
        abuse["abuse"] = [
            "email": "abuse@m247.ro", "name": "M247 Abuse", "phone": "+40", "address": "Bucharest",
            "country": "RO", "network": "146.70.0.0/16", "validated": true, "unvalidated_since": "2026-01-02",
        ]
        let stub = StubTransport(["1.1.1.1": .json(company), "1.1.1.2": .json(abuse)])
        let client = Self.client(stub)

        let first = try await client.lookup("1.1.1.1")
        #expect(first.company == Company(name: "M247", domain: "m247.ro", type: "hosting", country: "RO"))
        #expect(first.abuse == nil)

        let second = try await client.lookup("1.1.1.2")
        #expect(second.company == nil)
        #expect(
            second.abuse
                == AbuseContact(
                    email: "abuse@m247.ro", name: "M247 Abuse", phone: "+40", address: "Bucharest", country: "RO",
                    network: "146.70.0.0/16", validated: true, unvalidatedSince: "2026-01-02",
                ))
    }

    // What a present object may not be is the spec's, as it was while the object was required.
    @Test("a company or abuse served as anything but its object, or without its own members, is refused")
    func aPresentObjectOfAnotherShapeIsRefused() async throws {
        let wrong: [(String, String, Any)] = [
            ("company", "null", NSNull()), ("company", "\"x\"", "x"), ("company", "1", 1), ("company", "[]", [Any]()),
            ("company", "no name", ["domain": "m247.ro"]), ("company", "no domain", ["name": "M247"]),
            ("company", "a name of 1", ["name": 1, "domain": "m247.ro"]),
            ("company", "a name of null", ["name": NSNull(), "domain": "m247.ro"]),
            ("abuse", "null", NSNull()), ("abuse", "\"x\"", "x"), ("abuse", "1", 1), ("abuse", "[]", [Any]()),
            ("abuse", "{}", [String: Any]()), ("abuse", "an email of 1", ["email": 1]),
            ("abuse", "an email of null", ["email": NSNull()]),
        ]
        for (member, shown, value) in wrong {
            let label = "\(member) of \(shown)"
            var bad = StubTransport.answer(for: "45.83.91.1")
            bad[member] = value

            let single = StubTransport(["45.83.91.1": .json(bad), "myip": .json(bad)])
            let calls: [@Sendable (InternetDataClient) async throws -> Void] = [
                { _ = try await $0.lookup("45.83.91.1") },
                { _ = try await $0.myIP() },
            ]
            for call in calls {
                let failure = await #expect(throws: InternetDataError.self, "\(label)") {
                    try await call(Self.client(single, retries: 0))
                }
                #expect(try #require(failure).kind == .serverError, "\(label)")
                #expect(try #require(failure).status == 200, "\(label)")
                #expect(try #require(failure).isRetryable, "\(label)")
            }

            let batch = StubTransport([
                "45.83.91.1": .json(bad), "45.83.91.2": .json(StubTransport.answer(for: "45.83.91.2")),
            ])
            let results = try await Self.client(batch).lookupBatch(["45.83.91.1", "45.83.91.2"])
            guard case .failure(let error) = results["45.83.91.1"] else {
                Issue.record("\(label): the entry came back as an answer")
                continue
            }
            #expect(error.kind == .serverError && error.status == 200, "\(label)")
            guard case .success = results["45.83.91.2"] else {
                Issue.record("\(label): the entry beside it failed")
                continue
            }
        }
    }

    @Test("each reads as served, true or false, and leaves the others as they were")
    func presentReadsAsServed() async throws {
        for (name, read) in Self.flags {
            for served in [true, false] {
                var answer = StubTransport.answer(for: "1.1.1.1")
                answer[name] = served
                let stub = StubTransport(["1.1.1.1": .json(answer)])

                let result = try await Self.client(stub).lookup("1.1.1.1")

                #expect(read(result) == served, "\(name) served \(served)")
                for (other, readOther) in Self.flags where other != name {
                    #expect(readOther(result) == nil, "\(other) beside \(name) served \(served)")
                }
            }
        }
    }

    // What a present flag may not be is the spec's, as it was while the flag was required.
    @Test("a flag served as anything but a boolean is a retried server error, a batch entry's alone")
    func aPresentFlagOfAnotherTypeIsRefused() async throws {
        let wrong: [(String, Any)] = [
            ("\"yes\"", "yes"), ("1", 1), ("null", NSNull()), ("[]", [Any]()), ("{}", [String: Any]()),
        ]
        for (name, _) in Self.flags {
            for (shown, value) in wrong {
                let label = "\(name) of \(shown)"
                var bad = StubTransport.answer(for: "45.83.91.1")
                bad[name] = value

                let single = StubTransport(["45.83.91.1": .json(bad), "myip": .json(bad)])
                let calls: [@Sendable (InternetDataClient) async throws -> Void] = [
                    { _ = try await $0.lookup("45.83.91.1") },
                    { _ = try await $0.myIP() },
                ]
                for call in calls {
                    let failure = await #expect(throws: InternetDataError.self, "\(label)") {
                        try await call(Self.client(single, retries: 0))
                    }
                    #expect(try #require(failure).kind == .serverError, "\(label)")
                    #expect(try #require(failure).status == 200, "\(label)")
                    #expect(try #require(failure).isRetryable, "\(label)")
                }
                await #expect(single.callCount == 2, "\(label): one request for each call")

                let batch = StubTransport([
                    "45.83.91.1": .json(bad), "45.83.91.2": .json(StubTransport.answer(for: "45.83.91.2")),
                ])
                let results = try await Self.client(batch).lookupBatch(["45.83.91.1", "45.83.91.2"])
                guard case .failure(let error) = results["45.83.91.1"] else {
                    Issue.record("\(label): the entry came back as an answer")
                    continue
                }
                #expect(error.kind == .serverError && error.status == 200, "\(label)")
                guard case .success = results["45.83.91.2"] else {
                    Issue.record("\(label): the entry beside it failed")
                    continue
                }
                await #expect(batch.callCount == 1, "\(label): a batch entry is not sent again")
            }
        }
    }

    @Test("a refused flag is retried like any other unreadable answer")
    func aRefusedFlagIsRetried() async throws {
        var bad = StubTransport.answer(for: "45.83.91.1")
        bad["is_bot"] = NSNull()
        let stub = StubTransport(["45.83.91.1": .json(bad)])

        await #expect(throws: InternetDataError.self) {
            try await Self.client(stub, retries: 2).lookup("45.83.91.1")
        }

        await #expect(stub.callCount == 3)
    }

    // The shared AS object answers `type` on a paid plan or a free key's full answers.
    @Test("an AS without its type reads it nil, and one served as a number or null is refused")
    func asnTypeIsAbsentWhenNotServed() async throws {
        var answer = StubTransport.answer(for: "1.1.1.1")
        var asn = try #require(answer["asn"] as? [String: Any])
        asn["type"] = nil
        answer["asn"] = asn
        let result = try await Self.client(StubTransport(["1.1.1.1": .json(answer)])).lookup("1.1.1.1")
        #expect(result.asn.type == nil)
        #expect(result.asn.name == "M247 Europe SRL")

        let served: [(String, Any)] = [("3", 3), ("null", NSNull())]
        for (shown, value) in served {
            asn["type"] = value
            answer["asn"] = asn
            let stub = StubTransport(["1.1.1.1": .json(answer)])
            let failure = await #expect(throws: InternetDataError.self, "a type of \(shown)") {
                try await Self.client(stub, retries: 0).lookup("1.1.1.1")
            }
            #expect(try #require(failure).kind == .serverError, "a type of \(shown)")
        }
    }

    static func client(_ stub: StubTransport, retries: Int = 2) -> InternetDataClient {
        InternetDataClient(options: .init(apiKey: "key", cache: nil, retries: retries, transport: stub))
    }
}
