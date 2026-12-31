/// What a lookup answers: what every InternetData database says about one
/// address, as much of it as your plan shows.
///
/// An **optional** member is one the answer leaves out, which the basics a free key
/// gets do. It never means "we could not check", so `nil` and
/// `false` are genuinely different answers: `nil` is "not in this answer", `false`
/// is "checked, and no". Write `?? false` when you only care whether the address is
/// flagged, and compare against `nil` when the difference matters. The same holds
/// inside a shared object: `location.city` and ``Asn/type`` are `nil` in the basics.
///
/// A key past its organization's quota is refused with a `429`, which a call raises
/// as ``InternetDataErrorKind/quotaExceeded``. An answer with ``capReached`` true
/// (none does today) raises it too, carrying the answer as
/// ``InternetDataError/result``.
///
/// A detail object that is present but empty means the flag above it is false,
/// and Web IP's list is empty when ``isWeb`` is. A populated one always carries
/// every one of its keys. ``company`` and ``abuse`` are `nil` when the answer
/// leaves them out, never an empty object.
public struct LookupResult: Sendable, Hashable {
    /// The address that was looked up: `::ffff:a.b.c.d` answers as `a.b.c.d`, and
    /// any other IPv6 address in its canonical text (RFC 5952). A bogon answered
    /// locally keeps the text you passed.
    public let ip: String
    /// Reserved space, answered from the address alone. A bogon never reaches
    /// the network: the client answers it in the shape the API does.
    public let isBogon: Bool
    /// In VPN IP: a VPN service's server. On a paid plan that includes it.
    public let isVpn: Bool?
    /// In Tor IP: a Tor node.
    public let isTor: Bool
    /// In Relay IP: an anonymizing relay such as iCloud Private Relay.
    public let isRelay: Bool
    /// In Residential Proxy IP's 90-day window. On a paid plan that includes it.
    public let isResproxy: Bool?
    /// In Datacenter Proxy IP's 90-day window. On a paid plan that includes it.
    public let isDcproxy: Bool?
    /// In Mobile Proxy IP's 90-day window. On a paid plan that includes it.
    public let isMobproxy: Bool?
    /// In ISP Proxy IP's 90-day window: a proxy server in a datacenter, on address space an
    /// internet service provider registers or announces. On a paid plan that includes it.
    public let isIspproxy: Bool?
    /// In Public Proxy IP's 90-day window: a public proxy listens here, or its traffic left from
    /// here. On a paid plan that includes it.
    public let isPubproxy: Bool?
    /// In Hosting IP: a hosting or cloud network. On a paid plan that includes it.
    public let isHosting: Bool?
    /// In CDN IP: a content delivery network. On a paid plan that includes it.
    public let isCdn: Bool?
    /// In Bot IP: an automated client's address, such as a search engine's or an AI company's
    /// crawler, an uptime monitor, an internet scanner or a webhook sender. ``bot`` says whose.
    /// On a paid plan that includes it.
    public let isBot: Bool?
    /// In Anycast IP: announced from many places at once.
    public let isAnycast: Bool
    /// In Carrier IP: a mobile carrier's address space. On a paid plan that includes it.
    public let isCarrier: Bool?
    /// In Satellite IP: a satellite operator's address space. On a paid plan that includes it.
    public let isSatellite: Bool?
    /// In SSH IP: an SSH server answered here. On a paid plan that includes it.
    public let isSsh: Bool?
    /// In SMTP IP: a mail server answered here. On a paid plan that includes it.
    public let isSmtp: Bool?
    /// In Web IP: a web server answered here on port 80 or 443. On a paid plan that includes it.
    public let isWeb: Bool?
    /// In DNS Resolver IP: a DNS server answered here, which may be a name server that answers for its
    /// own domains alone. One that looks up names for anybody has both `recursionAvailable` and
    /// `answerCorrect` true in ``DnsResolverDetail``. On a paid plan that includes it.
    public let isDnsResolver: Bool?
    /// In BitTorrent IP: a BitTorrent client was seen here in the last 90 days. On a paid plan
    /// that includes it.
    public let isBittorrent: Bool?
    /// In IP Place: the address's range serves a place, such as an airport, a hotel or a campus.
    /// ``place`` says which. On a paid plan.
    public let isPlace: Bool?

    /// VPN IP's row, empty when `isVpn` is false. On a paid plan that includes it; its `confidence` on the max tier.
    public let vpn: ClassDetail?
    /// Tor IP's row, empty when `isTor` is false.
    public let tor: ClassDetail
    /// Relay IP's row, empty when `isRelay` is false.
    public let relay: ClassDetail
    public let resproxy: ProxyDetail?
    public let dcproxy: ProxyDetail?
    public let mobproxy: ProxyDetail?
    /// ISP Proxy IP's row, empty when ``isIspproxy`` is false. On a paid plan that includes it.
    public let ispproxy: IspproxyDetail?
    public let pubproxy: PubproxyDetail?
    public let hosting: ClassDetail?
    public let cdn: ClassDetail?
    /// Bot IP's row, empty when ``isBot`` is false. On a paid plan that includes it.
    public let bot: BotDetail?
    public let carrier: CarrierDetail?
    public let satellite: SatelliteDetail?
    public let ssh: SshDetail?
    public let smtp: SmtpDetail?
    /// A row per port that answered, lowest first; empty when `isWeb` is false.
    public let web: [WebDetail]?
    public let dnsResolver: DnsResolverDetail?
    public let bittorrent: BitTorrentDetail?
    /// IP Place's row, empty when ``isPlace`` is false. On a paid plan that includes it.
    public let place: PlaceDetail?

    /// Where the address is. Every answer carries it.
    public let location: Location
    /// The network announcing the address. Every answer carries it.
    public let asn: Asn
    /// Who uses the address. On a paid plan that includes it; `nil` otherwise.
    public let company: Company?
    /// The name the address's reverse DNS record points to, empty when it has none.
    public let hostname: String
    /// Where to report abuse from the address. On a paid plan that includes it; `nil` otherwise.
    public let abuse: AbuseContact?
    public let whois: Whois?
    public let rwhois: Rwhois?
    /// How many registered domains resolve to the address, and the 10 most popular, from Reverse
    /// IP. On a paid plan that includes it; `nil` otherwise.
    public let reverseIp: ReverseIp?
    /// What ``reverseIp`` was called before 2026-12-02. The API no longer sends it, so a served
    /// answer reads `nil` here: read ``reverseIp``. Removed in the next major version.
    @available(*, deprecated, renamed: "reverseIp")
    public var hostedDomains: HostedDomains? { legacyHostedDomains }
    /// What ``hostedDomains`` reads. Stored apart because assigning a deprecated property in the
    /// initializer would warn.
    let legacyHostedDomains: HostedDomains?
    /// The agent the lookup's `userAgent` names and whether this address bears it out, when one
    /// was sent, on a paid plan that includes it. `nil` when none was, and on a bogon, which is
    /// answered locally.
    public let userAgent: UserAgentVerdict?
    /// The API no longer sends this, so a served answer reads `nil`: a key past its
    /// organization's quota, or a paid key's overage cap, is refused with a `429`. A call
    /// raises ``InternetDataErrorKind/quotaExceeded`` for a `true` one, carrying the answer
    /// as ``InternetDataError/result``.
    public let capReached: Bool?
}

/// The detail shape of the VPN, Tor, Relay, Hosting and CDN databases.
///
/// Every key is present when the object is populated; the object is empty when
/// its flag is false.
public struct ClassDetail: Sendable, Hashable {
    /// The provider's ID in its catalog; empty for an unattributed range, and on Tor.
    public let provider: String?
    /// The name the catalog gives the provider, empty where it names none.
    public let providerName: String?
    /// `high`, `medium` or `low`: how sure we are the range is what the flag says.
    public let confidence: String?
    /// The last day the range was seen as such.
    public let lastSeen: String?

    public var isEmpty: Bool {
        provider == nil && providerName == nil && confidence == nil && lastSeen == nil
    }
}

/// The detail shape of the residential, datacenter and mobile proxy databases: a proxy
/// pool's sightings of the address over 90 days or, where ``match`` is `block`, of its
/// IPv6 /64 over 7.
public struct ProxyDetail: Sendable, Hashable {
    /// The proxy pool's ID in its catalog, empty where unattributed.
    public let provider: String?
    /// The name the catalog gives it.
    public let providerName: String?
    /// The first day of the window the address, or on a `block` match its /64, was seen as an exit.
    public let firstSeen: String?
    /// The last day it was.
    public let lastSeen: String?
    /// How many times it was seen in the window.
    public let hits: Int?
    /// The highest share of the window's days, in percent, on which any one proxy pool saw it.
    public let hitsDaysPct: Int?
    /// How many pools it was seen in.
    public let providersNum: Int?
    /// How the address matched: `address` (this address itself) or `block` (another address in its
    /// IPv6 /64). On the residential and mobile proxy details only. A value the API adds after this
    /// release reads as served.
    public let match: String?

    public var isEmpty: Bool {
        provider == nil && providerName == nil && firstSeen == nil && lastSeen == nil
            && hits == nil && hitsDaysPct == nil && providersNum == nil && match == nil
    }
}

/// The detail shape of the ISP proxy database: a proxy server in a datacenter, on
/// address space an internet service provider registers or announces.
public struct IspproxyDetail: Sendable, Hashable {
    /// The proxy network's ID in its catalog, empty where unattributed, and the likely one below
    /// `high` confidence.
    public let provider: String?
    /// The name the catalog gives it.
    public let providerName: String?
    /// The first day the address was listed as an ISP proxy, kept while it stays listed.
    public let firstSeen: String?
    /// The last day it was listed, earlier than the newest day once it is no longer listed.
    public let lastSeen: String?
    /// How sure we are that the address is an ISP proxy: `high` where we're sure, `medium` where
    /// it likely is, and `low` where we're less sure than that. A value the API adds after this
    /// release reads as served.
    public let confidence: String?

    public var isEmpty: Bool {
        provider == nil && providerName == nil && firstSeen == nil && lastSeen == nil && confidence == nil
    }
}

/// The place an address's range serves, from IP Place: an airport, a hotel, a campus.
public struct PlaceDetail: Sendable, Hashable {
    /// The kind of place, such as `airport`, `hotel`, `stadium` or `university`. The list grows
    /// over time.
    public let category: String?
    /// The place's name, empty where it is not known or the place moves.
    public let name: String?
    /// The brand or chain the place belongs to, empty where none is known.
    public let brand: String?
    /// The place's latitude, as exact as ``coordPrecision`` says; `nil` for a place that moves, or
    /// where the plan leaves it out, never 0.
    public let latitude: Double?
    /// The place's longitude, as exact as ``coordPrecision`` says; `nil` for a place that moves, or
    /// where the plan leaves it out, never 0.
    public let longitude: Double?
    /// The place's city, or the range's where the place's is not known; empty for a place that moves.
    public let city: String?
    /// The ISO 3166 country code of the place, or of the range where the place's is not known.
    public let country: String?
    /// An airport's three-letter IATA code, empty for any other place.
    public let iata: String?
    /// `high` or `medium`: how sure we are that the range serves the place, `medium` less sure
    /// than `high`.
    public let confidence: String?
    /// The region (state or province) that ``city`` is in, empty where it has none or the place moves.
    public let region: String?
    /// What ``latitude`` and ``longitude`` point at: `place`, the place itself; `address`, its street
    /// address; `postal_code` or `city`, the center of either. Empty for a place that moves.
    public let coordPrecision: String?

    public var isEmpty: Bool {
        category == nil && name == nil && brand == nil && latitude == nil && longitude == nil && city == nil
            && country == nil && iata == nil && confidence == nil && region == nil && coordPrecision == nil
    }
}

/// The address in Public Proxy IP, both ends of a proxy: the address it listens
/// on and the address its traffic leaves from.
public struct PubproxyDetail: Sendable, Hashable {
    /// A public proxy listens here.
    public let entry: Bool?
    /// Public proxies' traffic leaves from here.
    public let exit: Bool?
    /// The protocols at either end, empty when unknown.
    public let protocols: [String]?
    /// How many ports a proxy listens on here.
    public let numPorts: Int?
    /// How many proxies' traffic left from here.
    public let numProxies: Int?
    /// The last day one was seen.
    public let lastSeen: String?
    /// The last day one answered a request, empty when none did.
    public let lastUsable: String?

    public var isEmpty: Bool {
        entry == nil && exit == nil && protocols == nil && numPorts == nil && numProxies == nil
            && lastSeen == nil && lastUsable == nil
    }
}

/// The bot that uses the address, from Bot IP: whose it is, what it does and
/// whether its operator vouches for the address.
public struct BotDetail: Sendable, Hashable {
    /// The bot operator's ID in its catalog; for an address that is not
    /// verified, the operator its claim named. Empty where no operator is known.
    public let provider: String?
    /// The operator's name, the one its claim named for an address that is not
    /// verified; empty where no operator is known.
    public let providerName: String?
    /// The bots the address serves, as their user agents name them (`Googlebot`,
    /// `GPTBot`); for an address that is not verified, the bots it claimed to be.
    /// Empty when none is named.
    public let agents: [String]?
    /// What those bots do, such as `search_engine`, `ai_training` or `monitoring`;
    /// empty where unknown.
    public let categories: [String]?
    /// The operator vouches for the address, so the bots in ``agents`` really are its.
    public let verified: Bool?
    /// `verified`, `declared`, `spoofed` or `undeclared`.
    public let identity: String?
    /// How a verified address verified: `list`, `rdns` or `owner`; empty when not verified.
    public let verifiedBy: String?
    /// `high`, `medium` or `low`: how sure we are the address is what the row says.
    public let confidence: String?
    /// The first day the address was seen as such.
    public let firstSeen: String?
    /// The last day it was.
    public let lastSeen: String?

    public var isEmpty: Bool {
        provider == nil && providerName == nil && agents == nil && categories == nil && verified == nil
            && identity == nil && verifiedBy == nil && confidence == nil && firstSeen == nil
            && lastSeen == nil
    }
}

/// The mobile carrier whose address space this is, from Carrier IP.
public struct CarrierDetail: Sendable, Hashable {
    public let name: String?
    /// Its mobile country code.
    public let mcc: String?
    /// Its mobile network code.
    public let mnc: String?
    /// ISO 3166 country code.
    public let country: String?
    /// `high`, `medium` or `low`.
    public let confidence: String?

    public var isEmpty: Bool {
        name == nil && mcc == nil && mnc == nil && country == nil && confidence == nil
    }
}

/// The satellite operator whose address space this is, from Satellite IP.
public struct SatelliteDetail: Sendable, Hashable {
    /// The operator's ID in Satellite IP Provider.
    public let provider: String?
    public let providerName: String?
    /// The orbit: `leo`, `meo` or `geo`.
    public let orbit: String?
    /// Who the space serves, such as consumer or maritime.
    public let segment: String?
    /// ISO 3166 country code.
    public let country: String?
    /// The AS the operator announces it from.
    public let asn: Int?
    /// `high`, `medium` or `low`.
    public let confidence: String?

    public var isEmpty: Bool {
        provider == nil && providerName == nil && orbit == nil && segment == nil && country == nil
            && asn == nil && confidence == nil
    }
}

/// The SSH server that answered here, from SSH IP.
public struct SshDetail: Sendable, Hashable {
    public let port: Int?
    public let banner: String?
    /// Its host key's fingerprint.
    public let hostKeyFp: String?
    /// A session was set up.
    public let sessionOk: Bool?
    /// The first day it answered.
    public let firstSeen: String?
    /// The last day it did.
    public let lastSeen: String?

    public var isEmpty: Bool {
        port == nil && banner == nil && hostKeyFp == nil && sessionOk == nil && firstSeen == nil
            && lastSeen == nil
    }
}

/// The mail server that answered here, from SMTP IP.
public struct SmtpDetail: Sendable, Hashable {
    public let port: Int?
    public let banner: String?
    /// A session was set up.
    public let sessionOk: Bool?
    /// The first day it answered.
    public let firstSeen: String?
    /// The last day it did.
    public let lastSeen: String?

    public var isEmpty: Bool {
        port == nil && banner == nil && sessionOk == nil && firstSeen == nil && lastSeen == nil
    }
}

/// One port a web server answered on, from Web IP.
public struct WebDetail: Sendable, Hashable {
    /// 80 or 443.
    public let port: Int
    /// A TLS handshake completed.
    public let tlsOk: Bool
    /// An HTTP response came back.
    public let sessionOk: Bool
    /// Its status, 0 where none came.
    public let statusCode: Int
    /// Its `Server` header.
    public let server: String
    /// Where it redirected.
    public let location: String
    /// The page's title.
    public let title: String
    /// The certificate's subject common name.
    public let certSubjectCn: String
    /// Its subject organization.
    public let certSubjectO: String
    /// Its issuer.
    public let certIssuerDn: String
    /// Browsers trust it.
    public let certBrowserTrusted: Bool
    /// The TLS version negotiated, empty without TLS.
    public let tlsVersion: String
    /// The first day the port was open.
    public let firstSeen: String
    /// The last day it was.
    public let lastSeen: String
}

/// The DNS server that answered here, from DNS Resolver IP.
public struct DnsResolverDetail: Sendable, Hashable {
    public let port: Int?
    /// It offered recursion.
    public let recursionAvailable: Bool?
    /// Its answer's response code.
    public let rcode: Int?
    /// Its answer was right.
    public let answerCorrect: Bool?
    /// The first day it answered.
    public let firstSeen: String?
    /// The last day it did.
    public let lastSeen: String?

    public var isEmpty: Bool {
        port == nil && recursionAvailable == nil && rcode == nil && answerCorrect == nil
            && firstSeen == nil && lastSeen == nil
    }
}

/// The BitTorrent clients seen here, from BitTorrent IP.
public struct BitTorrentDetail: Sendable, Hashable {
    /// A client here answered, or two or more reported it at once.
    public let verified: Bool?
    /// A client here derived its node ID from the address (BEP 42).
    public let idMatchesIp: Bool?
    /// The first day a client was seen here.
    public let firstSeen: String?
    /// The last day.
    public let lastSeen: String?
    /// The last day one answered, empty when none did.
    public let lastReachable: String?
    /// On how many days.
    public let daysSeen: Int?
    /// Distinct ports over the window.
    public let numPorts: Int?
    /// The most on one day.
    public let peakNumPorts: Int?
    /// A DHT indexer rather than people.
    public let indexer: Bool?
    /// The two-letter codes its clients name themselves by.
    public let clients: [String]?

    public var isEmpty: Bool {
        verified == nil && idMatchesIp == nil && firstSeen == nil && lastSeen == nil
            && lastReachable == nil && daysSeen == nil && numPorts == nil && peakNumPorts == nil
            && indexer == nil && clients == nil
    }
}

/// What a lookup's user agent says the client is, and whether the address bears
/// it out.
public struct UserAgentVerdict: Sendable, Hashable {
    /// The agent the user agent names, such as `Googlebot` or `Chrome`;
    /// `Unknown` where it names none.
    public let agent: String
    /// What kind of client the user agent says it is: `browser`, `inapp`,
    /// `automation`, `bot`, `ai-bot`, `http-client` or `unknown`.
    public let kind: String
    /// Whether the address bears the agent out.
    public let verdict: Verdict

    /// Whether the address bears a user agent out. A value the API adds after
    /// this release reads as itself, with ``Vocabulary/isKnown`` false.
    public struct Verdict: Vocabulary {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// The agent's operator vouches for this address as it.
        public static let verified = Verdict(rawValue: "verified")
        /// The operator of a bot that publishes its addresses, or whose
        /// registered space it uses, does not vouch for this one, or this address
        /// posed as the bot before.
        public static let spoofed = Verdict(rawValue: "spoofed")
        /// A bot no published list or registered space can confirm.
        public static let unverifiable = Verdict(rawValue: "unverifiable")
        /// A browser, an app or a script.
        public static let notBot = Verdict(rawValue: "not_bot")

        public static let known: [Verdict] = [.verified, .spoofed, .unverifiable, .notBot]
    }
}

/// Where the address is. The first ten members are on every plan, an empty string where unknown;
/// the rest are on a paid plan that includes them.
public struct Location: Sendable, Hashable {
    /// The continent code, e.g. `EU`.
    public let continent: String
    public let continentName: String
    /// The ISO 3166-1 alpha-2 country code, e.g. `AT`.
    public let country: String
    public let countryName: String
    /// The IANA time zone, e.g. `Europe/Vienna`.
    public let timezone: String
    /// The ISO 4217 code of the country's currency, e.g. `EUR`.
    public let currencyCode: String
    public let currencyName: String
    public let currencySymbol: String
    public let flagEmoji: String
    /// The flag's code points, e.g. `U+1F1E6 U+1F1F9`.
    public let flagUnicode: String
    /// The region, a state or province.
    public let region: String?
    /// The ISO 3166-2 region code.
    public let regionCode: String?
    public let city: String?
    public let postalCode: String?
    /// The latitude of the city.
    public let latitude: Double?
    /// The longitude of the city.
    public let longitude: Double?
    /// The radius in km holding the true location with 67% confidence.
    public let accuracyRadius: Int?
    /// The GeoNames ID of the city.
    public let geonameId: String?
    /// The US TV market (DMA) code.
    public let dmaCode: String?
    /// The day the range's location last changed.
    public let lastChanged: String?
}

/// The network announcing the address, from IP ASN. `asn` is 0 and the rest
/// empty where no announcement covers it.
public struct Asn: Sendable, Hashable {
    /// The AS number, or 0.
    public let asn: Int
    /// The organization that operates the AS.
    public let name: String
    /// The AS operator's own domain.
    public let domain: String
    /// The kind of network it runs. On a paid plan that includes it; `nil` otherwise.
    public let type: String?
    /// The announced prefix covering the address.
    public let prefix: String
    /// The country its registry assigned it to.
    public let country: String?
    /// The announcement's RPKI status.
    public let rpkiStatus: String?
}

/// Who uses the address, from IP Company. The basics carry none: ``LookupResult/company``
/// is `nil` there.
public struct Company: Sendable, Hashable {
    public let name: String
    public let domain: String
    /// `hosting`, `isp`, `business`, `education` or `government`. On a paid plan that includes
    /// it.
    public let type: String?
    /// ISO 3166 country code. On a paid plan that includes it.
    public let country: String?
}

/// Where to report abuse from the address, from IP Abuse Contact. The basics carry
/// none: ``LookupResult/abuse`` is `nil` there.
public struct AbuseContact: Sendable, Hashable {
    public let email: String
    public let name: String?
    public let phone: String?
    public let address: String?
    /// ISO 3166 country code.
    public let country: String?
    /// The registry block it was derived from.
    public let network: String?
    /// ARIN reports the contact answered its yearly validation.
    public let validated: Bool?
    /// Since when it has not.
    public let unvalidatedSince: String?
}

/// IP Whois's most specific record covering the address.
public struct Whois: Sendable, Hashable {
    /// The network name of the record.
    public let id: String
    /// Its holder.
    public let name: String
    /// The registry's handle for the holder.
    public let org: String
    /// ISO 3166 country code.
    public let country: String
    /// The registry's assignment status.
    public let status: String
    /// The registry, or `rwhois`.
    public let source: String
    /// The holder's domain.
    public let domain: String
    /// The record's abuse contact.
    public let abuseEmail: String
    /// The AS announcing the record's start address.
    public let asn: Int
}

/// IP RWHOIS's most specific network covering the address.
public struct Rwhois: Sendable, Hashable {
    /// The network's identifier on the operator's RWHOIS server.
    public let id: String
    /// Its assignee.
    public let name: String
    /// ISO 3166 country code.
    public let country: String
    /// The operator that published it.
    public let source: String
    /// The contact emails' domain.
    public let domain: String
    /// Its abuse contact.
    public let abuseEmail: String
}

/// From Reverse IP: how many registered domains resolve to the address, and the 10 most popular.
public struct ReverseIp: Sendable, Hashable {
    /// How many registered domains resolve to the address.
    public let total: Int
    /// Up to 10 of them, the most popular first; empty when none does.
    public let domains: [String]?
}

/// The shape of the deprecated ``LookupResult/hostedDomains``, the same as ``ReverseIp``, the shape of
/// the member that replaces it.
public struct HostedDomains: Sendable, Hashable {
    /// How many registered domains resolve to the address.
    public let total: Int
    /// Up to 10 of them, the most popular first; empty when none does.
    public let domains: [String]?
}

// The one place a served answer becomes the public shape. Absent-versus-false
// survives for free: every member the spec does not require is already an
// Optional, so copying it across cannot collapse `false` into "not in this answer".
extension LookupResult {
    init(_ body: Components.Schemas.LookupResponse) throws {
        self.ip = body.ip
        self.isBogon = body.isBogon
        self.isVpn = body.isVpn
        self.isTor = body.isTor
        self.isRelay = body.isRelay
        self.isResproxy = body.isResproxy
        self.isDcproxy = body.isDcproxy
        self.isMobproxy = body.isMobproxy
        self.isIspproxy = body.isIspproxy
        self.isPubproxy = body.isPubproxy
        self.isHosting = body.isHosting
        self.isCdn = body.isCdn
        self.isBot = body.isBot
        self.isAnycast = body.isAnycast
        self.isCarrier = body.isCarrier
        self.isSatellite = body.isSatellite
        self.isSsh = body.isSsh
        self.isSmtp = body.isSmtp
        self.isWeb = body.isWeb
        self.isDnsResolver = body.isDnsResolver
        self.isBittorrent = body.isBittorrent
        self.isPlace = body.isPlace
        self.vpn = try body.vpn.map { try ClassDetail($0.value1, "vpn") }
        self.tor = try ClassDetail(body.tor.value1, "tor")
        self.relay = try ClassDetail(body.relay.value1, "relay")
        self.resproxy = try body.resproxy.map { try ProxyDetail($0.value1, "resproxy") }
        self.dcproxy = try body.dcproxy.map { try ProxyDetail($0.value1, "dcproxy") }
        self.mobproxy = try body.mobproxy.map { try ProxyDetail($0.value1, "mobproxy") }
        self.ispproxy = try body.ispproxy.map { try IspproxyDetail($0.value1) }
        self.pubproxy = try body.pubproxy.map { try PubproxyDetail($0.value1) }
        self.hosting = try body.hosting.map { try ClassDetail($0.value1, "hosting") }
        self.cdn = try body.cdn.map { try ClassDetail($0.value1, "cdn") }
        self.bot = try body.bot.map { try BotDetail($0.value1) }
        self.carrier = body.carrier.map { CarrierDetail($0.value1) }
        self.satellite = body.satellite.map { SatelliteDetail($0.value1) }
        self.ssh = try body.ssh.map { try SshDetail($0.value1) }
        self.smtp = try body.smtp.map { try SmtpDetail($0.value1) }
        self.web = try body.web?.map(WebDetail.init)
        self.dnsResolver = try body.dnsResolver.map { try DnsResolverDetail($0.value1) }
        self.bittorrent = try body.bittorrent.map { try BitTorrentDetail($0.value1) }
        self.place = body.place.map { PlaceDetail($0.value1) }
        self.location = Location(body.location)
        self.asn = Asn(body.asn)
        self.company = body.company.map { Company($0) }
        self.hostname = body.hostname
        self.abuse = body.abuse.map { AbuseContact($0) }
        self.whois = body.whois.map(Whois.init)
        self.rwhois = body.rwhois.map(Rwhois.init)
        self.reverseIp = body.reverseIp.map { ReverseIp(total: $0.total, domains: $0.domains) }
        self.legacyHostedDomains = servedHostedDomains(of: body).map {
            HostedDomains(total: $0.value1.total, domains: $0.value1.domains)
        }
        self.userAgent = try body.userAgent.map { try UserAgentVerdict($0.value1) }
        self.capReached = servedCapReached(of: body)
    }
}

extension ClassDetail {
    init(_ wire: Components.Schemas.ClassDetail, _ member: String) throws {
        self.init(
            provider: wire.provider, providerName: wire.providerName, confidence: wire.confidence,
            lastSeen: try seenDay(wire.lastSeen, "\(member).last_seen"),
        )
    }

    static let empty = ClassDetail(provider: nil, providerName: nil, confidence: nil, lastSeen: nil)
}

extension ProxyDetail {
    init(_ wire: WireProxyDetail, _ member: String) throws {
        self.init(
            provider: wire.provider, providerName: wire.providerName,
            firstSeen: try seenDay(wire.firstSeen, "\(member).first_seen"),
            lastSeen: try seenDay(wire.lastSeen, "\(member).last_seen"), hits: wire.hits, hitsDaysPct: wire.hitsDaysPct,
            providersNum: wire.providersNum, match: wire.match,
        )
    }

    static let empty = ProxyDetail(
        provider: nil, providerName: nil, firstSeen: nil, lastSeen: nil, hits: nil, hitsDaysPct: nil,
        providersNum: nil, match: nil,
    )
}

/// The spec's `ProxyDetail`, read in place of the generated type (the config's
/// `typeOverrides`), whose closed `match` would fail the whole call on a value the
/// API adds. No member is required, as the spec lists them.
struct WireProxyDetail: Codable, Hashable, Sendable {
    var match: String?
    var provider: String?
    var providerName: String?
    var firstSeen: String?
    var lastSeen: String?
    var hits: Int?
    var hitsDaysPct: Int?
    var providersNum: Int?

    enum CodingKeys: String, CodingKey {
        case match
        case provider
        case providerName = "provider_name"
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
        case hits
        case hitsDaysPct = "hits_days_pct"
        case providersNum = "providers_num"
    }
}

extension PlaceDetail {
    init(_ wire: Components.Schemas.PlaceDetail) {
        self.init(
            category: wire.category, name: wire.name, brand: wire.brand, latitude: wire.latitude,
            longitude: wire.longitude, city: wire.city, country: wire.country, iata: wire.iata,
            confidence: wire.confidence, region: wire.region, coordPrecision: wire.coordPrecision,
        )
    }

    static let empty = PlaceDetail(
        category: nil, name: nil, brand: nil, latitude: nil, longitude: nil, city: nil, country: nil, iata: nil,
        confidence: nil, region: nil, coordPrecision: nil,
    )
}

extension IspproxyDetail {
    init(_ wire: WireIspproxyDetail) throws {
        self.init(
            provider: wire.provider, providerName: wire.providerName,
            firstSeen: try seenDay(wire.firstSeen, "ispproxy.first_seen"),
            lastSeen: try seenDay(wire.lastSeen, "ispproxy.last_seen"), confidence: wire.confidence,
        )
    }

    static let empty = IspproxyDetail(provider: nil, providerName: nil, firstSeen: nil, lastSeen: nil, confidence: nil)
}

/// The spec's `IspproxyDetail`, read in place of the generated type (the config's
/// `typeOverrides`), whose closed `confidence` would fail the whole call on a value
/// the API adds. No member is required, as the spec lists them.
struct WireIspproxyDetail: Codable, Hashable, Sendable {
    var provider: String?
    var providerName: String?
    var firstSeen: String?
    var lastSeen: String?
    var confidence: String?

    enum CodingKeys: String, CodingKey {
        case provider
        case providerName = "provider_name"
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
        case confidence
    }
}

extension PubproxyDetail {
    init(_ wire: Components.Schemas.PubproxyDetail) throws {
        self.init(
            entry: wire.entry, exit: wire.exit, protocols: wire.protocols, numPorts: wire.numPorts,
            numProxies: wire.numProxies, lastSeen: try seenDay(wire.lastSeen, "pubproxy.last_seen"),
            lastUsable: wire.lastUsable,
        )
    }

    static let empty = PubproxyDetail(
        entry: nil, exit: nil, protocols: nil, numPorts: nil, numProxies: nil, lastSeen: nil,
        lastUsable: nil,
    )
}

extension BotDetail {
    init(_ wire: Components.Schemas.BotDetail) throws {
        self.init(
            provider: wire.provider, providerName: wire.providerName, agents: wire.agents,
            categories: wire.categories, verified: wire.verified, identity: wire.identity,
            verifiedBy: wire.verifiedBy, confidence: wire.confidence,
            firstSeen: try seenDay(wire.firstSeen, "bot.first_seen"), lastSeen: try seenDay(wire.lastSeen, "bot.last_seen"),
        )
    }

    static let empty = BotDetail(
        provider: nil, providerName: nil, agents: nil, categories: nil, verified: nil, identity: nil,
        verifiedBy: nil, confidence: nil, firstSeen: nil, lastSeen: nil,
    )
}

extension CarrierDetail {
    init(_ wire: Components.Schemas.CarrierDetail) {
        self.init(
            name: wire.name, mcc: wire.mcc, mnc: wire.mnc, country: wire.country,
            confidence: wire.confidence,
        )
    }

    static let empty = CarrierDetail(name: nil, mcc: nil, mnc: nil, country: nil, confidence: nil)
}

extension SatelliteDetail {
    init(_ wire: Components.Schemas.SatelliteDetail) {
        self.init(
            provider: wire.provider, providerName: wire.providerName, orbit: wire.orbit,
            segment: wire.segment, country: wire.country, asn: wire.asn.map(Int.init(asNumber:)), confidence: wire.confidence,
        )
    }

    static let empty = SatelliteDetail(
        provider: nil, providerName: nil, orbit: nil, segment: nil, country: nil, asn: nil,
        confidence: nil,
    )
}

extension SshDetail {
    init(_ wire: Components.Schemas.SshDetail) throws {
        self.init(
            port: wire.port, banner: wire.banner, hostKeyFp: wire.hostKeyFp, sessionOk: wire.sessionOk,
            firstSeen: try seenDay(wire.firstSeen, "ssh.first_seen"), lastSeen: try seenDay(wire.lastSeen, "ssh.last_seen"),
        )
    }

    static let empty = SshDetail(
        port: nil, banner: nil, hostKeyFp: nil, sessionOk: nil, firstSeen: nil, lastSeen: nil,
    )
}

extension SmtpDetail {
    init(_ wire: Components.Schemas.SmtpDetail) throws {
        self.init(
            port: wire.port, banner: wire.banner, sessionOk: wire.sessionOk,
            firstSeen: try seenDay(wire.firstSeen, "smtp.first_seen"), lastSeen: try seenDay(wire.lastSeen, "smtp.last_seen"),
        )
    }

    static let empty = SmtpDetail(port: nil, banner: nil, sessionOk: nil, firstSeen: nil, lastSeen: nil)
}

extension WebDetail {
    init(_ wire: Components.Schemas.WebDetail) throws {
        self.port = wire.port
        self.tlsOk = wire.tlsOk
        self.sessionOk = wire.sessionOk
        self.statusCode = wire.statusCode
        self.server = wire.server
        self.location = wire.location
        self.title = wire.title
        self.certSubjectCn = wire.certSubjectCn
        self.certSubjectO = wire.certSubjectO
        self.certIssuerDn = wire.certIssuerDn
        self.certBrowserTrusted = wire.certBrowserTrusted
        self.tlsVersion = wire.tlsVersion
        self.firstSeen = try seenDay(wire.firstSeen, "web.first_seen")
        self.lastSeen = try seenDay(wire.lastSeen, "web.last_seen")
    }
}

extension DnsResolverDetail {
    init(_ wire: Components.Schemas.DnsResolverDetail) throws {
        self.init(
            port: wire.port, recursionAvailable: wire.recursionAvailable, rcode: wire.rcode,
            answerCorrect: wire.answerCorrect, firstSeen: try seenDay(wire.firstSeen, "dns_resolver.first_seen"),
            lastSeen: try seenDay(wire.lastSeen, "dns_resolver.last_seen"),
        )
    }

    static let empty = DnsResolverDetail(
        port: nil, recursionAvailable: nil, rcode: nil, answerCorrect: nil, firstSeen: nil, lastSeen: nil,
    )
}

extension BitTorrentDetail {
    init(_ wire: Components.Schemas.BitTorrentDetail) throws {
        self.init(
            verified: wire.verified, idMatchesIp: wire.idMatchesIp,
            firstSeen: try seenDay(wire.firstSeen, "bittorrent.first_seen"),
            lastSeen: try seenDay(wire.lastSeen, "bittorrent.last_seen"), lastReachable: wire.lastReachable, daysSeen: wire.daysSeen,
            numPorts: wire.numPorts, peakNumPorts: wire.peakNumPorts, indexer: wire.indexer,
            clients: wire.clients,
        )
    }

    static let empty = BitTorrentDetail(
        verified: nil, idMatchesIp: nil, firstSeen: nil, lastSeen: nil, lastReachable: nil, daysSeen: nil,
        numPorts: nil, peakNumPorts: nil, indexer: nil, clients: nil,
    )
}

extension Location {
    init(_ wire: Components.Schemas.Location) {
        self.continent = wire.continent
        self.continentName = wire.continentName
        self.country = wire.country
        self.countryName = wire.countryName
        self.timezone = wire.timezone
        self.currencyCode = wire.currencyCode
        self.currencyName = wire.currencyName
        self.currencySymbol = wire.currencySymbol
        self.flagEmoji = wire.flagEmoji
        self.flagUnicode = wire.flagUnicode
        self.region = wire.region
        self.regionCode = wire.regionCode
        self.city = wire.city
        self.postalCode = wire.postalCode
        self.latitude = wire.latitude
        self.longitude = wire.longitude
        self.accuracyRadius = wire.accuracyRadius
        self.geonameId = wire.geonameId
        self.dmaCode = wire.dmaCode
        self.lastChanged = wire.lastChanged
    }

    /// Every member present and empty, as the API answers a bogon.
    static let empty = Location(
        continent: "", continentName: "", country: "", countryName: "", timezone: "",
        currencyCode: "", currencyName: "", currencySymbol: "", flagEmoji: "", flagUnicode: "",
        region: "", regionCode: "", city: "", postalCode: "", latitude: 0, longitude: 0,
        accuracyRadius: 0, geonameId: "", dmaCode: "", lastChanged: "",
    )
}

extension Asn {
    init(_ wire: Components.Schemas.Asn) {
        self.asn = Int(asNumber: wire.asn)
        self.name = wire.name
        self.domain = wire.domain
        self.type = wire._type
        self.prefix = wire.prefix
        self.country = wire.country
        self.rpkiStatus = wire.rpkiStatus
    }

    /// AS 0 and every other member empty, as the API answers a bogon.
    static let empty = Asn(asn: 0, name: "", domain: "", type: "", prefix: "", country: "", rpkiStatus: "")
}

extension UserAgentVerdict {
    init(_ wire: WireUserAgentVerdict) throws {
        self.agent = wire.agent
        self.kind = wire.kind
        self.verdict = try vocabulary(wire.verdict, "user_agent.verdict")
    }
}

/// The spec's `UserAgentVerdict`, read in place of the generated type (the
/// config's `typeOverrides`), whose closed `verdict` would fail the whole call
/// on a value the API adds. Every member is required, as the spec lists them.
struct WireUserAgentVerdict: Codable, Hashable, Sendable {
    var agent: String
    var kind: String
    var verdict: String
}

extension Company {
    init(_ wire: Components.Schemas.Company) {
        self.name = wire.name
        self.domain = wire.domain
        self.type = wire._type
        self.country = wire.country
    }

    static let empty = Company(name: "", domain: "", type: "", country: "")
}

extension AbuseContact {
    init(_ wire: Components.Schemas.AbuseContact) {
        self.email = wire.email
        self.name = wire.name
        self.phone = wire.phone
        self.address = wire.address
        self.country = wire.country
        self.network = wire.network
        self.validated = wire.validated
        self.unvalidatedSince = wire.unvalidatedSince
    }

    static let empty = AbuseContact(
        email: "", name: "", phone: "", address: "", country: "", network: "", validated: false,
        unvalidatedSince: "",
    )
}

extension Whois {
    init(_ wire: Components.Schemas.Whois) {
        self.id = wire.id
        self.name = wire.name
        self.org = wire.org
        self.country = wire.country
        self.status = wire.status
        self.source = wire.source
        self.domain = wire.domain
        self.abuseEmail = wire.abuseEmail
        self.asn = Int(asNumber: wire.asn)
    }

    static let empty = Whois(
        id: "", name: "", org: "", country: "", status: "", source: "", domain: "", abuseEmail: "", asn: 0,
    )
}

extension Rwhois {
    init(_ wire: Components.Schemas.Rwhois) {
        self.id = wire.id
        self.name = wire.name
        self.country = wire.country
        self.source = wire.source
        self.domain = wire.domain
        self.abuseEmail = wire.abuseEmail
    }

    static let empty = Rwhois(id: "", name: "", country: "", source: "", domain: "", abuseEmail: "")
}

extension Int {
    /// An AS number as the spec types it (`format: int64`). Every AS number fits a
    /// 64-bit `Int`; where `Int` is 32 bits (watchOS's `arm64_32`) one past
    /// `Int.max` is held at `Int.max` rather than trapping the caller's process.
    init(asNumber value: Int64) {
        self.init(clamping: value)
    }
}

// A seen day is `format: date`, which reaches the generated type as a plain
// string, so nothing else checks it: `tomorrow`, 30 February and a date-time
// would come back as served. It is the call's retried `server_error`.
func seenDay(_ value: String, _ member: String) throws -> String {
    guard RFC3339.isFullDate(value) else {
        throw InternetDataError.unreadable("\(member) \(value.debugDescription), no YYYY-MM-DD date,", status: 200)
    }
    return value
}

func seenDay(_ value: String?, _ member: String) throws -> String? {
    try value.map { try seenDay($0, member) }
}
