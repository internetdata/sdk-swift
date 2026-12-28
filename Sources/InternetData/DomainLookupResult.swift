/// What a domain lookup answers, from the latest snapshots: on every plan
/// whether it is registered and which DNS record types it has, and more on a paid
/// plan, by what the plan includes: the records themselves, the network announcing
/// each address, the other domains on its first IPv4 address, the domains naming
/// it their nameserver or mail server, the company IP Company names by it, its
/// organization's IP ranges, whether it is a disposable email domain, what its
/// home page says and links to, and the domains whose home page redirects or links
/// to it.
///
/// An optional member is one your plan does not include, never "we could not
/// check". An internationalized name is answered under its punycode spelling.
public struct DomainLookupResult: Sendable, Hashable {
    /// The domain, lowercase and in punycode.
    public let domain: String
    /// In Domain List: a registered domain.
    public let isRegistered: Bool
    /// In Disposable Domain. On a paid plan that includes it.
    public let isDisposable: Bool?
    public let hasA: Bool
    public let hasAaaa: Bool
    public let hasMx: Bool
    public let hasNs: Bool
    public let hasCname: Bool
    /// Its records in Domain DNS, up to 100 a type. On a paid plan that includes it.
    public let dns: DomainDns?
    /// The network announcing each address in `dns.a` and then `dns.aaaa`, from IP ASN; empty
    /// where it resolves to none. On a paid plan that includes it.
    public let hosting: [DomainHost]?
    /// The other registered domains on its first IPv4 address, from Reverse IP. On a paid plan
    /// that includes it.
    public let reverseIp: DomainReverseIp?
    /// What ``reverseIp`` was called before 2026-12-02. The API no longer sends it, so a served
    /// answer reads `nil` here: read ``reverseIp``. Removed in the next major version.
    @available(*, deprecated, renamed: "reverseIp")
    public var cohostedDomains: CohostedDomains? { legacyCohostedDomains }
    /// What ``cohostedDomains`` reads. Stored apart because assigning a deprecated property in the
    /// initializer would warn.
    let legacyCohostedDomains: CohostedDomains?
    /// The registered domains using it as their nameserver, from Reverse NS. On a paid plan that
    /// includes it.
    public let reverseNs: DomainReverseNs?
    /// The registered domains using it as their mail server, from Reverse MX. On a paid plan that
    /// includes it.
    public let reverseMx: DomainReverseMx?
    /// The company IP Company names by the domain, else by its registrable domain: the same
    /// company an address lookup shows for its addresses. On a paid plan that includes it.
    public let company: DomainCompany?
    /// The organization's IP ranges, from Domain IP Ranges. On a paid plan that includes it.
    public let ipRanges: DomainIpRanges?
    /// Disposable Domain's row, empty when `isDisposable` is false. On a paid plan that includes
    /// it.
    public let disposable: DisposableDetail?
    /// What our crawl last read of its own home page. On a paid plan that includes it.
    public let web: DomainWeb?
    /// The registered domains whose home page redirects to it. On a paid plan that includes it.
    public let redirects: DomainRedirects?
    /// The registered domains whose home page links to it. On a paid plan that includes it.
    public let backlinks: DomainBacklinks?
    /// The API no longer sends this, so a served answer reads `nil`: a key past its
    /// organization's quota, or a paid key's overage cap, is refused with a `429`. A call
    /// raises ``InternetDataErrorKind/quotaExceeded`` for a `true` one, carrying the answer
    /// as ``InternetDataError/result``.
    public let capReached: Bool?
}

/// A domain's records in Domain DNS, up to 100 a type.
public struct DomainDns: Sendable, Hashable {
    public let a: [DnsAddressRecord]
    public let aaaa: [DnsAddressRecord]
    public let mx: [DnsMxRecord]
    public let ns: [DnsNsRecord]
    public let cname: [DnsCnameRecord]
}

public struct DnsAddressRecord: Sendable, Hashable {
    public let ip: String
    /// The last day the snapshot saw it.
    public let lastSeen: String
}

public struct DnsMxRecord: Sendable, Hashable {
    public let priority: Int
    /// The mail host.
    public let host: String
    public let lastSeen: String
}

public struct DnsNsRecord: Sendable, Hashable {
    /// The name server.
    public let host: String
    public let lastSeen: String
}

public struct DnsCnameRecord: Sendable, Hashable {
    /// Where it points.
    public let target: String
    public let lastSeen: String
}

/// An address the domain resolves to and the network announcing it.
public struct DomainHost: Sendable, Hashable {
    public let ip: String
    /// As an address lookup's `asn`, every member empty where IP ASN holds none.
    public let asn: Asn
}

/// The other registered domains on a domain's first IPv4 address, from Reverse IP.
public struct DomainReverseIp: Sendable, Hashable {
    /// The domain's first IPv4 address, empty where it has none.
    public let ip: String
    /// How many other registered domains resolve to it.
    public let total: Int
    /// Up to 10 of them, the most popular first, the domain itself left out.
    public let domains: [String]
}

/// The registered domains using a domain as their nameserver, from Reverse NS.
public struct DomainReverseNs: Sendable, Hashable {
    /// How many other registered domains name it in their own NS records.
    public let total: Int
    /// Up to 10 of them, the most popular first, the domain itself left out.
    public let domains: [String]
}

/// The registered domains using a domain as their mail server, from Reverse MX.
public struct DomainReverseMx: Sendable, Hashable {
    /// How many other registered domains name it in their own MX records.
    public let total: Int
    /// Up to 10 of them, the most popular first, the domain itself left out.
    public let domains: [String]
}

/// The company IP Company names by a domain, every member empty when it names none.
public struct DomainCompany: Sendable, Hashable {
    /// The company, by the name most of its addresses carry; empty when IP Company names none by
    /// the domain.
    public let name: String
    /// Its domain, the registrable one when the domain looked up is a subdomain of it.
    public let domain: String
    /// What kind of organization: hosting, isp, business, education, government.
    public let type: String
    /// ISO 3166 country code, the one most of its addresses carry.
    public let country: String
}

/// The shape of the deprecated ``DomainLookupResult/cohostedDomains``, the same as ``DomainReverseIp``,
/// the shape of the member that replaces it.
public struct CohostedDomains: Sendable, Hashable {
    /// The domain's first IPv4 address, empty where it has none.
    public let ip: String
    /// How many other registered domains resolve to it.
    public let total: Int
    /// Up to 10 of them, the most popular first, the domain itself left out.
    public let domains: [String]
}

/// What our crawl last read of a domain's own home page, every member empty
/// where it holds none.
public struct DomainWeb: Sendable, Hashable {
    /// The URL of the home page read.
    public let url: String
    /// An English page's title.
    public let title: String
    /// An English page's description.
    public let description: String
    /// The day it was last read, empty when the crawl holds no page.
    public let lastSeen: String
    /// The external hosts it links to.
    public let links: DomainWebLinks
}

/// The external hosts a home page links to.
public struct DomainWebLinks: Sendable, Hashable {
    /// How many.
    public let total: Int
    /// Up to 10 of them.
    public let hosts: [String]
}

/// The registered domains whose home page redirects to a domain.
public struct DomainRedirects: Sendable, Hashable {
    /// How many.
    public let total: Int
    /// Up to 10 of them, the most popular first.
    public let domains: [String]
}

/// The registered domains whose home page links to a domain.
public struct DomainBacklinks: Sendable, Hashable {
    /// How many.
    public let total: Int
    /// Up to 10 of them, the most popular first.
    public let domains: [String]
}

/// The IP ranges of the organization behind a domain, from Domain IP Ranges.
public struct DomainIpRanges: Sendable, Hashable {
    /// The organization's domain, its main one where it has several.
    public let domain: String
    /// Where its home page redirects, when that is how it was reached.
    public let redirectsTo: String
    /// How many ranges it holds, across every domain in ``domains``.
    public let total: Int
    /// The IPv4 addresses across them.
    public let ipv4: Int
    /// Each of the organization's domains its ranges are listed under, with its own counts; nil
    /// when the answer carries none.
    public let domains: [DomainIpRangesDomain]?
    /// The first 1000, IPv4 before IPv6, the largest first.
    public let ranges: [DomainIpRange]
}

/// One of the organization's domains, with the ranges listed under it.
public struct DomainIpRangesDomain: Sendable, Hashable {
    /// The domain.
    public let domain: String
    /// How many ranges are listed under it.
    public let total: Int
    /// The IPv4 addresses across them.
    public let ipv4: Int
}

public struct DomainIpRange: Sendable, Hashable {
    public let range: String
    /// Its registry name.
    public let name: String
    /// ISO 3166 country code.
    public let country: String
    /// The organization's domain the range is listed under; nil when the answer carries none.
    public let domain: String?
}

/// Disposable Domain's row. Every key is present when the object is populated;
/// the object is empty when `isDisposable` is false.
public struct DisposableDetail: Sendable, Hashable {
    /// `high`, `medium` or `low`.
    public let confidence: String?
    /// The providers behind it.
    public let providers: [String]?
    /// The first day seen in use.
    public let firstSeen: String?
    /// The last day.
    public let lastSeen: String?

    public var isEmpty: Bool {
        confidence == nil && providers == nil && firstSeen == nil && lastSeen == nil
    }
}

extension DomainLookupResult {
    init(_ body: Components.Schemas.DomainLookupResponse) throws {
        self.domain = body.domain
        self.isRegistered = body.isRegistered
        self.isDisposable = body.isDisposable
        self.hasA = body.hasA
        self.hasAaaa = body.hasAaaa
        self.hasMx = body.hasMx
        self.hasNs = body.hasNs
        self.hasCname = body.hasCname
        self.dns = try body.dns.map(DomainDns.init)
        self.hosting = body.hosting?.map { DomainHost(ip: $0.ip, asn: Asn($0.asn.value1)) }
        self.reverseIp = body.reverseIp.map { DomainReverseIp(ip: $0.ip, total: $0.total, domains: $0.domains) }
        self.legacyCohostedDomains = servedCohostedDomains(of: body).map {
            CohostedDomains(ip: $0.value1.ip, total: $0.value1.total, domains: $0.value1.domains)
        }
        self.reverseNs = body.reverseNs.map { DomainReverseNs(total: $0.total, domains: $0.domains) }
        self.reverseMx = body.reverseMx.map { DomainReverseMx(total: $0.total, domains: $0.domains) }
        self.company = body.company.map {
            DomainCompany(name: $0.name, domain: $0.domain, type: $0._type, country: $0.country)
        }
        self.ipRanges = body.ipRanges.map(DomainIpRanges.init)
        self.disposable = try body.disposable.map { try DisposableDetail($0.value1) }
        self.web = body.web.map {
            DomainWeb(
                url: $0.url, title: $0.title, description: $0.description, lastSeen: $0.lastSeen,
                links: DomainWebLinks(total: $0.links.total, hosts: $0.links.hosts),
            )
        }
        self.redirects = body.redirects.map { DomainRedirects(total: $0.total, domains: $0.domains) }
        self.backlinks = body.backlinks.map { DomainBacklinks(total: $0.total, domains: $0.domains) }
        self.capReached = servedCapReached(of: body)
    }
}

extension DomainDns {
    init(_ wire: Components.Schemas.DomainDns) throws {
        self.a = try wire.a.map { DnsAddressRecord(ip: $0.ip, lastSeen: try seenDay($0.lastSeen, "dns.a.last_seen")) }
        self.aaaa = try wire.aaaa.map {
            DnsAddressRecord(ip: $0.ip, lastSeen: try seenDay($0.lastSeen, "dns.aaaa.last_seen"))
        }
        self.mx = try wire.mx.map {
            DnsMxRecord(priority: $0.priority, host: $0.host, lastSeen: try seenDay($0.lastSeen, "dns.mx.last_seen"))
        }
        self.ns = try wire.ns.map { DnsNsRecord(host: $0.host, lastSeen: try seenDay($0.lastSeen, "dns.ns.last_seen")) }
        self.cname = try wire.cname.map {
            DnsCnameRecord(target: $0.target, lastSeen: try seenDay($0.lastSeen, "dns.cname.last_seen"))
        }
    }
}

extension DomainIpRanges {
    init(_ wire: Components.Schemas.DomainIpRanges) {
        self.domain = wire.domain
        self.redirectsTo = wire.redirectsTo
        self.total = wire.total
        self.ipv4 = wire.ipv4
        self.domains = wire.domains?.map { DomainIpRangesDomain(domain: $0.domain, total: $0.total, ipv4: $0.ipv4) }
        self.ranges = wire.ranges.map {
            DomainIpRange(range: $0.range, name: $0.name, country: $0.country, domain: $0.domain)
        }
    }
}

extension DisposableDetail {
    init(_ wire: Components.Schemas.DisposableDetail) throws {
        self.init(
            confidence: wire.confidence, providers: wire.providers,
            firstSeen: try seenDay(wire.firstSeen, "disposable.first_seen"),
            lastSeen: try seenDay(wire.lastSeen, "disposable.last_seen"),
        )
    }
}
