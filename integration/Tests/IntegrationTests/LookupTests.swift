import Foundation
import HTTPTypes
import InternetData
import OpenAPIRuntime
import Testing

/// The published package looking addresses, an AS and a domain up without a
/// key, against staging and production alike: the basics cost nothing, so both
/// are read on every run.
///
/// Nothing here pins a field COUNT or a value a database can change. What is
/// asserted is the shape: what the basics carry is there, and what only a paid
/// plan carries is absent rather than false or empty. Every run asks each host
/// for an address, an AS and a domain, once each and with retries off: the
/// keyless quota is shared by every run.
@Suite("Lookups without a key")
struct KeylessLookupTests {
    static let hosts = [staging, production]

    @Test("a lookup answers the basics, and leaves every other member absent", arguments: hosts)
    func aLookupAnswersTheBasics(_ host: URL) async throws {
        let transport = RecordingTransport(key: "")
        let result = try await keyless(host, transport).lookup(probe)

        #expect(result.ip == probe)
        #expect(result.isBogon == false, "a served answer is not a local one")
        assertBasics(result, host)
        #expect(await transport.facts.map(\.path) == ["/\(probe)"])
        print("testing against \(host.absoluteString)")
    }

    @Test("an AS answers its registration, and leaves the paid members absent", arguments: hosts)
    func anAsAnswersItsRegistration(_ host: URL) async throws {
        let result = try await keyless(host, RecordingTransport(key: "")).lookupASN(9009)

        #expect(result.asn == 9009)
        #expect(result.name.isEmpty == false, "\(host): AS9009 has no name")
        #expect(result.type == nil && result.numIps == nil && result.prefixes == nil, "\(host): a paid member")
        #expect(result.whois == nil && result.capReached == nil, "\(host): a paid member")
    }

    @Test("a domain answers whether it is registered, and leaves the paid members absent", arguments: hosts)
    func aDomainAnswersItsRegistration(_ host: URL) async throws {
        let result = try await keyless(host, RecordingTransport(key: "")).lookupDomain("example.com")

        #expect(result.domain == "example.com")
        #expect(result.isRegistered, "\(host): example.com is not registered")
        #expect(result.isDisposable == nil && result.dns == nil, "\(host): a paid member")
        #expect(result.ipRanges == nil && result.disposable == nil, "\(host): a paid member")
    }

    @Test(
        "a batch without a key is refused as unauthorized, once, and its bogon still answered", arguments: hosts,
    )
    func aKeylessBatchIsRefused(_ host: URL) async throws {
        let transport = RecordingTransport(key: "")

        // Two addresses on the wire: a keyless batch of one is answered as its lookup.
        let results = try await keyless(host, transport).lookupBatch([probe, "8.8.8.8", "10.0.0.1"])

        #expect(try results["10.0.0.1"]?.get().isBogon == true)
        guard case .failure(let error) = try #require(results[probe]) else {
            Issue.record("\(host): a batch without a key must fail")
            return
        }
        #expect(error.kind == .unauthorized)
        #expect(error.status == 401)
        #expect(!error.isRetryable)
        #expect(await transport.facts.map(\.path) == ["/batch"], "one request, never retried")
    }

    @Test("myEntitlement without a key is refused as unauthorized", arguments: hosts)
    func aKeylessEntitlementIsRefused(_ host: URL) async throws {
        let failure = await #expect(throws: InternetDataError.self) {
            try await keyless(host, RecordingTransport(key: "")).myEntitlement()
        }
        #expect(try #require(failure).kind == .unauthorized)
    }

    @Test("a bogon is answered without touching the network")
    func aBogonNeverReachesTheNetwork() async throws {
        let refusing = RecordingTransport(key: "", inner: RefusingTransport())

        let result = try await keyless(production, refusing).lookup("10.0.0.1")

        #expect(result.isBogon)
        #expect(result.isVpn == false, "a bogon answers in the widest shape")
        #expect(result.vpn?.isEmpty == true, "a bogon detail is present and empty")
        #expect(isBogon("10.0.0.1"), "the standalone export must agree")
        await #expect(refusing.facts.isEmpty)
    }
}

/// The staging key's lookups. Its organization is on the free plan, which answers the
/// basics on its quota, with every paid member absent and `capReached` false, and past it
/// a `429` without `Retry-After`, raised as `quotaExceeded` with no answer and sent once.
/// Every CI run shares that quota, so each test asserts the relation between the two and
/// never which one it got.
@Suite("Lookups with the staging key")
struct KeyedLookupTests {
    @Test("the key reaches the wire, and the answer keeps every member the basics answer", Credential.needsKey)
    func aKeyedLookupKeepsTheBasics() async throws {
        let transport = RecordingTransport()
        let keyed = try await keyedLookup(stagingClient(transport: transport), probe)

        // Before anything is compared: an answer to a key that never reached the
        // wire is the keyless one, and containment against it holds vacuously.
        let facts = await transport.facts
        #expect(facts.isEmpty == false, "no request was recorded, so nothing was proved")
        #expect(facts.allSatisfy { $0.carriedKey }, "the staging key never reached the wire")
        #expect(facts.count == 1, "one request, never retried")
        guard let answer = keyed else {
            return
        }
        let basics = try await keyless(staging, RecordingTransport(key: "")).lookup(probe)
        #expect(answer.ip == probe)
        let fields = answer.servedFields
        for field in basics.servedFields {
            #expect(fields.contains(field), "the keyed answer drops \(field), which the basics serve")
        }
        assertFreeAnswer(answer)
    }

    // A free key's answer judges no agent: that is a paid member. A spent quota says nothing.
    @Test("a user agent sent with a lookup comes back unjudged on the free plan", Credential.needsKey)
    func aUserAgentIsNotJudgedOnTheFreePlan() async throws {
        let transport = RecordingTransport()
        let googlebot = "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
        let result = try await keyedLookup(stagingClient(transport: transport), "66.249.66.1", userAgent: googlebot)

        #expect(await transport.facts.allSatisfy { $0.carriedKey }, "the staging key never reached the wire")
        if let result {
            #expect(result.userAgent == nil, "the free plan's answer carries a verdict")
            assertFreeAnswer(result)
        }
    }

    // The runner's own address, asked with the key: the keyless quota is spent on an address, an AS
    // and a domain a host.
    @Test("myIP answers the calling address in the same shape", Credential.needsKey)
    func myIPAnswersTheCallingAddress() async throws {
        let transport = RecordingTransport()
        let client = stagingClient(transport: transport)
        let result: LookupResult
        do {
            result = try await client.myIP()
        } catch let error as InternetDataError where isSpentQuota(error) {
            #expect(await transport.facts.allSatisfy { $0.carriedKey }, "the staging key never reached the wire")
            return
        }

        #expect(result.ip.isEmpty == false)
        #expect(result.isBogon == false, "a runner calls from a public address")
        assertFreeAnswer(result)
    }

    @Test("myEntitlement reads the key's plan and its window", Credential.needsKey)
    func myEntitlementReadsThePlan() async throws {
        let transport = RecordingTransport()
        let entitlement = try await stagingClient(transport: transport).myEntitlement()

        #expect(await transport.facts.allSatisfy { $0.carriedKey }, "the staging key never reached the wire")
        #expect(entitlement.plan.key.isEmpty == false)
        #expect(entitlement.usage.windowEnd > entitlement.usage.windowStart)
    }

    // A free-plan key's batch of two is a 402, and any plan's batch of one is the
    // lookup of that address.
    @Test("a batch of one is answered, and a free plan's batch of two refused once", Credential.needsKey)
    func aKeyedBatchFollowsThePlan() async throws {
        let client = stagingClient(transport: RecordingTransport())
        let tier = try await client.myEntitlement().plan.tier

        // A batch of one is its lookup: an answer, or the spent quota's entry.
        let one = try await client.lookupBatch([probe])
        switch try #require(one[probe]) {
        case .success(let result):
            #expect(result.ip == probe)
            assertFreeAnswer(result)
        case .failure(let error):
            #expect(isSpentQuota(error), "a batch of one failed: \(error)")
        }

        let transport = RecordingTransport()
        let two = try await stagingClient(transport: transport).lookupBatch(["8.8.8.8", "1.1.1.1"])
        for ip in ["8.8.8.8", "1.1.1.1"] {
            switch (tier, try #require(two[ip])) {
            case (.free, .failure(let error)):
                #expect(error.kind == .badRequest && error.status == 402 && !error.isRetryable, "\(ip)")
            case (.free, .success):
                Issue.record("\(ip): a free plan's batch of two was answered")
            case (_, .success(let result)):
                #expect(result.ip == ip)
            case (_, .failure(let error)):
                #expect(error.kind == .quotaExceeded, "\(ip): a paid plan's batch failed: \(error)")
            }
        }
        #expect(await transport.facts.map(\.path) == ["/batch"], "one request, never retried")
    }
}

/// What a free key is answered: the basics on its organization's quota, `capReached` false and
/// no paid member, so a mapper that filled one in would read as a plan the key is not on.
func assertFreeAnswer(_ result: LookupResult) {
    #expect(result.capReached == false, "a free key's answer carries capReached, and it is false")
    let paid = paidFields.intersection(result.servedFields)
    #expect(paid.isEmpty, "a free key's answer carries \(paid.sorted())")
}

/// Whether an error is a spent quota's: `quotaExceeded`, a 429, never retried, with no answer.
func isSpentQuota(_ error: InternetDataError) -> Bool {
    error.kind == .quotaExceeded && error.status == 429 && !error.isRetryable && error.result == nil
}

/// A keyed lookup as the relation holds it: the basics, or nil once the organization's quota
/// is spent, the `quotaExceeded` a free key gets past it. Any other failure, and a
/// `quotaExceeded` that is no spent quota's, is thrown.
func keyedLookup(
    _ client: InternetDataClient, _ ip: String, userAgent: String? = nil,
) async throws -> LookupResult? {
    do {
        return try await client.lookup(ip, userAgent: userAgent)
    } catch let error as InternetDataError where isSpentQuota(error) {
        return nil
    }
}

func keyless(_ host: URL, _ transport: RecordingTransport) -> InternetDataClient {
    InternetDataClient(options: .init(baseURL: host, retries: 0, transport: transport))
}

/// What the basics carry is there, and every member only a paid plan or a free
/// key's full answers carry is absent: a mapper that filled one in would read as a
/// plan the key is not on. A keyless answer carries no `cap_reached` either: it is on
/// answers to a key.
func assertBasics(_ result: LookupResult, _ host: URL) {
    let paid: [String: Bool] = [
        "is_vpn": result.isVpn != nil, "is_hosting": result.isHosting != nil, "is_cdn": result.isCdn != nil,
        "is_resproxy": result.isResproxy != nil, "is_ispproxy": result.isIspproxy != nil,
        "vpn": result.vpn != nil, "ispproxy": result.ispproxy != nil, "hosting": result.hosting != nil,
        "web": result.web != nil, "whois": result.whois != nil, "reverse_ip": result.reverseIp != nil,
        "location.city": result.location.city != nil, "asn.type": result.asn.type != nil,
        "is_bot": result.isBot != nil, "is_carrier": result.isCarrier != nil, "is_satellite": result.isSatellite != nil,
        "is_ssh": result.isSsh != nil, "is_smtp": result.isSmtp != nil, "is_web": result.isWeb != nil,
        "is_dns_resolver": result.isDnsResolver != nil, "is_bittorrent": result.isBittorrent != nil,
        "is_place": result.isPlace != nil, "place": result.place != nil,
        "company": result.company != nil, "abuse": result.abuse != nil, "cap_reached": result.capReached != nil,
    ]
    for (name, present) in paid {
        #expect(present == false, "\(host): \(name) is answered without a key")
    }
    #expect(result.tor.isEmpty == (result.isTor == false), "\(host): tor disagrees with is_tor")
    #expect(result.relay.isEmpty == (result.isRelay == false), "\(host): relay disagrees with is_relay")
}

/// The members only a paid plan's answer carries, by the names `servedFields` reports them under.
let paidFields: Set<String> = [
    "is_vpn", "is_resproxy", "is_dcproxy", "is_mobproxy", "is_ispproxy", "is_pubproxy", "is_hosting", "is_cdn",
    "vpn", "resproxy", "dcproxy", "mobproxy", "ispproxy", "pubproxy", "hosting", "cdn", "carrier", "satellite",
    "ssh", "smtp", "web", "dns_resolver", "bittorrent", "whois", "rwhois", "reverse_ip", "location.city",
    "asn.type", "is_bot", "is_carrier", "is_satellite", "is_ssh", "is_smtp", "is_web", "is_dns_resolver",
    "is_bittorrent", "is_place", "place", "company", "abuse", "company.type", "abuse.phone", "user_agent",
]

extension LookupResult {
    /// The wire members this answer carried, read back off the typed members:
    /// Swift has no `raw`, and an optional member is exactly one the plan
    /// answers, so a `nil` is a member that was not served. `cap_reached` is
    /// left out, since it marks an answer to a key rather than a field.
    var servedFields: Set<String> {
        var fields: Set<String> = ["ip", "is_bogon", "is_tor", "is_relay", "location", "asn"]
        let optional: [String: Bool] = [
            "is_vpn": isVpn != nil, "is_resproxy": isResproxy != nil, "is_dcproxy": isDcproxy != nil,
            "is_mobproxy": isMobproxy != nil, "is_ispproxy": isIspproxy != nil, "is_pubproxy": isPubproxy != nil,
            "is_hosting": isHosting != nil,
            "is_cdn": isCdn != nil, "vpn": vpn != nil, "resproxy": resproxy != nil, "dcproxy": dcproxy != nil,
            "mobproxy": mobproxy != nil, "ispproxy": ispproxy != nil, "pubproxy": pubproxy != nil,
            "hosting": hosting != nil,
            "cdn": cdn != nil,
            "carrier": carrier != nil, "satellite": satellite != nil, "ssh": ssh != nil, "smtp": smtp != nil,
            "web": web != nil, "dns_resolver": dnsResolver != nil, "bittorrent": bittorrent != nil,
            "whois": whois != nil, "rwhois": rwhois != nil, "reverse_ip": reverseIp != nil,
            "location.city": location.city != nil, "asn.rpki_status": asn.rpkiStatus != nil,
            "asn.type": asn.type != nil, "is_bot": isBot != nil, "is_carrier": isCarrier != nil,
            "is_satellite": isSatellite != nil, "is_ssh": isSsh != nil, "is_smtp": isSmtp != nil,
            "is_web": isWeb != nil, "is_dns_resolver": isDnsResolver != nil, "is_bittorrent": isBittorrent != nil,
            "is_place": isPlace != nil, "place": place != nil,
            "company": company != nil, "abuse": abuse != nil,
            "company.type": company?.type != nil, "abuse.phone": abuse?.phone != nil,
            "user_agent": userAgent != nil,
        ]
        for (name, present) in optional where present {
            fields.insert(name)
        }
        return fields
    }
}

/// Fails every request, so "this never reached the network" is a refusal rather
/// than an absence nobody checked.
private struct RefusingTransport: ClientTransport {
    struct Reached: Error {}

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        throw Reached()
    }
}
