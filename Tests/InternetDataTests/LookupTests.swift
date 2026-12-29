import Foundation
import HTTPTypes
import NIOHTTP1
import OpenAPIRuntime
import Testing

@testable import InternetData

/// The lookup surface: the batch, the cache, the per-call options, the self
/// endpoints and the AS and domain lookups, as distinct from the shared corpus.
@Suite("Lookup")
struct LookupTests {
    // A group primed with no children waits for none, forever.
    @Test("a per-call concurrency below 1 is refused before any request", arguments: [0, -1])
    func concurrencyBelowOneIsRefused(_ concurrency: Int) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = client(stub)

        let failure = await #expect(throws: InternetDataError.self) {
            try await client.lookupBatch(["9.9.9.9"], options: .init(concurrency: concurrency))
        }

        #expect(try #require(failure).kind == .badRequest)
        await #expect(stub.callCount == 0)
    }

    @Test("retries are configurable per call")
    func retriesAreConfigurablePerCall() async throws {
        let stub = StubTransport([
            "9.9.9.9": .json(["error": "lookup failed"], status: 500),
        ])
        let client = client(stub, cache: nil, retries: 0)

        await #expect(throws: InternetDataError.self) {
            try await client.lookup("9.9.9.9", retries: 2)
        }
        // One initial attempt plus two retries, rather than the client's zero.
        await #expect(stub.callCount == 3)
    }

    @Test("a spent quota is never retried")
    func spentQuotaIsNeverRetried() async throws {
        let stub = StubTransport([
            "9.9.9.9": .json(["error": "overage cap reached; raise or remove it in Billing"], status: 429),
        ])
        let client = client(stub, cache: nil, retries: 5)

        let failure = await #expect(throws: InternetDataError.self) {
            try await client.lookup("9.9.9.9")
        }
        #expect(try #require(failure).kind == .quotaExceeded)
        await #expect(stub.callCount == 1)
    }

    @Test("a rate limit is retried after the server-supplied wait")
    func rateLimitWaitsForRetryAfter() async throws {
        var route = StubTransport.Route.json(["error": "rate limit exceeded"], status: 429)
        route.headers = ["Retry-After": "1"]
        let stub = StubTransport(["9.9.9.9": route])
        let client = client(stub, cache: nil, retries: 1)

        let started = ContinuousClock.now
        await #expect(throws: InternetDataError.self) {
            try await client.lookup("9.9.9.9")
        }
        await #expect(stub.callCount == 2)
        // The header, not the backoff schedule, decides the wait.
        #expect(ContinuousClock.now - started >= .seconds(1))
    }

    @Test("cancelling a lookup propagates rather than becoming a network failure")
    func cancellingALookupPropagates() async throws {
        let stub = StubTransport(StubTransport.answers(for: ["9.9.9.1"]), delay: .seconds(5))
        // Retries OFF on purpose: with them on the backoff sleep is itself
        // cancelled and the error escapes that way, so only a zero-retry client
        // reaches the code that decides what a cancellation looks like.
        let client = client(stub, cache: nil, retries: 0)

        let call = Task { try await client.lookup("9.9.9.1") }
        try await Task.sleep(for: .milliseconds(100))
        call.cancel()

        await #expect(throws: CancellationError.self) { try await call.value }
    }

    @Test("isBogon is on the client and agrees with the standalone function")
    func isBogonIsOnTheClientAndAgrees() {
        let client = client(StubTransport())
        for testCase in Corpus.shared.isBogon {
            #expect(client.isBogon(testCase.ip) == testCase.expect, "\(testCase.ip)")
            #expect(client.isBogon(testCase.ip) == InternetData.isBogon(testCase.ip))
        }
    }

    // The lookups the generated client cannot read go through the same middlewares
    // by a path of their own, so the key is asserted on each of them.
    @Test("the api key is presented on every lookup, and no key means no header")
    func apiKeyIsPresentedOnEveryLookup() async throws {
        for (apiKey, header) in [("sk-test", "Bearer sk-test"), (nil, nil)] as [(String?, String?)] {
            let stub = StubTransport([
                "1.1.1.1": .json(StubTransport.answer(for: "1.1.1.1")),
                "myip": .json(StubTransport.answer(for: "8.8.8.8")),
                "asn/9009": .json(Self.asnAnswer),
                "domain/example.com": .json(Self.domainAnswer),
                "8.8.4.4": .json(StubTransport.answer(for: "8.8.4.4")),
                "9.9.9.9": .json(StubTransport.answer(for: "9.9.9.9")),
            ])
            let client = client(stub, apiKey: apiKey)

            _ = try await client.lookup("1.1.1.1")
            _ = try await client.myIP()
            _ = try await client.lookupASN(9009)
            _ = try await client.lookupDomain("example.com")
            _ = try await client.lookupBatch(["8.8.4.4", "9.9.9.9"])

            let sent = await stub.authorizations
            #expect(sent == Array(repeating: header, count: 5), "apiKey \(String(describing: apiKey))")
        }
    }

    @Test("a key holding a control character is refused on a lookup before anything is sent")
    func controlCharacterKeyIsRefusedOnALookup() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        let failure = await #expect(throws: InternetDataError.self) {
            try await client(stub, apiKey: "sk\u{01}test", cache: nil).lookup("1.1.1.1")
        }
        #expect(try #require(failure).kind == .badRequest)
        await #expect(stub.callCount == 0)
    }

    // A proxy's page, a cut-off or empty body, or an answer without the member
    // it requires is the server's fault, on the generated path and this client's
    // own alike.
    @Test("a 2xx a lookup cannot read is a retried server error carrying its status")
    func unreadableAnswerIsRetriedServerError() async throws {
        let calls: [(String, String, @Sendable (InternetDataClient) async throws -> Void)] = [
            ("1.1.1.1", "{\"ip\":", { _ = try await $0.lookup("1.1.1.1") }),
            ("myip", "{\"ip\":", { _ = try await $0.myIP() }),
            ("asn/9009", "{\"asn\":", { _ = try await $0.lookupASN(9009) }),
            ("domain/example.com", "{\"domain\":", { _ = try await $0.lookupDomain("example.com") }),
            (StubTransport.entitlementPath, "{\"org_id\":", { _ = try await $0.myEntitlement() }),
        ]
        for (route, cutOff, call) in calls {
            for body in ["<html>gateway</html>", cutOff, "", "null", "[]", "{}"] {
                let stub = StubTransport([route: .init(body: Data(body.utf8))])
                let failure = await #expect(throws: InternetDataError.self) {
                    try await call(client(stub, cache: nil, retries: 2))
                }
                #expect(try #require(failure).kind == .serverError, "\(route) \(body.debugDescription)")
                #expect(try #require(failure).status == 200, "\(route) \(body.debugDescription)")
                await #expect(stub.callCount == 3, "\(route) \(body.debugDescription)")
            }
        }
    }

    // A detail object requires no member: `{}` under a false flag is present and
    // empty. What the spec does not allow anywhere else is still no answer.
    @Test("a detail object of {} is present and empty, and a value the spec forbids is a retried server error")
    func aDetailObjectOfNothingIsPresentAndEmpty() async throws {
        var empty = StubTransport.answer(for: "1.1.1.1")
        empty["vpn"] = [String: Any]()
        empty["is_vpn"] = false
        empty["web"] = [Any]()
        let stub = StubTransport(["1.1.1.1": .json(empty)])
        let result = try await client(stub).lookup("1.1.1.1")
        #expect(result.vpn?.isEmpty == true, "{} is present and empty")
        #expect(result.web == [], "[] is present and empty")
        #expect(result.tor.isEmpty && result.relay.isEmpty)

        var nullTor = StubTransport.answer(for: "1.1.1.1")
        nullTor["tor"] = NSNull()
        var webOfNull = StubTransport.answer(for: "1.1.1.1")
        webOfNull["web"] = [NSNull()]
        var detailOfList = StubTransport.answer(for: "1.1.1.1")
        detailOfList["ssh"] = [Any]()
        var hitsString = StubTransport.answer(for: "1.1.1.1")
        hitsString["dcproxy"] = ["hits": "3"]
        var latitudeString = StubTransport.answer(for: "1.1.1.1")
        var location = latitudeString["location"] as? [String: Any] ?? [:]
        location["latitude"] = "48.2"
        latitudeString["location"] = location
        var matchNumber = StubTransport.answer(for: "1.1.1.1")
        matchNumber["resproxy"] = ["match": 1]
        var matchNull = StubTransport.answer(for: "1.1.1.1")
        matchNull["mobproxy"] = ["match": NSNull()]
        var confidenceNumber = StubTransport.answer(for: "1.1.1.1")
        confidenceNumber["ispproxy"] = ["confidence": 1]
        var providerNumber = StubTransport.answer(for: "1.1.1.1")
        providerNumber["ispproxy"] = ["provider": 7]
        var placeLatitudeString = StubTransport.answer(for: "1.1.1.1")
        placeLatitudeString["place"] = ["latitude": "x"]
        var placeLongitudeBool = StubTransport.answer(for: "1.1.1.1")
        placeLongitudeBool["place"] = ["longitude": true]
        var placeCategoryNumber = StubTransport.answer(for: "1.1.1.1")
        placeCategoryNumber["place"] = ["category": 1]
        var placeOfString = StubTransport.answer(for: "1.1.1.1")
        placeOfString["place"] = "airport"
        var isPlaceString = StubTransport.answer(for: "1.1.1.1")
        isPlaceString["is_place"] = "yes"
        let unreadable: [(String, [String: Any])] = [
            ("tor of null", nullTor), ("web of [null]", webOfNull), ("ssh of []", detailOfList),
            ("dcproxy.hits of \"3\"", hitsString), ("location.latitude of \"48.2\"", latitudeString),
            ("ispproxy.confidence of 1", confidenceNumber), ("ispproxy.provider of 7", providerNumber),
            ("resproxy.match of 1", matchNumber), ("mobproxy.match of null", matchNull),
            ("place.latitude of \"x\"", placeLatitudeString), ("place.longitude of true", placeLongitudeBool),
            ("place.category of 1", placeCategoryNumber), ("place of \"airport\"", placeOfString),
            ("is_place of \"yes\"", isPlaceString),
        ]
        for (name, body) in unreadable {
            let stub = StubTransport(["1.1.1.1": .json(body)])
            let failure = await #expect(throws: InternetDataError.self) {
                try await client(stub, retries: 1).lookup("1.1.1.1")
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            #expect(try #require(failure).status == 200, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")
        }
    }

    // Every detail object populated but Web IP's rows, each member a value of its own.
    static func wholeAnswer() -> [String: Any] {
        func row(_ n: Int) -> [String: Any] {
            ["provider": "p\(n)", "provider_name": "P\(n)", "confidence": "c\(n)", "last_seen": "2026-01-\(n)"]
        }
        func proxy(_ n: Int) -> [String: Any] {
            [
                "provider": "p\(n)", "provider_name": "P\(n)", "first_seen": "2025-01-\(n)",
                "last_seen": "2026-01-\(n)",
                "hits": n, "hits_days_pct": n + 1, "providers_num": n + 2,
            ]
        }
        var body = StubTransport.answer(for: "1.1.1.1")
        for flag in [
            "is_vpn", "is_resproxy", "is_dcproxy", "is_mobproxy", "is_ispproxy", "is_pubproxy", "is_hosting", "is_cdn",
            "is_place",
        ] {
            body[flag] = true
        }
        body["vpn"] = row(10)
        body["tor"] = row(11)
        body["relay"] = row(12)
        body["hosting"] = row(13)
        body["cdn"] = row(14)
        // A mix, so a flag mapped to its neighbor's member reads back wrong.
        for (flag, served) in [
            ("is_bot", true), ("is_carrier", true), ("is_satellite", false), ("is_ssh", true),
            ("is_smtp", false), ("is_web", true), ("is_dns_resolver", false), ("is_bittorrent", true),
        ] {
            body[flag] = served
        }
        body["bot"] = [
            "provider": "b", "provider_name": "B", "agents": ["Googlebot", "GoogleOther"],
            "categories": ["search_engine", "ai_search"], "verified": true, "identity": "verified",
            "verified_by": "list", "confidence": "high", "first_seen": "2025-07-01", "last_seen": "2026-07-01",
        ]
        // A match of each, one the pin does not list, and none on the datacenter detail.
        body["resproxy"] = proxy(15).merging(["match": "address"]) { $1 }
        body["dcproxy"] = proxy(16)
        body["mobproxy"] = proxy(17).merging(["match": "range"]) { $1 }
        // Its own detail type, with no counts, and a confidence the pin does not list reads as served.
        body["ispproxy"] = [
            "provider": "p18", "provider_name": "P18", "first_seen": "2025-01-18", "last_seen": "2026-01-18",
            "confidence": "certain",
        ]
        // Each member a value of its own, the point two doubles, so a swapped pair reads back wrong.
        body["place"] = [
            "category": "airport", "name": "London Heathrow Airport", "brand": "Heathrow Airport Holdings",
            "latitude": 51.472, "longitude": -0.46145, "city": "London", "country": "GB", "iata": "LHR",
            "confidence": "medium", "region": "England", "coord_precision": "place",
        ]
        body["pubproxy"] = [
            "entry": true, "exit": false, "protocols": ["http", "socks5"], "num_ports": 3, "num_proxies": 4,
            "last_seen": "2026-02-01", "last_usable": "2026-02-02",
        ]
        body["carrier"] = ["name": "n", "mcc": "232", "mnc": "01", "country": "AT", "confidence": "high"]
        body["satellite"] = [
            "provider": "s", "provider_name": "S", "orbit": "leo", "segment": "consumer", "country": "US",
            "asn": 14593,
            "confidence": "medium",
        ]
        body["ssh"] = [
            "port": 22, "banner": "b", "host_key_fp": "f", "session_ok": true, "first_seen": "2025-03-01",
            "last_seen": "2026-03-01",
        ]
        body["smtp"] = [
            "port": 25, "banner": "m", "session_ok": false, "first_seen": "2025-04-01", "last_seen": "2026-04-01",
        ]
        body["dns_resolver"] = [
            "port": 53, "recursion_available": true, "rcode": 5, "answer_correct": false, "first_seen": "2025-05-01",
            "last_seen": "2026-05-01",
        ]
        body["bittorrent"] = [
            "verified": true, "id_matches_ip": false, "first_seen": "2025-06-01", "last_seen": "2026-06-01",
            "last_reachable": "2026-06-02", "days_seen": 7, "num_ports": 8, "peak_num_ports": 9, "indexer": false,
            "clients": ["UT", "qB"],
        ]
        // The stub's answer carries neither, as the basics do; each member a value of its own.
        body["company"] = ["name": "co", "domain": "co.example", "type": "isp", "country": "AT"]
        body["abuse"] = [
            "email": "abuse@co.example", "name": "an", "phone": "+43", "address": "aa", "country": "DE",
            "network": "10.0.0.0/8", "validated": false, "unvalidated_since": "2026-02-03",
        ]
        body["whois"] = [
            "id": "i", "name": "n", "org": "o", "country": "c", "status": "s", "source": "r", "domain": "d",
            "abuse_email": "a", "asn": 1,
        ]
        body["rwhois"] = [
            "id": "i2", "name": "n2", "country": "c2", "source": "r2", "domain": "d2", "abuse_email": "a2",
        ]
        body["reverse_ip"] = ["total": 43, "domains": ["rev.example"]]
        body["hosted_domains"] = ["total": 42]
        return body
    }

    // The corpus answers leave most detail objects empty, so every one is served
    // populated here, each member a value of its own, and read back whole: a member
    // mapped to its neighbor's field reads back as the neighbor's value.
    @Test("every member of a whole answer reads back as served")
    func everyMemberOfAWholeAnswerReadsBack() async throws {
        let body = Self.wholeAnswer()
        let stub = StubTransport(["1.1.1.1": .json(body)])

        let result = try await client(stub).lookup("1.1.1.1")

        let served = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: body))
        #expect(result.wire == served.normalized)
        // And off the property each wire name spells, which no encoder of this suite is asked for.
        #expect(TypedRead.misread(result, served: served.objectValue) == [])
    }

    // Two flags mapped to each other's member read back as served whenever they are served alike,
    // and `wire` re-encodes them from the same properties. Each flag gets its own bit pattern across
    // five answers, so every pair is served differently once, and is read off its own property.
    @Test("every flag the API serves is its own property")
    func everyFlagIsItsOwnProperty() async throws {
        let flags = [
            "is_vpn", "is_tor", "is_relay", "is_resproxy", "is_dcproxy", "is_mobproxy", "is_ispproxy",
            "is_pubproxy", "is_hosting", "is_cdn", "is_bot", "is_anycast", "is_carrier", "is_satellite",
            "is_ssh", "is_smtp", "is_web", "is_dns_resolver", "is_bittorrent", "is_place", "is_bogon",
        ]
        for bit in 0..<5 {
            var body = StubTransport.answer(for: "1.1.1.1")
            for (index, flag) in flags.enumerated() {
                body[flag] = (index >> bit) & 1 == 1
            }
            let stub = StubTransport(["1.1.1.1": .json(body)])

            let result = try await client(stub, cache: nil).lookup("1.1.1.1")

            let served = try JSONDecoder().decode(
                JSONValue.self, from: JSONSerialization.data(withJSONObject: body),
            )
            let servedFlags = served.objectValue.filter { flags.contains($0.key) }
            #expect(servedFlags.count == flags.count, "every flag is served")
            #expect(TypedRead.misread(result, served: servedFlags) == [], "pattern \(bit)")
        }
    }

    // The API answers 200, but an answer is the answer whatever 2xx status it comes under: the
    // generated client decodes only a 200, and read any other as an unexpected response sent three times.
    @Test("a well-formed answer under another 2xx status is the answer", arguments: [201, 202, 203, 206])
    func aWellFormedAnswerUnderAnother2xxIsTheAnswer(_ status: Int) async throws {
        let stub = StubTransport([
            "1.1.1.1": .json(StubTransport.answer(for: "1.1.1.1"), status: status),
            "asn/9009": .json(Self.asnAnswer, status: status),
            "domain/example.com": .json(Self.domainAnswer, status: status),
            StubTransport.entitlementPath: .json(Self.entitlementBody, status: status),
            StubTransport.listPath: .json(["databases": [Any]()], status: status),
        ])
        let client = client(stub, apiKey: "key", retries: 0)

        #expect(try await client.lookup("1.1.1.1").ip == "1.1.1.1")
        #expect(try await client.lookupASN(9009).asn == 9009)
        #expect(try await client.lookupDomain("example.com").domain == "example.com")
        #expect(try await client.myEntitlement().plan.key == "max")
        #expect(try await client.database.list().isEmpty)
        await #expect(stub.callCount == 5, "each call is sent once")
    }

    @Test("an answer refused under a 2xx status carries that status", arguments: [200, 201, 203, 206])
    func aRefusedAnswerCarriesItsStatus(_ status: Int) async throws {
        var undated = StubTransport.answer(for: "1.1.1.1")
        undated["is_vpn"] = true
        undated["vpn"] = ["last_seen": "tomorrow"]
        var nulled = StubTransport.answer(for: "2.2.2.2")
        nulled["vpn"] = NSNull()
        var untiered = Self.entitlementBody
        untiered["plan"] = ["key": "max", "tier": ""]
        let calls: [(String, String, [String: Any], @Sendable (InternetDataClient) async throws -> Void)] = [
            ("a date", "1.1.1.1", undated, { _ = try await $0.lookup("1.1.1.1") }),
            ("myIP's date", "myip", undated, { _ = try await $0.myIP() }),
            ("a null", "2.2.2.2", nulled, { _ = try await $0.lookup("2.2.2.2") }),
            ("a short answer", "3.3.3.3", [:], { _ = try await $0.lookup("3.3.3.3") }),
            ("an AS", "asn/9009", [:], { _ = try await $0.lookupASN(9009) }),
            ("a domain", "domain/example.com", [:], { _ = try await $0.lookupDomain("example.com") }),
            ("a tier", StubTransport.entitlementPath, untiered, { _ = try await $0.myEntitlement() }),
            ("a build's date", "/api/v2/database/metadata",
                ["id": "vpn_ip_v1", "updated": "tomorrow", "entries": 1, "schema": [String: Any]()],
                { _ = try await $0.database.metadata(id: "vpn_ip_v1") }),
        ]

        for (name, route, body, call) in calls {
            let stub = StubTransport([route: .json(body, status: status)])
            let client = client(stub, apiKey: "key", cache: nil, retries: 1)

            let failure = await #expect(throws: InternetDataError.self, "\(name)") { try await call(client) }

            #expect(failure?.kind == .serverError, "\(name)")
            #expect(failure?.status == status, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")
        }

        let batches: [(String, [String: Any])] = [
            ("an entry", ["results": ["45.83.91.1": [String: Any]()], "errors": [String: Any]()]),
            ("a dated entry", ["results": ["45.83.91.1": undated]]),
            ("an error entry", ["errors": ["45.83.91.1": [String: Any]()]]),
            ("no entry", ["results": [String: Any]()]),
            ("no map", [:]),
        ]
        for (name, body) in batches {
            let stub = StubTransport(["batch": .json(body, status: status)])

            let answers = try await client(stub, apiKey: "key", cache: nil, retries: 0).lookupBatch(["45.83.91.1"])

            guard case .failure(let failure)? = answers["45.83.91.1"] else {
                Issue.record("\(name): no failure")
                continue
            }
            #expect(failure.kind == .serverError, "\(name)")
            #expect(failure.status == status, "\(name)")
        }
    }

    // ispproxy is a paid member like dcproxy: absent on a free answer, as served on a paid one with
    // a confidence the pin does not list, and false and empty on a bogon.
    @Test("is_ispproxy and ispproxy read absent on a free answer, as served on a paid one, empty on a bogon")
    func ispproxyReadsAbsentServedAndEmpty() async throws {
        var isp = StubTransport.answer(for: "2.2.2.2")
        isp["is_ispproxy"] = true
        isp["ispproxy"] = [
            "provider": "proxyco", "provider_name": "ProxyCo", "first_seen": "2026-09-05", "last_seen": "2026-11-20",
            "confidence": "certain",
        ]
        var no = StubTransport.answer(for: "3.3.3.3")
        no["is_ispproxy"] = false
        no["ispproxy"] = [String: Any]()
        let stub = StubTransport([
            "1.1.1.1": .json(StubTransport.answer(for: "1.1.1.1")), "2.2.2.2": .json(isp), "3.3.3.3": .json(no),
        ])
        let client = client(stub, cache: nil)

        let free = try await client.lookup("1.1.1.1")
        #expect(free.isIspproxy == nil && free.ispproxy == nil, "the basics carry neither")
        #expect(free.isDcproxy == nil && free.dcproxy == nil)

        let served = try await client.lookup("2.2.2.2")
        #expect(served.isIspproxy == true)
        let detail = try #require(served.ispproxy)
        #expect(
            detail
                == IspproxyDetail(
                    provider: "proxyco", providerName: "ProxyCo", firstSeen: "2026-09-05", lastSeen: "2026-11-20",
                    confidence: "certain",
                ),
        )
        #expect(!detail.isEmpty)

        let clear = try await client.lookup("3.3.3.3")
        #expect(clear.isIspproxy == false && clear.ispproxy?.isEmpty == true)

        let bogon = try await client.lookup("10.0.0.1")
        #expect(bogon.isIspproxy == false && bogon.ispproxy?.isEmpty == true, "a bogon answer carries both")
    }

    // A place's point is `null` where it is not known, which reads nil and never 0, and a number
    // reads as the double served; a free answer carries neither member, a paid answer with no place
    // serves `{}`, and a bogon carries both, false and empty.
    @Test("is_place and place read absent on a free answer, null points as nil, numbers as served")
    func placeReadsAbsentServedAndEmpty() async throws {
        func place(_ latitude: Any, _ longitude: Any) -> [String: Any] {
            [
                "category": "airport", "name": "London Heathrow Airport", "brand": "Heathrow Airport Holdings",
                "latitude": latitude, "longitude": longitude, "city": "London", "country": "GB",
                "iata": "LHR", "confidence": "high", "region": "England", "coord_precision": "place",
            ]
        }
        func paid(_ ip: String, _ detail: [String: Any]) -> StubTransport.Route {
            var body = StubTransport.answer(for: ip)
            body["is_place"] = true
            body["place"] = detail
            return .json(body)
        }
        var noPoint = place(0, 0)
        noPoint["latitude"] = nil
        noPoint["longitude"] = nil
        var no = StubTransport.answer(for: "6.6.6.6")
        no["is_place"] = false
        no["place"] = [String: Any]()
        let stub = StubTransport([
            "1.1.1.1": .json(StubTransport.answer(for: "1.1.1.1")),
            "2.2.2.2": paid("2.2.2.2", place(51.472, -0.46145)),
            "3.3.3.3": paid("3.3.3.3", place(NSNull(), NSNull())),
            "4.4.4.4": paid("4.4.4.4", place(0, -2)),
            "5.5.5.5": paid("5.5.5.5", noPoint),
            "6.6.6.6": .json(no),
        ])
        let client = client(stub, cache: nil)

        let free = try await client.lookup("1.1.1.1")
        #expect(free.isPlace == nil && free.place == nil, "the basics carry neither")

        let numbers = try await client.lookup("2.2.2.2")
        #expect(numbers.isPlace == true)
        #expect(
            numbers.place
                == PlaceDetail(
                    category: "airport", name: "London Heathrow Airport", brand: "Heathrow Airport Holdings",
                    latitude: 51.472, longitude: -0.46145, city: "London", country: "GB", iata: "LHR",
                    confidence: "high", region: "England", coordPrecision: "place",
                ),
        )
        let served = try JSONDecoder().decode(
            JSONValue.self, from: JSONSerialization.data(withJSONObject: ["place": place(51.472, -0.46145)]),
        )
        #expect(TypedRead.misread(numbers, served: served.objectValue) == [], "read off its own properties")

        let unknown = try await client.lookup("3.3.3.3")
        let detail = try #require(unknown.place)
        #expect(detail.latitude == nil && detail.longitude == nil, "a null point is nil, never 0")
        #expect(detail.name == "London Heathrow Airport" && detail.country == "GB", "the rest of it still reads")
        #expect(!detail.isEmpty)

        let zero = try await client.lookup("4.4.4.4")
        #expect(zero.place?.latitude == 0 && zero.place?.longitude == -2, "a served 0 is a point")

        let missing = try await client.lookup("5.5.5.5")
        #expect(missing.place?.latitude == nil && missing.place?.longitude == nil, "a missing point is nil")

        let clear = try await client.lookup("6.6.6.6")
        #expect(clear.isPlace == false && clear.place?.isEmpty == true)

        let bogon = try await client.lookup("10.0.0.1")
        #expect(bogon.isPlace == false && bogon.place?.isEmpty == true, "a bogon answer carries both")
    }

    // The API answers an AS or a domain at the lookup's own path, in a shape the
    // call cannot read, so `lookup` refuses what is no address before sending it.
    // A batch's addresses are refused by the API entry by entry instead.
    @Test("lookup refuses what is no address before sending, naming the calls that take one")
    func aStringThatIsNoAddressIsRefused() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        let client = client(stub, retries: 2)

        for target in ["example.com", "AS15169", "15169", "notanip", "", "1.2.3", "::gggg", " 1.1.1.1"] {
            let failure = await #expect(throws: InternetDataError.self, "\(target.debugDescription)") {
                try await client.lookup(target)
            }
            let error = try #require(failure)
            #expect(error.kind == .badRequest, "\(target.debugDescription)")
            #expect(error.message.contains("lookupASN") && error.message.contains("lookupDomain"), "\(error.message)")
        }
        await #expect(stub.callCount == 0, "a string that is no address reached the network")
        let failure = await #expect(throws: InternetDataError.self) { try await client.lookup("example.com") }
        #expect(
            failure?.message
                == "not an IP address: look up an AS with lookupASN, and a domain with lookupDomain",
        )
        #expect(failure?.isRetryable == false)

        let results = try await client.lookupBatch(["example.com", "1.1.1.1"])
        await #expect(stub.batchIps == ["example.com", "1.1.1.1"], "a batch sends what it is given")
        guard case .failure(let error) = results["example.com"] else {
            Issue.record("the API's refusal of a batch entry was lost")
            return
        }
        #expect(error.kind == .badRequest)
    }

    // A lookup refusal carries `error` and a database refusal `rc`; an empty one
    // says nothing.
    @Test("an empty message in the envelope gives way to the other member, then the status")
    func emptyEnvelopeMessageGivesWay() async throws {
        let cases: [([String: Any], String)] = [
            (["error": "invalid API key", "rc": "UNAUTHORIZED"], "invalid API key"),
            (["error": "", "rc": "QUOTA_EXCEEDED"], "QUOTA_EXCEEDED"),
            (["rc": ""], "request failed with status 403"),
            (["error": ""], "request failed with status 403"),
        ]
        for (envelope, message) in cases {
            let stub = StubTransport(["9.9.9.9": .json(envelope, status: 403)])
            let failure = await #expect(throws: InternetDataError.self) {
                try await client(stub).lookup("9.9.9.9")
            }
            #expect(try #require(failure).message == message, "\(envelope)")
        }
    }

    @Test("caching can be turned off")
    func cachingCanBeTurnedOff() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        let client = client(stub, cache: nil)

        for _ in 0..<2 {
            _ = try await client.lookup("1.1.1.1")
        }
        await #expect(stub.callCount == 2)
    }

    @Test("a cached answer lapses when its ttl does")
    func cacheEntriesExpire() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        let client = client(stub, cache: CacheOptions(maxEntries: 10, ttl: .milliseconds(50)))

        _ = try await client.lookup("1.1.1.1")
        try await Task.sleep(for: .milliseconds(120))
        _ = try await client.lookup("1.1.1.1")

        await #expect(stub.callCount == 2)
    }

    @Test("the cache evicts the least recently used entry")
    func cacheEvictsLeastRecentlyUsed() async throws {
        let addresses = ["1.1.1.1", "8.8.8.8", "9.9.9.9"]
        let stub = StubTransport(StubTransport.answers(for: addresses))
        let client = client(stub, cache: CacheOptions(maxEntries: 2, ttl: .seconds(60)))

        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookup("8.8.8.8")
        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookup("9.9.9.9")
        // 8.8.8.8 is the oldest touch, so it is the one that went.
        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookup("8.8.8.8")

        await #expect(stub.callCount == 4)
    }

    // Swift has `??`, so the absent-versus-false distinction needs no helper
    // reader the way Go and Java do. This pins the ergonomics the README teaches.
    @Test("an absent flag coalesces to false without losing the distinction")
    func absentFlagCoalescesWithNilCheck() async throws {
        let stub = StubTransport(["1.1.1.1": .json(StubTransport.answer(for: "1.1.1.1"))])
        let free = try await client(stub).lookup("1.1.1.1")

        #expect(free.isHosting == nil, "an answer without is_hosting leaves it nil")
        #expect((free.isHosting ?? false) == false)
        #expect(free.location.city == nil, "a paid member inside a shared object is nil too")

        var paid = StubTransport.answer(for: "8.8.4.4")
        paid["is_hosting"] = false
        let served = StubTransport(["8.8.4.4": .json(paid)])
        let max = try await client(served).lookup("8.8.4.4")
        #expect(max.isHosting == false, "a served false is not the same as absent")
        #expect(max.isHosting != nil)
    }

    // The path is what the generated client would have rendered: every byte but
    // the unreserved characters escaped, so an IPv6 address's colons and a
    // domain's slash cannot change the route.
    @Test("each lookup goes to its path, escaped as the generated client escapes one")
    func eachLookupGoesToItsPath() async throws {
        let stub = StubTransport()
        let client = client(stub, cache: nil, retries: 0)

        _ = try? await client.lookup("2606:4700:4700::1111")
        _ = try? await client.lookupASN(4_294_967_295)
        _ = try? await client.lookupDomain("bücher.de")
        _ = try? await client.lookupDomain("a/b?c")
        _ = try? await client.myIP()

        await #expect(
            stub.targets == [
                "/2606%3A4700%3A4700%3A%3A1111", "/asn/4294967295", "/domain/b%C3%BCcher.de", "/domain/a%2Fb%3Fc",
                "/myip",
            ],
        )
    }

    // Neither is keyed by address, and neither is worth a batch of its own: each
    // call is served.
    @Test("an AS and a domain are looked up every time, never cached")
    func asAndDomainAreNeverCached() async throws {
        let stub = StubTransport([
            "asn/9009": .json(Self.asnAnswer), "domain/example.com": .json(Self.domainAnswer),
        ])
        let client = client(stub)

        let first = try await client.lookupASN(9009)
        _ = try await client.lookupASN(9009)
        let domain = try await client.lookupDomain("example.com")
        _ = try await client.lookupDomain("example.com")

        #expect(first.asn == 9009 && first.registry == "ripe" && first.type == nil)
        #expect(domain.isRegistered && domain.isDisposable == nil && domain.dns == nil)
        await #expect(stub.callCount == 4)
    }

    @Test("a paid domain answer reads its hosting, reverse lookups, company, home page, redirects and backlinks")
    func aPaidDomainAnswerReadsItsNetworkAndLinks() async throws {
        var paid = Self.domainAnswer
        paid["hosting"] = [
            [
                "ip": "192.0.2.10",
                "asn": [
                    "asn": 64496, "name": "EXAMPLE-AS", "domain": "example.net", "type": "hosting",
                    "prefix": "192.0.2.0/24", "country": "US", "rpki_status": "valid",
                ],
            ],
        ]
        paid["reverse_ip"] = ["ip": "192.0.2.10", "total": 3, "domains": ["example.net"]]
        paid["cohosted_domains"] = ["ip": "192.0.2.10", "total": 3, "domains": ["example.net"]]
        paid["reverse_ns"] = ["total": 4, "domains": ["ns.example"]]
        paid["reverse_mx"] = ["total": 5, "domains": ["mx.example", "mail.example"]]
        paid["company"] = ["name": "Example Corp", "domain": "example.com", "type": "business", "country": "US"]
        paid["web"] = [
            "url": "https://example.com/", "title": "Example Domain", "description": "", "last_seen": "2026-11-18",
            "links": ["total": 1, "hosts": ["www.iana.org"]],
        ]
        paid["redirects"] = ["total": 2, "domains": ["example.org"]]
        paid["backlinks"] = ["total": 7, "domains": ["docs.example"]]
        let stub = StubTransport(["domain/example.com": .json(paid), "domain/example.org": .json(Self.domainAnswer)])

        let domain = try await client(stub).lookupDomain("example.com")
        let host = try #require(domain.hosting?.first)
        #expect(host.ip == "192.0.2.10" && host.asn.asn == 64496 && host.asn.prefix == "192.0.2.0/24")
        #expect(host.asn.rpkiStatus == "valid")
        #expect(domain.reverseIp == DomainReverseIp(ip: "192.0.2.10", total: 3, domains: ["example.net"]))
        #expect(domain.legacyCohostedDomains == CohostedDomains(ip: "192.0.2.10", total: 3, domains: ["example.net"]))
        #expect(domain.reverseNs == DomainReverseNs(total: 4, domains: ["ns.example"]))
        #expect(domain.reverseMx == DomainReverseMx(total: 5, domains: ["mx.example", "mail.example"]))
        let company = DomainCompany(name: "Example Corp", domain: "example.com", type: "business", country: "US")
        #expect(domain.company == company)
        let web = DomainWeb(
            url: "https://example.com/", title: "Example Domain", description: "", lastSeen: "2026-11-18",
            links: DomainWebLinks(total: 1, hosts: ["www.iana.org"])
        )
        #expect(domain.web == web)
        #expect(domain.redirects == DomainRedirects(total: 2, domains: ["example.org"]))
        #expect(domain.backlinks == DomainBacklinks(total: 7, domains: ["docs.example"]))

        let unlimited = try await client(stub).lookupDomain("example.org")
        #expect(unlimited.hosting == nil && unlimited.legacyCohostedDomains == nil && unlimited.web == nil)
        #expect(unlimited.reverseIp == nil && unlimited.reverseNs == nil && unlimited.reverseMx == nil)
        #expect(unlimited.company == nil)
        #expect(unlimited.redirects == nil && unlimited.backlinks == nil)

        func changed(_ name: String, _ value: Any) -> [String: Any] {
            var body = paid
            body[name] = value
            return body
        }
        let unreadable: [(String, [String: Any])] = [
            ("hosting of [null]", changed("hosting", [NSNull()])),
            ("hosting entry without asn", changed("hosting", [["ip": "192.0.2.10"]])),
            ("cohosted_domains.total of \"3\"", changed("cohosted_domains", ["ip": "", "total": "3", "domains": []])),
            (
                "cohosted_domains.domains of [null]",
                changed("cohosted_domains", ["ip": "", "total": 0, "domains": [NSNull()]])
            ),
            ("reverse_ip.total of \"3\"", changed("reverse_ip", ["ip": "", "total": "3", "domains": []])),
            ("reverse_ip without ip", changed("reverse_ip", ["total": 3, "domains": []])),
            ("reverse_ip without domains", changed("reverse_ip", ["ip": "", "total": 3])),
            ("reverse_ip.domains of [null]", changed("reverse_ip", ["ip": "", "total": 0, "domains": [NSNull()]])),
            ("reverse_ns.total of \"4\"", changed("reverse_ns", ["total": "4", "domains": []])),
            ("reverse_ns without domains", changed("reverse_ns", ["total": 4])),
            ("reverse_mx without total", changed("reverse_mx", ["domains": []])),
            ("reverse_mx.domains of a string", changed("reverse_mx", ["total": 0, "domains": "x"])),
            ("company of a string", changed("company", "Example Corp")),
            ("company without country", changed("company", ["name": "", "domain": "", "type": ""])),
            ("company.name of null", changed("company", ["name": NSNull(), "domain": "", "type": "", "country": ""])),
            (
                "web without last_seen",
                changed("web", ["url": "", "title": "", "description": "", "links": ["total": 0, "hosts": []]])
            ),
            (
                "web.links.hosts of a string",
                changed(
                    "web",
                    ["url": "", "title": "", "description": "", "last_seen": "", "links": ["total": 0, "hosts": "x"]]
                )
            ),
            ("redirects.total of null", changed("redirects", ["total": NSNull(), "domains": []])),
            ("backlinks without domains", changed("backlinks", ["total": 0])),
        ]
        for (name, body) in unreadable {
            let stub = StubTransport(["domain/example.com": .json(body)])
            let failure = await #expect(throws: InternetDataError.self) {
                try await client(stub, retries: 1).lookupDomain("example.com")
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            #expect(try #require(failure).status == 200, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")
        }
    }

    @Test("an ip_ranges answer reads its domains and each range's domain, absent where left out")
    func anIpRangesAnswerReadsItsDomainsAndEachRangesDomain() async throws {
        var grouped = Self.domainAnswer
        grouped["ip_ranges"] = [
            "domain": "zoom.us", "redirects_to": "", "total": 3, "ipv4": 768,
            "domains": [
                ["domain": "zoom.us", "total": 2, "ipv4": 512],
                ["domain": "zoom.com", "total": 1, "ipv4": 256],
            ],
            "ranges": [
                ["range": "3.7.35.0/25", "name": "A", "country": "US", "domain": "zoom.us"],
                ["range": "8.5.128.0/23", "name": "B", "country": "US", "domain": "zoom.com"],
                ["range": "2600:9000::/32", "name": "C", "country": "US"],
            ],
        ] as [String: Any]
        var single = Self.domainAnswer
        single["ip_ranges"] = [
            "domain": "zoom.com", "redirects_to": "", "total": 1, "ipv4": 128,
            "ranges": [["range": "3.7.35.0/25", "name": "A", "country": "US"]],
        ] as [String: Any]
        let stub = StubTransport(["domain/zoom.us": .json(grouped), "domain/zoom.com": .json(single)])

        let ranges = try #require(try await client(stub).lookupDomain("zoom.us").ipRanges)
        #expect(
            ranges.domains == [
                DomainIpRangesDomain(domain: "zoom.us", total: 2, ipv4: 512),
                DomainIpRangesDomain(domain: "zoom.com", total: 1, ipv4: 256),
            ]
        )
        #expect(ranges.total == 3 && ranges.ranges.map(\.domain) == ["zoom.us", "zoom.com", nil])
        let served = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: grouped))
        #expect(try await client(stub).lookupDomain("zoom.us").wire == served.normalized)

        let bare = try #require(try await client(stub).lookupDomain("zoom.com").ipRanges)
        #expect(bare.domains == nil, "an absent domains reads as nil, never as an empty list")
        #expect(bare.ranges.map(\.domain) == [nil], "an absent domain reads as nil, never as an empty string")
    }

    @Test("an ip_ranges domains or range domain of a shape the API never serves is a retried server_error")
    func aBadIpRangesDomainsOrRangeDomainIsARetriedServerError() async throws {
        let range: [String: Any] = ["range": "3.7.35.0/25", "name": "A", "country": "US"]
        func answer(domains: Any? = nil, ranges: [Any]) -> [String: Any] {
            var ipRanges: [String: Any] = [
                "domain": "zoom.us", "redirects_to": "", "total": 1, "ipv4": 128, "ranges": ranges,
            ]
            ipRanges["domains"] = domains
            var body = Self.domainAnswer
            body["ip_ranges"] = ipRanges
            return body
        }
        func withDomains(_ domains: Any) -> [String: Any] { answer(domains: domains, ranges: [range]) }
        func withRange(_ changes: [String: Any]) -> [String: Any] {
            answer(ranges: [range.merging(changes) { _, new in new }])
        }
        let unreadable: [(String, [String: Any])] = [
            // What a bad `ranges` entry does, which the rest follow.
            ("a range without country", answer(ranges: [["range": "3.7.35.0/25", "name": "A"]])),
            ("a range of null", answer(ranges: [NSNull()])),
            ("a range name of 5", withRange(["name": 5])),
            ("domains of an object", withDomains([String: Any]())),
            ("domains of a string", withDomains("zoom.us")),
            ("domains of [null]", withDomains([NSNull()])),
            ("a domains entry without domain", withDomains([["total": 1, "ipv4": 256]])),
            ("a domains entry without total", withDomains([["domain": "zoom.us", "ipv4": 256]])),
            ("a domains entry without ipv4", withDomains([["domain": "zoom.us", "total": 1]])),
            ("a domains entry domain of 5", withDomains([["domain": 5, "total": 1, "ipv4": 256]])),
            ("a domains entry total of \"x\"", withDomains([["domain": "zoom.us", "total": "x", "ipv4": 256]])),
            ("a domains entry ipv4 of 1.5", withDomains([["domain": "zoom.us", "total": 1, "ipv4": 1.5]])),
            ("a range domain of 5", withRange(["domain": 5])),
            ("a range domain of an object", withRange(["domain": [String: Any]()])),
        ]
        for (name, body) in unreadable {
            let stub = StubTransport(["domain/zoom.us": .json(body)])
            let failure = await #expect(throws: InternetDataError.self) {
                try await client(stub, retries: 1).lookupDomain("zoom.us")
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            #expect(try #require(failure).status == 200, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")
        }
    }

    // `reverse_asn` and its deprecated twin are served equal; here each is a value of its own, so a
    // member read from its neighbor's key reads back wrong.
    @Test("a paid AS answer reads its reverse_asn beside the deprecated hosted_domains")
    func aPaidAsnAnswerReadsItsReverseAsn() async throws {
        var paid = Self.asnAnswer
        paid["reverse_asn"] = ["total": 51759, "domains": ["fotopedia.com", "kissfm.ro"]]
        paid["hosted_domains"] = ["total": 51758, "domains": ["fotopedia.com"]]
        let stub = StubTransport(["asn/9009": .json(paid), "asn/9010": .json(Self.asnAnswer)])

        let result = try await client(stub).lookupASN(9009)
        #expect(result.reverseAsn == ReverseAsn(total: 51759, domains: ["fotopedia.com", "kissfm.ro"]))
        #expect(result.legacyHostedDomains == AsnHostedDomains(total: 51758, domains: ["fotopedia.com"]))
        let served = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: paid))
        #expect(result.wire == served.normalized)

        let unlimited = try await client(stub).lookupASN(9010)
        #expect(unlimited.reverseAsn == nil && unlimited.legacyHostedDomains == nil)

        for (name, member) in [
            ("reverse_asn.total of \"3\"", ["total": "3", "domains": []] as [String: Any]),
            ("reverse_asn without total", ["domains": []]),
            ("reverse_asn.domains of [null]", ["total": 0, "domains": [NSNull()]]),
        ] {
            var body = Self.asnAnswer
            body["reverse_asn"] = member
            let stub = StubTransport(["asn/9009": .json(body)])
            let failure = await #expect(throws: InternetDataError.self, "\(name)") {
                try await client(stub, retries: 1).lookupASN(9009)
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            #expect(try #require(failure).status == 200, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")
        }
    }

    // `other_origins` items are `int64` in the spec, so the generated list is `[Int64]`; the public one
    // stays `[Int]`, and a private-use AS number past 2^31 reads back whole.
    @Test("a prefix's other_origins stay [Int] and read an AS number past 2^31")
    func otherOriginsStayIntAndReadPrivateUseNumbers() async throws {
        func prefix(_ origins: [Any]) -> [String: Any] {
            var body = Self.asnAnswer
            body["prefixes"] = [[
                "prefix": "146.70.116.0/24", "peer_count": 3, "rpki_status": "valid", "first_seen": "2026-02-28",
                "country": "AT", "size": 256, "other_origins": origins,
            ]]
            return body
        }
        let big = prefix([64512, 4_294_836_469, 0])
        let stub = StubTransport(["asn/9009": .json(big), "asn/9010": .json(prefix([]))])

        let result = try await client(stub).lookupASN(9009)
        let origins: [Int] = try #require(result.prefixes?.first).otherOrigins
        #expect(origins == [64512, 4_294_836_469, 0])
        let served = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: big))
        #expect(result.wire == served.normalized)
        #expect(try await client(stub).lookupASN(9010).prefixes?.first?.otherOrigins == [])

        for (name, item) in [
            ("a string", "3" as Any), ("a fraction", 1.5), ("past Int64", UInt64(9_223_372_036_854_775_808)), ("null", NSNull()),
        ] {
            let stub = StubTransport(["asn/9009": .json(prefix([item]))])
            let failure = await #expect(throws: InternetDataError.self, "other_origins of \(name)") {
                try await client(stub, retries: 1).lookupASN(9009)
            }
            #expect(try #require(failure).kind == .serverError, "other_origins of \(name)")
            #expect(try #require(failure).status == 200, "other_origins of \(name)")
            await #expect(stub.callCount == 2, "other_origins of \(name)")
        }
    }

    // The address answer's reverse_ip is refused as the old twin was: a member of the wrong type, or
    // without its `total`, is an answer the call cannot read, a batch entry's own failure.
    @Test("a reverse_ip of the wrong type is a retried server error, and a batch entry's own failure")
    func aMalformedReverseIpIsUnreadable() async throws {
        let unreadable: [(String, Any)] = [
            ("reverse_ip.total of \"3\"", ["total": "3", "domains": []] as [String: Any]),
            ("reverse_ip without total", ["domains": []] as [String: Any]),
            ("reverse_ip.domains of [null]", ["total": 0, "domains": [NSNull()]] as [String: Any]),
            ("reverse_ip of a number", 3),
        ]
        for (name, member) in unreadable {
            var body = StubTransport.answer(for: "1.1.1.1")
            body["reverse_ip"] = member
            let stub = StubTransport(["1.1.1.1": .json(body)])
            let failure = await #expect(throws: InternetDataError.self, "\(name)") {
                try await client(stub, cache: nil, retries: 1).lookup("1.1.1.1")
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            #expect(try #require(failure).status == 200, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")

            let batch = StubTransport(["1.1.1.1": .json(body), "9.9.9.9": .json(StubTransport.answer(for: "9.9.9.9"))])
            let results = try await client(batch, cache: nil).lookupBatch(["1.1.1.1", "9.9.9.9"])
            guard case .failure(let error) = results["1.1.1.1"] else {
                Issue.record("a batch entry with a malformed \(name) was read")
                continue
            }
            #expect(error.kind == .serverError, "\(name)")
            guard case .success = results["9.9.9.9"] else {
                Issue.record("a well-formed batch entry beside one with a malformed \(name) failed")
                continue
            }
        }
    }

    // The deprecated members keep reading what they read, through the accessors a caller still has. The
    // test is itself deprecated so that reading them is not a warning.
    @available(*, deprecated)
    @Test("the deprecated hosted_domains and cohosted_domains still read as served")
    func theDeprecatedTwinsStillRead() async throws {
        var address = StubTransport.answer(for: "1.1.1.1")
        address["hosted_domains"] = ["total": 42, "domains": ["old.example"]]
        var asn = Self.asnAnswer
        asn["hosted_domains"] = ["total": 7, "domains": ["asn.example"]]
        var domain = Self.domainAnswer
        domain["cohosted_domains"] = ["ip": "192.0.2.10", "total": 3, "domains": ["example.net"]]
        let stub = StubTransport([
            "1.1.1.1": .json(address), "asn/9009": .json(asn), "domain/example.com": .json(domain),
        ])
        let client = client(stub)

        let lookup = try await client.lookup("1.1.1.1")
        #expect(lookup.hostedDomains == HostedDomains(total: 42, domains: ["old.example"]))
        #expect(lookup.reverseIp == nil)
        #expect(try await client.lookupASN(9009).hostedDomains == AsnHostedDomains(total: 7, domains: ["asn.example"]))
        let answer = try await client.lookupDomain("example.com")
        #expect(answer.cohostedDomains == CohostedDomains(ip: "192.0.2.10", total: 3, domains: ["example.net"]))
        #expect(answer.reverseIp == nil)
    }

    // A bogon is answered here, so its reverse_ip is written here too, and its deprecated twin with it.
    @Test("a bogon's reverse_ip is empty, as its deprecated twin is")
    func aBogonsReverseIpIsEmpty() async throws {
        let stub = StubTransport()

        let result = try await client(stub).lookup("10.0.0.1")

        #expect(result.reverseIp == ReverseIp(total: 0, domains: []))
        #expect(result.legacyHostedDomains == HostedDomains(total: 0, domains: []))
        await #expect(stub.callCount == 0)
    }

    // A batch asks about addresses alone; the API's `asns` and `domains` stay
    // unwrapped.
    @Test("a batch body carries the addresses and nothing else")
    func aBatchBodyCarriesAddressesAlone() async throws {
        let stub = StubTransport.answering("9.9.9.9", "8.8.8.8")
        let client = client(stub, cache: nil)

        _ = try await client.lookupBatch(["9.9.9.9", "8.8.8.8"])

        await #expect(stub.batchMembers == [["ips"]])
        await #expect(stub.batchIps == ["9.9.9.9", "8.8.8.8"])
    }

    // The spec gives each lookup path a `servers` entry of its own, production's,
    // and a client honoring it would send every lookup there whatever base URL it
    // was built with. Each one is served here by a local origin instead.
    @Test("every lookup goes to the client's base URL", .timeLimit(.minutes(1)))
    func everyLookupGoesToTheBaseURL() async throws {
        let lookup = Self.json(StubTransport.answer(for: "146.70.116.130"))
        let batch = Self.json([
            "results": [
                "8.8.8.8": StubTransport.answer(for: "8.8.8.8"), "9.9.9.9": StubTransport.answer(for: "9.9.9.9"),
            ],
            "errors": [String: Any](),
        ])
        let answers: [String: TestOrigin.Answer] = [
            "/146.70.116.130": .json(lookup), "/myip": .json(lookup), "/asn/9009": .json(Self.json(Self.asnAnswer)),
            "/domain/example.com": .json(Self.json(Self.domainAnswer)), "/batch": .json(batch),
            StubTransport.entitlementPath: .json(Self.json(Self.entitlementBody)),
        ]
        let origin = try await TestOrigin.start { answers[$0] ?? .init(status: .notFound) }
        defer { Task { try? await origin.stop() } }
        let client = InternetDataClient(
            options: .init(baseURL: URL(string: "http://127.0.0.1:\(origin.port)")!, cache: nil, retries: 0),
        )

        #expect(try await client.lookup("146.70.116.130").ip == "146.70.116.130")
        #expect(try await client.myIP().ip == "146.70.116.130")
        #expect(try await client.lookupASN(9009).asn == 9009)
        #expect(try await client.lookupDomain("example.com").domain == "example.com")
        #expect(try await client.lookupBatch(["8.8.8.8", "9.9.9.9"])["9.9.9.9"]?.get().ip == "9.9.9.9")
        #expect(try await client.myEntitlement().plan.tier == .max)
        #expect(
            origin.receivedPaths == [
                "/146.70.116.130", "/myip", "/asn/9009", "/domain/example.com", "/batch",
                StubTransport.entitlementPath,
            ],
        )
    }

    @Test("the default base is the API host, and every setting has its default")
    func optionsAreDefaulted() {
        #expect(InternetDataClient.defaultBaseURL.absoluteString == "https://api.internetdata.io")
        #expect(InternetDataClient.Options().baseURL == InternetDataClient.defaultBaseURL)
        #expect(InternetDataClient.Options().concurrency == 8)
        #expect(InternetDataClient.Options().retries == 2)
        #expect(InternetDataClient.Options().timeout == .seconds(30))
        #expect(InternetDataClient.Options().cache?.maxEntries == 10_000)
        #expect(InternetDataClient.Options().cache?.ttl == .seconds(3600))
    }

    // A reference names every parameter, so the initializer from before the cache
    // and the concurrency arrived still has to exist to be named, and take theirs.
    @Test("the earlier options initializer is still there, and takes the new defaults")
    func theEarlierOptionsInitializerRemains() {
        let earlier: (String?, URL, Int, Duration, (any ClientTransport)?) -> InternetDataClient.Options =
            InternetDataClient.Options.init(apiKey:baseURL:retries:timeout:transport:)
        let options = earlier("k", InternetDataClient.defaultBaseURL, 3, .seconds(5), nil)

        #expect(options.retries == 3 && options.timeout == .seconds(5))
        #expect(options.concurrency == 8 && options.cache == CacheOptions())
    }

    @Test("myIP looks up the calling address")
    func myIPLooksUpTheCallingAddress() async throws {
        let stub = StubTransport(["myip": .json(StubTransport.answer(for: "45.83.91.1"))])
        let client = client(stub)

        let result = try await client.myIP()

        #expect(result.ip == "45.83.91.1")
        #expect(result.isBogon == false)
    }

    // The cache is keyed by address, and which address this is IS the question:
    // a machine that moves between networks would otherwise be told where it
    // used to be.
    @Test("myIP is not cached")
    func myIPIsNotCached() async throws {
        let stub = StubTransport(["myip": .json(StubTransport.answer(for: "45.83.91.1"))])
        let client = client(stub)

        _ = try await client.myIP()
        _ = try await client.myIP()

        await #expect(stub.callCount == 2)
    }

    @Test("myEntitlement reports the plan and the usage")
    func myEntitlementReportsThePlanAndTheUsage() async throws {
        let stub = StubTransport([StubTransport.entitlementPath: .json(Self.entitlementBody)])
        let client = client(stub)

        let ent = try await client.myEntitlement()

        #expect(ent.plan.key == "max")
        #expect(ent.plan.tier == .max)
        #expect(ent.plan.name == "Max")
        #expect(ent.usage.requests == 580)
        #expect(ent.usage.quota == 5_000_000)
        // nil means NEVER stop, which is not the same as a limit of zero.
        #expect(ent.usage.hardLimit == nil)
        #expect(ent.apikey.allowedCIDRs.isEmpty)
        #expect(ent.apikey.expires == nil)
    }

    // The whole point is what has been spent.
    @Test("myEntitlement is not cached")
    func myEntitlementIsNotCached() async throws {
        let stub = StubTransport([StubTransport.entitlementPath: .json(Self.entitlementBody)])
        let client = client(stub)

        _ = try await client.myEntitlement()
        _ = try await client.myEntitlement()

        await #expect(stub.callCount == 2)
    }

    // Unlike a lookup there is no useful unauthenticated answer.
    @Test("myEntitlement surfaces an unauthorized key")
    func myEntitlementSurfacesAnUnauthorizedKey() async throws {
        let stub = StubTransport(
            [StubTransport.entitlementPath: .json(["error": "an API key is required"], status: 401)],
        )
        let failure = await #expect(throws: InternetDataError.self) {
            _ = try await client(stub, retries: 0).myEntitlement()
        }
        #expect(try #require(failure).kind == .unauthorized)
        #expect(try #require(failure).message == "an API key is required")
    }
}

extension LookupTests {
    func client(
        _ transport: some ClientTransport,
        apiKey: String? = nil,
        cache: CacheOptions? = CacheOptions(),
        concurrency: Int = 8,
        retries: Int = 2,
    ) -> InternetDataClient {
        InternetDataClient(
            options: .init(
                apiKey: apiKey, cache: cache, concurrency: concurrency,
                retries: retries, transport: transport,
            ),
        )
    }

    // A seen day is `format: date`, which reaches the generated type as a plain
    // string, so nothing else checks it: `tomorrow`, 30 February and a date-time
    // would come back as served.
    @Test("a seen day that is no full date is a retried server error, on every call that serves one")
    func aSeenDayThatIsNoFullDateIsUnreadable() async throws {
        func lookup(_ member: String, _ value: Any) -> [String: Any] {
            var body = StubTransport.answer(for: "1.1.1.1")
            body[member] = value
            return body
        }
        let web: [String: Any] = [
            "port": 443, "tls_ok": true, "session_ok": true, "status_code": 200, "server": "s", "location": "",
            "title": "", "cert_subject_cn": "", "cert_subject_o": "", "cert_issuer_dn": "",
            "cert_browser_trusted": true, "tls_version": "TLSv1.3", "first_seen": "2026-02-30", "last_seen": "2026-11-12",
        ]
        let answers: [(String, [String: Any])] = [
            ("vpn.last_seen", lookup("vpn", ["last_seen": "2026-1-5"])),
            ("tor.last_seen", lookup("tor", ["last_seen": "tomorrow"])),
            ("resproxy.first_seen", lookup("resproxy", ["first_seen": "2026-11-23T00:00:00Z"])),
            ("pubproxy.last_seen", lookup("pubproxy", ["last_seen": " 2026-11-12"])),
            ("bot.last_seen", lookup("bot", ["last_seen": "2026-11-12\n"])),
            ("ispproxy.first_seen", lookup("ispproxy", ["first_seen": "2026-02-30"])),
            ("ispproxy.last_seen", lookup("ispproxy", ["last_seen": "monday"])),
            ("ssh.first_seen", lookup("ssh", ["first_seen": "2026-13-01"])),
            ("smtp.last_seen", lookup("smtp", ["last_seen": "20261112"])),
            ("web[0].first_seen", lookup("web", [web])),
            ("dns_resolver.first_seen", lookup("dns_resolver", ["first_seen": "x"])),
            ("bittorrent.last_seen", lookup("bittorrent", ["last_seen": "2025-02-29"])),
        ]
        for (name, body) in answers {
            let stub = StubTransport(["1.1.1.1": .json(body)])
            let failure = await #expect(throws: InternetDataError.self, "\(name)") {
                try await client(stub, cache: nil, retries: 1).lookup("1.1.1.1")
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            #expect(try #require(failure).status == 200, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")

            let batch = StubTransport(["1.1.1.1": .json(body), "9.9.9.9": .json(StubTransport.answer(for: "9.9.9.9"))])
            let results = try await client(batch, cache: nil).lookupBatch(["1.1.1.1", "9.9.9.9"])
            guard case .failure(let error) = results["1.1.1.1"] else {
                Issue.record("a batch entry with a malformed \(name) was read")
                continue
            }
            #expect(error.kind == .serverError, "\(name)")
            guard case .success = results["9.9.9.9"] else {
                Issue.record("a well-formed batch entry beside one with a malformed \(name) failed")
                continue
            }
        }

        var asn = Self.asnAnswer
        asn["prefixes"] = [[
            "prefix": "146.70.116.0/24", "peer_count": 3, "rpki_status": "valid", "first_seen": "2026-02-30",
            "country": "AT", "size": 256, "other_origins": [Int](),
        ]]
        var dns = Self.domainAnswer
        dns["dns"] = [
            "a": [["ip": "192.0.2.1", "last_seen": "2026-11-1"]], "aaaa": [[String: Any]](), "mx": [[String: Any]](),
            "ns": [[String: Any]](), "cname": [[String: Any]](),
        ]
        var disposable = Self.domainAnswer
        disposable["is_disposable"] = true
        disposable["disposable"] = ["first_seen": "monday"]
        let others: [(String, String, @Sendable (InternetDataClient) async throws -> Void)] = [
            ("prefixes[0].first_seen", "asn/9009", { _ = try await $0.lookupASN(9009) }),
            ("dns.a[0].last_seen", "domain/example.com", { _ = try await $0.lookupDomain("example.com") }),
            ("disposable.first_seen", "domain/example.org", { _ = try await $0.lookupDomain("example.org") }),
        ]
        let bodies = ["asn/9009": asn, "domain/example.com": dns, "domain/example.org": disposable]
        for (name, route, call) in others {
            let stub = StubTransport([route: .json(bodies[route] ?? [:])])
            let failure = await #expect(throws: InternetDataError.self, "\(name)") {
                try await call(client(stub, cache: nil, retries: 1))
            }
            #expect(try #require(failure).kind == .serverError, "\(name)")
            await #expect(stub.callCount == 2, "\(name)")
        }

        var good = StubTransport.answer(for: "1.1.1.1")
        good["vpn"] = ["last_seen": "2024-02-29"]
        good["is_vpn"] = true
        let stub = StubTransport(["1.1.1.1": .json(good)])
        #expect(try await client(stub).lookup("1.1.1.1").vpn?.lastSeen == "2024-02-29")
    }

    static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
    }

    nonisolated(unsafe) static let asnAnswer: [String: Any] = [
        "asn": 9009, "name": "M247 Europe SRL", "country": "RO", "registry": "ripe",
        "allocated": "2005-06-06", "domain": "m247global.com",
    ]

    nonisolated(unsafe) static let domainAnswer: [String: Any] = [
        "domain": "example.com", "is_registered": true, "has_a": true, "has_aaaa": true, "has_mx": true,
        "has_ns": true, "has_cname": false,
    ]

    nonisolated(unsafe) static let entitlementBody: [String: Any] = [
        "org_id": "85bb51e4-2eb6-4a31-8e4d-02ba8b98fe61",
        "apikey": [
            "id": "0ab424cc-7619-4dad-b027-afacdc2cedb0",
            "expires": NSNull(),
            "allowed_cidrs": [String](),
        ],
        "plan": ["key": "max", "name": "Max", "tier": "max"],
        "usage": [
            "requests": 580,
            "quota": 5_000_000,
            "hard_limit": NSNull(),
            "window_start": "2026-09-04T07:00:00Z",
            "window_end": "2026-10-04T07:00:00Z",
        ],
    ]
}

/// The batches of thousands, one at a time. Each chunk's answer is read in one
/// stretch on a thread of the concurrency runtime, and run side by side they held
/// every thread a small CI runner has, so the timing tests' deadlines fired late.
/// The tests that count requests are served refusals, which cost next to nothing
/// to read, and the two that read thousands of answers send one chunk at a time.
@Suite("Bulk batch", .serialized)
struct BulkBatchTests {
    // Enough addresses for seven chunks of the batch endpoint's 1000, so a
    // concurrency bound has something to bound: one request per chunk, and only
    // the chunks overlap.
    static let manyAddresses = (0..<6001).map { "9.\(1 + $0 / 65536).\($0 / 256 % 256).\($0 % 256)" }

    // Peak in-flight is the only measurement that tells a real limit from an
    // option that was accepted and ignored.
    @Test("a per-call concurrency is honored, measured at the transport")
    func perCallConcurrencyIsHonored() async throws {
        let stub = StubTransport(
            StubTransport.refusals(for: Self.manyAddresses), delay: .milliseconds(20),
        )
        let client = client(stub, cache: nil)

        _ = try await client.lookupBatch(Self.manyAddresses, options: .init(concurrency: 3))

        await #expect(stub.callCount == 7, "one request per chunk of 1000")
        await #expect(stub.peakInFlight <= 3)
        await #expect(stub.peakInFlight > 1, "requests never overlapped")
    }

    @Test("a per-call concurrency overrides the client default")
    func perCallConcurrencyOverridesTheClientDefault() async throws {
        let stub = StubTransport(
            StubTransport.refusals(for: Self.manyAddresses), delay: .milliseconds(20),
        )
        let client = client(stub, cache: nil, concurrency: 2)

        _ = try await client.lookupBatch(Self.manyAddresses, options: .init(concurrency: 6))

        await #expect(stub.peakInFlight > 2, "the override was ignored")
        await #expect(stub.peakInFlight <= 6)
    }

    @Test("without an override the client concurrency still applies")
    func clientConcurrencyAppliesWithoutAnOverride() async throws {
        let stub = StubTransport(
            StubTransport.refusals(for: Self.manyAddresses), delay: .milliseconds(20),
        )
        let client = client(stub, cache: nil, concurrency: 2)

        _ = try await client.lookupBatch(Self.manyAddresses)

        await #expect(stub.peakInFlight <= 2)
    }

    // No cap on what one call accepts: chunking to the endpoint's 1000 is the
    // library's job, so 2,500 addresses is three requests rather than an error.
    @Test("a batch is never capped, and goes out as one POST per chunk of 1000")
    func aBatchIsNeverCapped() async throws {
        let addresses = (0..<2500).map { "9.9.\($0 / 256).\($0 % 256)" }
        let stub = StubTransport(StubTransport.answers(for: addresses))
        let client = client(stub, cache: nil)

        let results = try await client.lookupBatch(addresses, options: .init(concurrency: 1))

        // The stub answers a batch only as a POST, so an answered address is one
        // that went out that way.
        await #expect(stub.calls == ["batch", "batch", "batch"])
        #expect(results.keys == addresses)
        for ip in addresses {
            guard case .success(let result) = results[ip] else {
                Issue.record("\(ip) was not answered")
                continue
            }
            #expect(result.ip == ip)
        }
    }

    @Test("cancelling a batch propagates rather than becoming per-address failures")
    func cancellingABatchPropagates() async throws {
        let stub = StubTransport(
            StubTransport.answers(for: Self.manyAddresses), delay: .seconds(5),
        )
        let client = client(stub, cache: nil, retries: 0)

        let batch = Task { try await client.lookupBatch(Self.manyAddresses) }
        try await Task.sleep(for: .milliseconds(100))
        batch.cancel()

        // A map of network errors would otherwise look like a completed batch.
        await #expect(throws: CancellationError.self) { try await batch.value }
    }

    // The corpus's two, which in the conformance suite would decode thousands of
    // whole answers beside the timing tests. The second pins that no cap refuses
    // a batch past the endpoint's thousand.
    @Test(
        "a large batch is sent in chunks of a thousand",
        arguments: ["chunks-of-one-thousand", "uncapped-input-is-chunked"],
    )
    func largeBatchIsSentInChunksOfAThousand(_ name: String) async throws {
        let testCase = Corpus.shared.batchCase(name)
        let stub = StubTransport(StubTransport.answers(for: testCase.input))
        let client = InternetDataClient(options: .init(cache: nil, transport: stub))

        let results = try await client.lookupBatch(testCase.input, options: .init(concurrency: 1))

        #expect(results.count == testCase.expect.keyCount)
        await #expect(stub.callCount == testCase.expect.httpRequests)
        for ip in testCase.input {
            #expect(try results[ip]?.get().ip == ip, "\(ip) should be answered for itself")
        }
    }

    func client(
        _ transport: some ClientTransport, cache: CacheOptions? = CacheOptions(), concurrency: Int = 8,
        retries: Int = 2,
    ) -> InternetDataClient {
        InternetDataClient(
            options: .init(cache: cache, concurrency: concurrency, retries: retries, transport: transport),
        )
    }
}

/// The client's timeout and the per-call one on the lookups, each bounding a
/// whole ATTEMPT, against a real socket that took the request.
@Suite("Lookup timeout")
struct LookupTimeoutTests {
    static let perCall: Duration = .milliseconds(250)
    /// Timer slack, so a deadline that fired a hair early is not read as none.
    static let atLeast: Duration = .milliseconds(200)

    enum Call: String, CaseIterable, Sendable {
        case lookup, myIP, myEntitlement, batch, lookupASN, lookupDomain
    }

    // The client keeps its 30 second default, so a failure inside a few seconds is
    // the per-call value firing, and on a body that stalled after its head.
    @Test(
        "a per-call timeout fires as a retryable network error", .timeLimit(.minutes(1)), arguments: Call.allCases,
    )
    func perCallTimeoutFires(_ call: Call) async throws {
        let origin = try await TestOrigin.start { _ in .stalledJSON }
        defer { Task { try? await origin.stop() } }
        let client = Self.client(origin)

        let started = ContinuousClock.now
        let failure = try await Self.failure(of: call, on: client)
        let elapsed = ContinuousClock.now - started

        #expect(failure.kind == .network)
        #expect(failure.isRetryable)
        #expect(failure.message.hasPrefix("the request timed out"), "\(failure.message)")
        #expect(elapsed >= Self.atLeast, "failed after \(elapsed), before the deadline could fire")
        #expect(elapsed < .seconds(5))
        #expect(origin.receivedPaths.count == 1)
    }

    // No single read waits more than 2 ms, so only a bound on the whole attempt
    // can end this before the answer completes, past a second.
    @Test("a trickled lookup is bounded as a whole, not per read", .timeLimit(.minutes(1)))
    func aTrickledLookupIsBoundedAsAWhole() async throws {
        let origin = try await TestOrigin.start { _ in .trickledLookup }
        defer { Task { try? await origin.stop() } }
        let client = Self.client(origin, timeout: .milliseconds(300))

        let started = ContinuousClock.now
        let failure = await #expect(throws: InternetDataError.self) {
            try await client.lookup("9.9.9.9")
        }
        let elapsed = ContinuousClock.now - started

        #expect(try #require(failure).kind == .network)
        #expect(elapsed >= Self.atLeast, "failed after \(elapsed), before the deadline could fire")
        #expect(elapsed < .milliseconds(900), "failed after \(elapsed), not at the client's timeout")
    }

    // A per-call value written into the client would pass the first call and fail
    // the second.
    @Test(
        "a per-call timeout lengthens the client's, and leaves it for the next call", .timeLimit(.minutes(1)),
    )
    func aPerCallTimeoutLengthensTheClients() async throws {
        let origin = try await TestOrigin.start { _ in .trickledLookup }
        defer { Task { try? await origin.stop() } }
        let client = Self.client(origin, timeout: .milliseconds(300))

        let result = try await client.lookup("9.9.9.9", timeout: .seconds(10))
        let failure = await #expect(throws: InternetDataError.self) {
            try await client.myIP()
        }

        #expect(result.ip == "9.9.9.9")
        #expect(try #require(failure).kind == .network)
    }

    // A bogon and a cached answer need no request, so a bound checked only in
    // withDeadline would let either answer it.
    @Test(
        "a lookup refuses an impossible timeout before a bogon or a cached answer",
        arguments: ["10.0.0.1", "9.9.9.9"],
    )
    func aLookupRefusesBeforeAnswering(_ ip: String) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = InternetDataClient(options: .init(apiKey: "key", retries: 0, transport: stub))
        _ = try await client.lookup("9.9.9.9")

        for timeout in [Duration.zero, .seconds(-1), .seconds(Int64.max), maxTimeout + .seconds(1)] {
            let failure = await #expect(throws: InternetDataError.self) {
                try await client.lookup(ip, timeout: timeout)
            }
            #expect(try #require(failure).kind == .badRequest, "\(timeout)")
        }
        #expect(await stub.callCount == 1)
    }

    // A check written into one method is a check the others do not get, and they
    // reach withDeadline by separate paths.
    @Test("every lookup refuses an impossible timeout", arguments: Call.allCases)
    func everyCallRefusesAnImpossibleTimeout(_ call: Call) async throws {
        let stub = StubTransport()
        let client = InternetDataClient(options: .init(cache: nil, retries: 0, transport: stub))

        let failure = try await Self.failure(of: call, on: client, timeout: .zero)

        #expect(failure.kind == .badRequest)
        #expect(await stub.callCount == 0)
    }

    static func client(_ origin: TestOrigin, timeout: Duration = .seconds(30)) -> InternetDataClient {
        InternetDataClient(
            options: .init(
                baseURL: URL(string: "http://127.0.0.1:\(origin.port)")!, cache: nil, retries: 0,
                timeout: timeout,
            ),
        )
    }

    static func failure(
        of call: Call, on client: InternetDataClient, timeout: Duration = perCall,
    ) async throws -> InternetDataError {
        let caught: InternetDataError?
        switch call {
        case .lookup:
            caught = await #expect(throws: InternetDataError.self) {
                try await client.lookup("9.9.9.9", timeout: timeout)
            }
        case .myIP:
            caught = await #expect(throws: InternetDataError.self) {
                try await client.myIP(timeout: timeout)
            }
        case .myEntitlement:
            caught = await #expect(throws: InternetDataError.self) {
                try await client.myEntitlement(timeout: timeout)
            }
        case .lookupASN:
            caught = await #expect(throws: InternetDataError.self) {
                try await client.lookupASN(9009, timeout: timeout)
            }
        case .lookupDomain:
            caught = await #expect(throws: InternetDataError.self) {
                try await client.lookupDomain("example.com", timeout: timeout)
            }
        case .batch:
            do {
                let results = try await client.lookupBatch(["9.9.9.9"], options: .init(timeout: timeout))
                guard case .failure(let error) = results["9.9.9.9"] else {
                    Issue.record("a chunk that timed out must carry the failure")
                    caught = nil
                    break
                }
                caught = error
            } catch let error as InternetDataError {
                caught = error
            }
        }
        return try #require(caught)
    }
}
