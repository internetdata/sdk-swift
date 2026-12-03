/// What an AS lookup answers: its registration on every plan, and on a paid one
/// its ASN Whois record, every prefix it announces in global BGP, its rank and
/// neighbors from ASN Extended, and the domains it hosts.
///
/// An optional member is one your plan does not include, never "we could not
/// check". An AS no database knows answers its number with empty values.
public struct AsnLookupResult: Sendable, Hashable {
    /// The AS number.
    public let asn: Int
    /// Its operator.
    public let name: String
    /// The country its registry assigned it to.
    public let country: String
    /// The registry that allocated it.
    public let registry: String
    /// When it was allocated.
    public let allocated: String
    /// Its operator's domain.
    public let domain: String
    /// The kind of network it runs. On a paid plan or a free key's full answers.
    public let type: String?
    /// The IPv4 addresses it announces. On a paid plan or a free key's full answers.
    public let numIps: Int?
    /// The IPv4 prefixes it announces. On a paid plan or a free key's full answers.
    public let numPrefixes4: Int?
    /// The IPv6 prefixes it announces. On a paid plan or a free key's full answers.
    public let numPrefixes6: Int?
    /// Its announcements RPKI calls valid. On a paid plan or a free key's full answers.
    public let rpkiValid: Int?
    /// Its announcements RPKI calls invalid. On a paid plan or a free key's full answers.
    public let rpkiInvalid: Int?
    /// Its announcements with no RPKI record. On a paid plan or a free key's full answers.
    public let rpkiNotFound: Int?
    /// Its ASN Whois record, every column, empty where the registry states
    /// nothing. On a paid plan or a free key's full answers.
    public let whois: [String: String]?
    /// What it announces, IPv4 then IPv6, up to 20000 a family. On a paid plan
    /// or a free key's full answers.
    public let prefixes: [AsnPrefix]?
    /// Its rank in ASN Extended by customer cone, 1 the largest; 0 for an AS
    /// seen in no AS path. On a paid plan or a free key's full answers.
    public let rank: Int?
    /// Whether it is one of the transit-free networks at the top of the
    /// hierarchy. On a paid plan or a free key's full answers.
    public let tier1: Bool?
    /// How many AS numbers it gets transit from. On a paid plan or a free key's full answers.
    public let numUpstreams: Int?
    /// Those AS numbers, ascending, up to 20000. On a paid plan or a free key's full answers.
    public let upstreams: [Int]?
    /// How many AS numbers it exchanges its own and its customers' routes with.
    /// On a paid plan or a free key's full answers.
    public let numPeers: Int?
    /// Those AS numbers, ascending, up to 20000. On a paid plan or a free key's full answers.
    public let peers: [Int]?
    /// How many AS numbers it provides transit to. On a paid plan or a free key's full answers.
    public let numDownstreams: Int?
    /// Those AS numbers, ascending, up to 20000. On a paid plan or a free key's full answers.
    public let downstreams: [Int]?
    /// How many registered domains it hosts, and the 10 most popular, from Reverse ASN.
    /// On a paid plan or a free key's full answers.
    public let reverseAsn: ReverseAsn?
    /// What ``reverseAsn`` was called before 2026-12-02, served beside it and equal to it. Removed in
    /// the next major version.
    @available(*, deprecated, renamed: "reverseAsn")
    public var hostedDomains: AsnHostedDomains? { legacyHostedDomains }
    /// What ``hostedDomains`` reads. Stored apart because assigning a deprecated property in the
    /// initializer would warn.
    let legacyHostedDomains: AsnHostedDomains?
    /// On every answer to a key, and on no other: `false` while the answer has every
    /// field, `true` once its organization's allowance is used up and the answer has
    /// the basics: a free key's full lookups for the UTC day, or a paid key's quota or
    /// overage cap. A call raises ``InternetDataErrorKind/quotaExceeded`` for a `true`
    /// one, carrying the answer as ``InternetDataError/result``.
    public let capReached: Bool?
}

/// From Reverse ASN: how many registered domains the AS hosts, and the 10 most popular.
public struct ReverseAsn: Sendable, Hashable {
    /// How many registered domains resolve to an address the AS announces.
    public let total: Int
    /// Up to 10 of them, the most popular first; empty when none does.
    public let domains: [String]?
}

/// The shape of the deprecated ``AsnLookupResult/hostedDomains``, the same as ``ReverseAsn``, the shape
/// of the member that replaces it.
public struct AsnHostedDomains: Sendable, Hashable {
    /// How many registered domains resolve to an address the AS announces.
    public let total: Int
    /// Up to 10 of them, the most popular first; empty when none does.
    public let domains: [String]?
}

/// One prefix an AS announces.
public struct AsnPrefix: Sendable, Hashable {
    /// The announced prefix.
    public let prefix: String
    /// How many peers saw it.
    public let peerCount: Int
    /// Its RPKI status.
    public let rpkiStatus: String
    /// The first day BGP Route saw it.
    public let firstSeen: String
    /// Where its first address is.
    public let country: String
    /// The IPv4 addresses it covers; 0 for IPv6.
    public let size: Int
    /// Every other AS announcing it.
    public let otherOrigins: [Int]
}

extension AsnLookupResult {
    init(_ wire: Components.Schemas.AsnLookupResponse) throws {
        self.asn = Int(asNumber: wire.asn)
        self.name = wire.name
        self.country = wire.country
        self.registry = wire.registry
        self.allocated = wire.allocated
        self.domain = wire.domain
        self.type = wire._type
        self.numIps = wire.numIps
        self.numPrefixes4 = wire.numPrefixes4
        self.numPrefixes6 = wire.numPrefixes6
        self.rpkiValid = wire.rpkiValid
        self.rpkiInvalid = wire.rpkiInvalid
        self.rpkiNotFound = wire.rpkiNotFound
        self.whois = wire.whois?.additionalProperties
        self.prefixes = try wire.prefixes?.map(AsnPrefix.init)
        self.rank = wire.rank
        self.tier1 = wire.tier1
        self.numUpstreams = wire.numUpstreams
        self.upstreams = wire.upstreams
        self.numPeers = wire.numPeers
        self.peers = wire.peers
        self.numDownstreams = wire.numDownstreams
        self.downstreams = wire.downstreams
        self.reverseAsn = wire.reverseAsn.map { ReverseAsn(total: $0.total, domains: $0.domains) }
        self.legacyHostedDomains = servedHostedDomains(of: wire).map {
            AsnHostedDomains(total: $0.value1.total, domains: $0.value1.domains)
        }
        self.capReached = wire.capReached
    }
}

extension AsnPrefix {
    init(_ wire: Components.Schemas.AsnPrefix) throws {
        self.prefix = wire.prefix
        self.peerCount = wire.peerCount
        self.rpkiStatus = wire.rpkiStatus
        self.firstSeen = try seenDay(wire.firstSeen, "prefixes.first_seen")
        self.country = wire.country
        self.size = wire.size
        self.otherOrigins = wire.otherOrigins
    }
}
