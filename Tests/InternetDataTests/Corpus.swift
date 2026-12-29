import Foundation
import Testing

@testable import InternetData

/// The shared conformance corpus that every InternetData SDK asserts.
///
/// Generated into `testdata/` and identical across languages, so a behavior that
/// drifts here fails here rather than surfacing as two client libraries quietly
/// disagreeing about the same address or the same refusal.
struct Corpus: Decodable, Sendable {
    let errors: [ErrorCase]
    let standings: [String]
    let license_type: [String]
    let formats: [String]
    let isBogon: [BogonCase]
    let ipv4Mapped: [MappedCase]
    let ipv6Spellings: [SpellingCase]
    let bogonResponse: BogonResponse
    let lookup: [LookupCase]
    let batch: [BatchCase]
    let bogons: BogonTable
    let visibility: Visibility
    /// Read loosely, because its cases tell `null` apart from absent.
    let oauth: JSONValue
    let vocabulary: Vocabulary
    let baseUrlLogin: BaseURLLogin

    /// Base URLs whose password ends the host early, and ones that only look like it.
    struct BaseURLLogin: Decodable, Sendable {
        let refused: [String]
        let accepted: [String]
    }

    /// Values the API may add to a closed list, and the plan's name. Each
    /// `expect` key is a wire path through the answer.
    struct Vocabulary: Decodable, Sendable {
        let cases: [Case]

        struct Case: Decodable, Sendable {
            let name: String
            let call: String
            // The address a `lookup` case asks for.
            let target: String?
            let answer: JSONValue
            let expect: [String: JSONValue]
        }
    }

    struct ErrorCase: Decodable, Sendable {
        let name: String
        let status: Int
        let headers: [String: String]
        let body: JSONValue
        let expect: Expect

        struct Expect: Decodable, Sendable {
            let kind: String
            let retryable: Bool
            let message: String?
            let retryAfterSeconds: Int?
        }
    }

    struct BogonCase: Decodable, Sendable {
        let ip: String
        let expect: Bool
        let why: String
    }

    struct MappedCase: Decodable, Sendable {
        let ip: String
        let carries: String
        let expect: Bool
        let why: String
    }

    /// One IPv6 address in the spellings a header can carry: `carries` is the text
    /// the API answers it in, and the one every spelling is cached and sent as.
    struct SpellingCase: Decodable, Sendable {
        let carries: String
        let ips: [String]
        let why: String
    }

    struct BogonResponse: Decodable, Sendable {
        let flagsFalse: [String]
        let emptyObjects: [String]
        let emptyLists: [String]
        /// The whole local answer, every member but `ip`, which is the address.
        let answer: JSONValue
    }

    /// What a capped answer's call raises, and what a batch entry's error is.
    struct Raises: Decodable, Sendable {
        let kind: String
        let retryable: Bool
        let status: Int
        let message: String
    }

    /// What each member of an answer must read as: `present` with its value,
    /// `objects` there, `empty` there and empty, and `absent`, or absent inside a
    /// shared object (`absentIn`), never read as false, empty or zero. An object's
    /// members each present with their value are `presentIn`. A batch entry's
    /// `errorResults` names `present` alone.
    struct Shape: Decodable, Sendable {
        let present: [String: JSONValue]
        let objects: [String]?
        let empty: [String]?
        let absent: [String]?
        let absentIn: [String: [String]]?
        let presentIn: [String: [String: JSONValue]]?
    }

    /// One served answer and what it reads as. An answer with `cap_reached` true
    /// raises: `raises` is the error, and the shape is the error's `result`; a
    /// `repeat`ed case calls N times, each raising, and `httpRequests` counts what
    /// reached the stub.
    struct LookupCase: Decodable, Sendable {
        let name: String
        let call: String
        let target: JSONValue
        let status: Int
        let body: JSONValue
        let `repeat`: Int?
        let expect: Expect

        struct Expect: Decodable, Sendable {
            let raises: Raises?
            let httpRequests: Int?
            /// The answer's shape: the case's own members, or under `result` for
            /// a call that raises.
            let shape: Shape

            private enum CodingKeys: String, CodingKey {
                case raises, result, httpRequests
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                raises = try container.decodeIfPresent(Raises.self, forKey: .raises)
                httpRequests = try container.decodeIfPresent(Int.self, forKey: .httpRequests)
                shape = container.contains(.result)
                    ? try container.decode(Shape.self, forKey: .result) : try Shape(from: decoder)
            }
        }
    }

    struct BatchCase: Decodable, Sendable {
        let name: String
        let input: [String]
        /// The body the stub serves as an address's entry, where it is not the usual answer.
        let serve: [String: JSONValue]?
        let `repeat`: Int?
        let expect: Expect

        struct Expect: Decodable, Sendable {
            let keys: [String]?
            let httpRequests: Int?
            let bogonKeys: [String]?
            let errorKeys: [String]?
            let keyCount: Int?
            let errorKinds: [String: String]?
            let errorRaises: [String: Raises]?
            let errorResults: [String: Shape]?
        }
    }

    struct BogonTable: Decodable, Sendable {
        let v4: [String]
        let v6: [String]
    }

    struct Visibility: Decodable, Sendable {
        let why: String
        /// What a client must do about it. Named rather than exemplified: the
        /// private families are deliberately not listed, because this corpus is
        /// committed into twelve PUBLIC repositories.
        let clientRules: [String]
    }
}

extension Corpus {
    // Located from the source file rather than from a bundle: the corpus is
    // regenerated into the repository root, which is outside any
    // target directory and so cannot be declared as a SwiftPM resource.
    static let shared: Corpus = {
        let path = repositoryRoot.appendingPathComponent("testdata/testdata.json")
        guard let data = try? Data(contentsOf: path),
            let corpus = try? JSONDecoder().decode(Corpus.self, from: data)
        else {
            fatalError("could not read the conformance corpus at \(path.path)")
        }
        return corpus
    }()

    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    func vocabularyCase(_ name: String) -> Vocabulary.Case {
        guard let found = vocabulary.cases.first(where: { $0.name == name }) else {
            fatalError("the corpus has no vocabulary case named \(name)")
        }
        return found
    }

    func batchCase(_ name: String) -> BatchCase {
        guard let found = batch.first(where: { $0.name == name }) else {
            fatalError("the corpus has no batch case named \(name)")
        }
        return found
    }
}

extension JSONValue {
    subscript(_ key: String) -> JSONValue? {
        guard case .object(let members) = self else {
            return nil
        }
        return members[key]
    }

    var arrayValue: [JSONValue] {
        guard case .array(let values) = self else {
            return []
        }
        return values
    }

    var objectValue: [String: JSONValue] {
        guard case .object(let members) = self else {
            return [:]
        }
        return members
    }

    /// The value at a dotted wire path, a number indexing a list, or nil.
    func at(_ path: String) -> JSONValue? {
        var node: JSONValue? = self
        for step in path.split(separator: ".") {
            switch node {
            case .object(let members): node = members[String(step)]
            case .array(let items):
                guard let index = Int(step), items.indices.contains(index) else {
                    return nil
                }
                node = items[index]
            default: return nil
            }
        }
        return node
    }

    /// A copy with the value at a dotted wire path replaced.
    func setting(_ path: String, to value: JSONValue) -> JSONValue {
        var steps = path.split(separator: ".").map(String.init)
        guard !steps.isEmpty else {
            return value
        }
        let step = steps.removeFirst()
        let rest = steps.joined(separator: ".")
        switch self {
        case .object(var members):
            members[step] = (members[step] ?? .null).setting(rest, to: value)
            return .object(members)
        case .array(var items):
            guard let index = Int(step), items.indices.contains(index) else {
                return self
            }
            items[index] = items[index].setting(rest, to: value)
            return .array(items)
        default:
            return self
        }
    }

    /// The fixture body as the bytes a server would have sent.
    var encoded: Data {
        guard let data = try? JSONEncoder().encode(self) else {
            fatalError("a corpus fixture body could not be re-encoded")
        }
        return data
    }

    /// The same value as it reads back off the wire, so a whole number held as a
    /// `Double` compares equal to the same number in a fixture.
    var normalized: JSONValue {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: encoded) else {
            fatalError("a value could not be read back")
        }
        return value
    }
}

// Every answer read back into its WIRE names, every member it holds and none it
// does not, so the suite compares what the library hands back with what the API
// served: a member dropped, renamed or coerced on the way shows up as a key
// missing or a value that changed.
extension LookupResult {
    var wire: JSONValue {
        var fields: [String: JSONValue] = [
            "ip": .string(ip), "is_bogon": .bool(isBogon), "is_tor": .bool(isTor),
            "is_relay": .bool(isRelay), "is_anycast": .bool(isAnycast), "tor": tor.wire, "relay": relay.wire,
            "location": location.wire, "asn": asn.wire, "hostname": .string(hostname),
        ]
        let flags: [String: Bool?] = [
            "is_vpn": isVpn, "is_resproxy": isResproxy, "is_dcproxy": isDcproxy,
            "is_mobproxy": isMobproxy, "is_ispproxy": isIspproxy, "is_pubproxy": isPubproxy, "is_hosting": isHosting,
            "is_cdn": isCdn, "is_bot": isBot, "is_carrier": isCarrier, "is_satellite": isSatellite,
            "is_ssh": isSsh, "is_smtp": isSmtp, "is_web": isWeb, "is_dns_resolver": isDnsResolver,
            "is_bittorrent": isBittorrent, "is_place": isPlace, "cap_reached": capReached,
        ]
        for case (let name, let flag?) in flags {
            fields[name] = .bool(flag)
        }
        let objects: [String: JSONValue?] = [
            "vpn": vpn?.wire, "resproxy": resproxy?.wire, "dcproxy": dcproxy?.wire,
            "mobproxy": mobproxy?.wire, "ispproxy": ispproxy?.wire, "pubproxy": pubproxy?.wire, "hosting": hosting?.wire,
            "cdn": cdn?.wire, "bot": bot?.wire, "carrier": carrier?.wire, "satellite": satellite?.wire, "ssh": ssh?.wire,
            "smtp": smtp?.wire, "web": web.map { .array($0.map(\.wire)) },
            "dns_resolver": dnsResolver?.wire, "bittorrent": bittorrent?.wire, "place": place?.wire, "whois": whois?.wire,
            "rwhois": rwhois?.wire, "reverse_ip": reverseIp?.wire, "hosted_domains": legacyHostedDomains?.wire,
            "company": company?.wire, "abuse": abuse?.wire,
            "user_agent": userAgent.map {
                .object(["agent": .string($0.agent), "kind": .string($0.kind), "verdict": .string($0.verdict.rawValue)])
            },
        ]
        for case (let name, let object?) in objects {
            fields[name] = object
        }
        return JSONValue.object(fields).normalized
    }
}

extension ReverseIp {
    var wire: JSONValue {
        var members: [String: JSONValue] = ["total": .int(total)]
        domains.map { members["domains"] = .array($0.map { .string($0) }) }
        return .object(members)
    }
}

extension ReverseAsn {
    var wire: JSONValue {
        var members: [String: JSONValue] = ["total": .int(total)]
        domains.map { members["domains"] = .array($0.map { .string($0) }) }
        return .object(members)
    }
}

extension HostedDomains {
    var wire: JSONValue {
        var members: [String: JSONValue] = ["total": .int(total)]
        domains.map { members["domains"] = .array($0.map { .string($0) }) }
        return .object(members)
    }
}

extension AsnLookupResult {
    var wire: JSONValue {
        var fields: [String: JSONValue] = [
            "asn": .int(asn), "name": .string(name), "country": .string(country),
            "registry": .string(registry), "allocated": .string(allocated), "domain": .string(domain),
        ]
        type.map { fields["type"] = .string($0) }
        let counts: [String: Int?] = [
            "num_ips": numIps, "num_prefixes4": numPrefixes4, "num_prefixes6": numPrefixes6,
            "rpki_valid": rpkiValid, "rpki_invalid": rpkiInvalid, "rpki_not_found": rpkiNotFound,
        ]
        for case (let name, let count?) in counts {
            fields[name] = .int(count)
        }
        whois.map { fields["whois"] = .object($0.mapValues { .string($0) }) }
        prefixes.map { fields["prefixes"] = .array($0.map(\.wire)) }
        let neighbors: [String: Int?] = [
            "rank": rank, "num_upstreams": numUpstreams, "num_peers": numPeers, "num_downstreams": numDownstreams,
        ]
        for case (let name, let count?) in neighbors {
            fields[name] = .int(count)
        }
        let lists: [String: [Int]?] = ["upstreams": upstreams, "peers": peers, "downstreams": downstreams]
        for case (let name, let list?) in lists {
            fields[name] = .array(list.map { .int($0) })
        }
        tier1.map { fields["tier1"] = .bool($0) }
        reverseAsn.map { fields["reverse_asn"] = $0.wire }
        legacyHostedDomains.map { hosted in
            var members: [String: JSONValue] = ["total": .int(hosted.total)]
            hosted.domains.map { members["domains"] = .array($0.map { .string($0) }) }
            fields["hosted_domains"] = .object(members)
        }
        capReached.map { fields["cap_reached"] = .bool($0) }
        return JSONValue.object(fields).normalized
    }
}

extension CappedAnswer {
    /// The answer an error carries, as the wire names it.
    var wire: JSONValue {
        switch self {
        case .lookup(let answer): answer.wire
        case .asn(let answer): answer.wire
        case .domain(let answer): answer.wire
        }
    }
}

extension AsnPrefix {
    var wire: JSONValue {
        .object([
            "prefix": .string(prefix), "peer_count": .int(peerCount), "rpki_status": .string(rpkiStatus),
            "first_seen": .string(firstSeen), "country": .string(country), "size": .int(size),
            "other_origins": .array(otherOrigins.map { .int($0) }),
        ])
    }
}

extension DomainLookupResult {
    var wire: JSONValue {
        var fields: [String: JSONValue] = [
            "domain": .string(domain), "is_registered": .bool(isRegistered), "has_a": .bool(hasA),
            "has_aaaa": .bool(hasAaaa), "has_mx": .bool(hasMx), "has_ns": .bool(hasNs),
            "has_cname": .bool(hasCname),
        ]
        isDisposable.map { fields["is_disposable"] = .bool($0) }
        dns.map { dns in
            let address = { (record: DnsAddressRecord) in
                JSONValue.object(["ip": .string(record.ip), "last_seen": .string(record.lastSeen)])
            }
            fields["dns"] = .object([
                "a": .array(dns.a.map(address)), "aaaa": .array(dns.aaaa.map(address)),
                "mx": .array(dns.mx.map {
                    .object([
                        "priority": .int($0.priority), "host": .string($0.host), "last_seen": .string($0.lastSeen),
                    ])
                }),
                "ns": .array(dns.ns.map {
                    .object(["host": .string($0.host), "last_seen": .string($0.lastSeen)])
                }),
                "cname": .array(dns.cname.map {
                    .object(["target": .string($0.target), "last_seen": .string($0.lastSeen)])
                }),
            ])
        }
        hosting.map { hosts in
            fields["hosting"] = .array(hosts.map { .object(["ip": .string($0.ip), "asn": $0.asn.wire]) })
        }
        let counted = { (total: Int, domains: [String]) in
            JSONValue.object(["total": .int(total), "domains": .array(domains.map { .string($0) })])
        }
        reverseIp.map { reverse in
            fields["reverse_ip"] = .object([
                "ip": .string(reverse.ip), "total": .int(reverse.total),
                "domains": .array(reverse.domains.map { .string($0) }),
            ])
        }
        reverseNs.map { fields["reverse_ns"] = counted($0.total, $0.domains) }
        reverseMx.map { fields["reverse_mx"] = counted($0.total, $0.domains) }
        company.map { company in
            fields["company"] = .object([
                "name": .string(company.name), "domain": .string(company.domain), "type": .string(company.type),
                "country": .string(company.country),
            ])
        }
        legacyCohostedDomains.map { cohosted in
            fields["cohosted_domains"] = .object([
                "ip": .string(cohosted.ip), "total": .int(cohosted.total),
                "domains": .array(cohosted.domains.map { .string($0) }),
            ])
        }
        ipRanges.map { ranges in
            var members: [String: JSONValue] = [
                "domain": .string(ranges.domain), "redirects_to": .string(ranges.redirectsTo),
                "total": .int(ranges.total), "ipv4": .int(ranges.ipv4),
                "ranges": .array(ranges.ranges.map { range in
                    var entry: [String: JSONValue] = [
                        "range": .string(range.range), "name": .string(range.name), "country": .string(range.country),
                    ]
                    range.domain.map { entry["domain"] = .string($0) }
                    return .object(entry)
                }),
            ]
            ranges.domains.map { domains in
                members["domains"] = .array(domains.map {
                    .object(["domain": .string($0.domain), "total": .int($0.total), "ipv4": .int($0.ipv4)])
                })
            }
            fields["ip_ranges"] = .object(members)
        }
        disposable.map { detail in
            var members: [String: JSONValue] = [:]
            detail.confidence.map { members["confidence"] = .string($0) }
            detail.providers.map { members["providers"] = .array($0.map { .string($0) }) }
            detail.firstSeen.map { members["first_seen"] = .string($0) }
            detail.lastSeen.map { members["last_seen"] = .string($0) }
            fields["disposable"] = .object(members)
        }
        web.map { web in
            fields["web"] = .object([
                "url": .string(web.url), "title": .string(web.title), "description": .string(web.description),
                "last_seen": .string(web.lastSeen),
                "links": .object([
                    "total": .int(web.links.total), "hosts": .array(web.links.hosts.map { .string($0) }),
                ]),
            ])
        }
        redirects.map { fields["redirects"] = counted($0.total, $0.domains) }
        backlinks.map { fields["backlinks"] = counted($0.total, $0.domains) }
        capReached.map { fields["cap_reached"] = .bool($0) }
        return JSONValue.object(fields).normalized
    }
}

// The detail objects: a member the object does not carry is left out, so an
// empty one reads back as `{}`.
private func object(_ members: [String: JSONValue?]) -> JSONValue {
    .object(members.compactMapValues { $0 })
}

extension ClassDetail {
    var wire: JSONValue {
        object([
            "provider": provider.map { .string($0) }, "provider_name": providerName.map { .string($0) },
            "confidence": confidence.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
        ])
    }
}

extension ProxyDetail {
    var wire: JSONValue {
        object([
            "provider": provider.map { .string($0) }, "provider_name": providerName.map { .string($0) },
            "first_seen": firstSeen.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
            "hits": hits.map { .int($0) }, "hits_days_pct": hitsDaysPct.map { .int($0) },
            "providers_num": providersNum.map { .int($0) }, "match": match.map { .string($0) },
        ])
    }
}

extension IspproxyDetail {
    var wire: JSONValue {
        object([
            "provider": provider.map { .string($0) }, "provider_name": providerName.map { .string($0) },
            "first_seen": firstSeen.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
            "confidence": confidence.map { .string($0) },
        ])
    }
}

extension PlaceDetail {
    var wire: JSONValue {
        object([
            "category": category.map { .string($0) }, "name": name.map { .string($0) },
            "brand": brand.map { .string($0) }, "latitude": latitude.map { .double($0) },
            "longitude": longitude.map { .double($0) }, "city": city.map { .string($0) },
            "country": country.map { .string($0) }, "iata": iata.map { .string($0) },
            "confidence": confidence.map { .string($0) }, "region": region.map { .string($0) },
            "coord_precision": coordPrecision.map { .string($0) },
        ])
    }
}

extension PubproxyDetail {
    var wire: JSONValue {
        object([
            "entry": entry.map { .bool($0) }, "exit": exit.map { .bool($0) },
            "protocols": protocols.map { .array($0.map { .string($0) }) },
            "num_ports": numPorts.map { .int($0) }, "num_proxies": numProxies.map { .int($0) },
            "last_seen": lastSeen.map { .string($0) }, "last_usable": lastUsable.map { .string($0) },
        ])
    }
}

extension BotDetail {
    var wire: JSONValue {
        object([
            "provider": provider.map { .string($0) }, "provider_name": providerName.map { .string($0) },
            "agents": agents.map { .array($0.map { .string($0) }) },
            "categories": categories.map { .array($0.map { .string($0) }) },
            "verified": verified.map { .bool($0) }, "identity": identity.map { .string($0) },
            "verified_by": verifiedBy.map { .string($0) }, "confidence": confidence.map { .string($0) },
            "first_seen": firstSeen.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
        ])
    }
}

extension CarrierDetail {
    var wire: JSONValue {
        object([
            "name": name.map { .string($0) }, "mcc": mcc.map { .string($0) }, "mnc": mnc.map { .string($0) },
            "country": country.map { .string($0) }, "confidence": confidence.map { .string($0) },
        ])
    }
}

extension SatelliteDetail {
    var wire: JSONValue {
        object([
            "provider": provider.map { .string($0) }, "provider_name": providerName.map { .string($0) },
            "orbit": orbit.map { .string($0) }, "segment": segment.map { .string($0) },
            "country": country.map { .string($0) }, "asn": asn.map { .int($0) },
            "confidence": confidence.map { .string($0) },
        ])
    }
}

extension SshDetail {
    var wire: JSONValue {
        object([
            "port": port.map { .int($0) }, "banner": banner.map { .string($0) },
            "host_key_fp": hostKeyFp.map { .string($0) }, "session_ok": sessionOk.map { .bool($0) },
            "first_seen": firstSeen.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
        ])
    }
}

extension SmtpDetail {
    var wire: JSONValue {
        object([
            "port": port.map { .int($0) }, "banner": banner.map { .string($0) },
            "session_ok": sessionOk.map { .bool($0) }, "first_seen": firstSeen.map { .string($0) },
            "last_seen": lastSeen.map { .string($0) },
        ])
    }
}

extension WebDetail {
    var wire: JSONValue {
        .object([
            "port": .int(port), "tls_ok": .bool(tlsOk), "session_ok": .bool(sessionOk),
            "status_code": .int(statusCode), "server": .string(server), "location": .string(location),
            "title": .string(title), "cert_subject_cn": .string(certSubjectCn),
            "cert_subject_o": .string(certSubjectO), "cert_issuer_dn": .string(certIssuerDn),
            "cert_browser_trusted": .bool(certBrowserTrusted), "tls_version": .string(tlsVersion),
            "first_seen": .string(firstSeen), "last_seen": .string(lastSeen),
        ])
    }
}

extension DnsResolverDetail {
    var wire: JSONValue {
        object([
            "port": port.map { .int($0) }, "recursion_available": recursionAvailable.map { .bool($0) },
            "rcode": rcode.map { .int($0) }, "answer_correct": answerCorrect.map { .bool($0) },
            "first_seen": firstSeen.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
        ])
    }
}

extension BitTorrentDetail {
    var wire: JSONValue {
        object([
            "verified": verified.map { .bool($0) }, "id_matches_ip": idMatchesIp.map { .bool($0) },
            "first_seen": firstSeen.map { .string($0) }, "last_seen": lastSeen.map { .string($0) },
            "last_reachable": lastReachable.map { .string($0) }, "days_seen": daysSeen.map { .int($0) },
            "num_ports": numPorts.map { .int($0) }, "peak_num_ports": peakNumPorts.map { .int($0) },
            "indexer": indexer.map { .bool($0) }, "clients": clients.map { .array($0.map { .string($0) }) },
        ])
    }
}

extension Location {
    var wire: JSONValue {
        object([
            "continent": .string(continent), "continent_name": .string(continentName),
            "country": .string(country), "country_name": .string(countryName),
            "timezone": .string(timezone), "currency_code": .string(currencyCode),
            "currency_name": .string(currencyName), "currency_symbol": .string(currencySymbol),
            "flag_emoji": .string(flagEmoji), "flag_unicode": .string(flagUnicode),
            "region": region.map { .string($0) }, "region_code": regionCode.map { .string($0) },
            "city": city.map { .string($0) }, "postal_code": postalCode.map { .string($0) },
            "latitude": latitude.map { .double($0) }, "longitude": longitude.map { .double($0) },
            "accuracy_radius": accuracyRadius.map { .int($0) }, "geoname_id": geonameId.map { .string($0) },
            "dma_code": dmaCode.map { .string($0) }, "last_changed": lastChanged.map { .string($0) },
        ])
    }
}

extension Asn {
    var wire: JSONValue {
        object([
            "asn": .int(asn), "name": .string(name), "domain": .string(domain), "type": type.map { .string($0) },
            "prefix": .string(prefix), "country": country.map { .string($0) },
            "rpki_status": rpkiStatus.map { .string($0) },
        ])
    }
}

extension Company {
    var wire: JSONValue {
        object([
            "name": .string(name), "domain": .string(domain), "type": type.map { .string($0) },
            "country": country.map { .string($0) },
        ])
    }
}

extension AbuseContact {
    var wire: JSONValue {
        object([
            "email": .string(email), "name": name.map { .string($0) }, "phone": phone.map { .string($0) },
            "address": address.map { .string($0) }, "country": country.map { .string($0) },
            "network": network.map { .string($0) }, "validated": validated.map { .bool($0) },
            "unvalidated_since": unvalidatedSince.map { .string($0) },
        ])
    }
}

extension Whois {
    var wire: JSONValue {
        .object([
            "id": .string(id), "name": .string(name), "org": .string(org), "country": .string(country),
            "status": .string(status), "source": .string(source), "domain": .string(domain),
            "abuse_email": .string(abuseEmail), "asn": .int(asn),
        ])
    }
}

extension Rwhois {
    var wire: JSONValue {
        .object([
            "id": .string(id), "name": .string(name), "country": .string(country), "source": .string(source),
            "domain": .string(domain), "abuse_email": .string(abuseEmail),
        ])
    }
}
