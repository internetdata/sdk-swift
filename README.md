# [<img src="https://s3.internetdata.io/internetdata-public/brand/mark.svg" alt="InternetData" height="28"/>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) InternetData Swift Client Library

[![Swift](https://img.shields.io/badge/swift-6.1%2B-F05138.svg)](https://swift.org)
[![license](https://img.shields.io/github/license/internetdata/sdk-swift)](LICENSE)

The official Swift client library for the [InternetData](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) API.

It tells you what every InternetData database says about an IP address, an AS or a domain, and it downloads the databases your organization is licensed for.

## Getting Started

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/internetdata/sdk-swift.git", from: "4.5.0"),
]
```

and the library to your target. The repository ends in `sdk-swift`, which is the package name SwiftPM derives, but the library it exposes is `InternetData`:

```swift
.target(
    name: "YourTarget",
    dependencies: [.product(name: "InternetData", package: "sdk-swift")],
)
```

Requires Swift 6.1 or newer, and macOS 13, iOS 16, tvOS 16, watchOS 9 or visionOS 1 on Apple platforms. Linux is supported on any distribution the Swift toolchain runs on.

## Usage

**Start with a free API key**, no card needed: create one in the [console](https://app.internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) and pass it in. A free key answers the basics on its organization's quota: the Tor, relay and anycast flags, the hostname, `location` to the country and `asn` without its `type`, an AS's registry row, and a domain's registration and record-type flags. Past the quota, each lookup throws `quotaExceeded` until the quota resets ([below](#when-your-quota-is-spent)). A paid plan answers more, the company and its abuse contact, the VPN and proxy flags, the city, WHOIS, the services and a domain's records among them, at the volume you need ([pricing](https://internetdata.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift)).

```swift
import Foundation
import InternetData

let client = InternetDataClient(apiKey: ProcessInfo.processInfo.environment["INTERNETDATA_API_KEY"]!)

let result = try await client.lookup("146.70.116.130")
print(result.location.country)   // AT
print(result.asn.name)           // M247 Europe SRL
print(result.isTor)              // false
```

### A paid plan's fields

A paid plan answers more: who uses the address and its abuse contact, the VPN, proxy, hosting and CDN flags and the provider and confidence behind each, the bot, carrier, satellite, SSH, SMTP, web, DNS resolver, BitTorrent and place flags and the rows behind them, including whose bot uses the address and whether its operator vouches for it, whether a request's user agent is borne out by its address ([below](#a-visitors-user-agent)), the city and the coordinates, the Whois records, and the registered domains that resolve to it (`reverseIp`), a count and the 10 most popular, each on a plan that includes it. A free key's answer leaves each of them out, and so does a paid plan that does not include one:

```swift
let result = try await client.lookup("146.70.116.130")
print(result.isVpn)               // Optional(true), on a paid plan
print(result.vpn?.providerName)   // Optional("Mullvad"), on a paid plan that includes it
print(result.location.city)       // Optional("Vienna"), on a paid plan
```

`isIspproxy` and `ispproxy` are on a paid plan that includes them too: an ISP proxy, a proxy server in a datacenter on address space an internet service provider registers or announces, so you can treat it apart from a datacenter proxy. `ispproxy` names the `provider`, the `firstSeen` and `lastSeen` days and a `confidence` of `high`, `medium` or `low`.

`isPlace` is on a paid plan, and `place` on a paid plan that includes it: the address's range serves a place, such as an airport, a hotel or a campus. `place` names its `category`, `name`, `brand`, `city`, `region`, `country`, `iata` and `confidence`, and its point in `latitude` and `longitude`, each a `Double?` that is `nil` for a place that moves or where your plan does not include it, never 0. `coordPrecision` says what that point is: `place`, the place itself; `address`, its street address; `postal_code` or `city`, the center of either; empty for a place that moves.

Every setting has a default, and `InternetDataClient.Options` is where you change one:

```swift
let client = InternetDataClient(options: .init(apiKey: key, concurrency: 32, retries: 4))
```

### When your quota is spent

The API answers a spent quota with a `429` without `Retry-After`: your organization's quota is spent (or a paid key's overage cap is reached), and it lasts until the quota resets, so the call throws `quotaExceeded` and never retries it. An address using no key has a quota of its own, refused the same way. A batch holds it as that address's error. An answer that carries `capReached` true (none does today) throws the same kind, so a program never runs on without the fields it was built on without anyone noticing. That error has status 200, is never retried, and carries the answer in `result`, typed as the call's: `.lookup` for `lookup`, `myIP` and a batch entry, `.asn` for `lookupASN` and `.domain` for `lookupDomain`. No option turns it off, and catching it is how you carry on:

```swift
do {
    let result = try await client.lookup("146.70.116.130")
    print(result.isVpn ?? false)
} catch let error as InternetDataError where error.kind == .quotaExceeded {
    // An answer whose capReached is true, thrown with the answer attached.
    if case .lookup(let capped)? = error.result {
        print(capped.location.country)   // AT
    }
}
```

A bogon never throws it. A `quotaExceeded` that is a `429` has no `result`.

### Your own address

```swift
let result = try await client.myIP()
print(result.ip)   // the address we saw this call come from
```

Same answer `lookup` would give for that address, and it counts against your organization's quota the same way. It is deliberately not cached: which address you are is the whole question, and a machine that moves between networks would otherwise be told where it used to be.

### A visitor's user agent

Pass the `User-Agent` header of the request you are deciding on, and on a paid plan that includes it the answer carries `userAgent`: the agent it names, what kind of client that is, and whether this address bears it out. A request claiming to be Googlebot from an address Google does not vouch for comes back `spoofed`:

```swift
let result = try await client.lookup(visitorIP, userAgent: userAgentHeader)
if let ua = result.userAgent {
    print(ua.agent)                  // Googlebot
    print(ua.kind)                   // bot
    print(ua.verdict == .verified)   // true: Google vouches for this address
}
```

`verdict` is `.verified`, `.spoofed`, `.unverifiable` (a bot nothing published can confirm) or `.notBot` (a browser, an app or a script), and reads a value the API adds later as itself ([below](#a-value-the-api-adds)). `myIP(userAgent:)` takes one too, and a batch takes each address's, keyed by the address as you list it:

```swift
let results = try await client.lookupBatch(ips, userAgents: ["66.249.66.1": googlebotHeader])
```

An answer is cached per address and user agent, so the same address with another agent, or with none, is a request of its own. An empty user agent is none, and one longer than 1024 characters is sent and cut there by the API. A private or reserved address is answered locally and carries no `userAgent`. A free key's answer never carries it.

### An AS or a domain

```swift
let asn = try await client.lookupASN(9009)
print(asn.name, asn.registry)    // M247 Europe SRL ripe

let domain = try await client.lookupDomain("example.com")
print(domain.isRegistered)       // true
print(domain.dns?.mx.first?.host) // on a paid plan
```

A paid plan adds more, each on a plan that includes it: an AS's Whois record, the prefixes it announces, its rank, Tier 1 flag, upstreams, peers and downstreams, and the domains it hosts (`reverseAsn`), and a domain's DNS records, the network announcing each of its addresses, the other domains on its first IPv4 address (`reverseIp`), the domains naming it their nameserver (`reverseNs`) or mail server (`reverseMx`), its `company`, its organization's IP ranges, whether it's a disposable email domain, what its home page says and links to, and the domains whose home page redirects or links to it. Neither is cached or batched, and `lookup` takes an address alone: it refuses an AS or a domain as `badRequest` before sending anything. Since 4.1.0 `hostedDomains` on an address or an AS and `cohostedDomains` on a domain are deprecated: they still read as before, equal to `reverseIp` or `reverseAsn`, and go in the next major version.

### Your plan and usage

```swift
let acct = try await client.myEntitlement()
print(acct.plan.key)          // the plan your key is on
print(acct.plan.name)         // its name to show, "Free" on the free plan
print(acct.usage.requests)    // 580
print(acct.usage.windowEnd)   // when the quota resets
```

Usage counts against your organization's quota, from `windowStart` to `windowEnd`: the same number a lookup is gated on. `hardLimit` is where answers stop (on the free plan, the quota); `nil` means never, the normal state of a paid plan with no overage cap, which is not the same as zero.

### Batch lookup

Look up many addresses at once. Bogons and cached answers are handled locally, and everything else goes to the batch endpoint in chunks of up to 1000 addresses, in parallel. The batch endpoint needs a paid plan:

```swift
let results = try await client.lookupBatch(["146.70.116.130", "8.8.8.8", "1.1.1.1"])

for (ip, outcome) in results {
    switch outcome {
    case .success(let result):
        print("\(ip): \(result.asn.name)")
    case .failure(let error):
        print("\(ip): \(error)")
    }
}
```

Results are keyed by address, in the order you first listed each one, so duplicates in your list collapse into a single entry and one address failing never loses the rest: it carries its error as its value, with the status the API would have given that address on its own. An address the API refused with a `429`, or whose chunk it refused, fails the same way: its value is the `quotaExceeded` error, and so is an address answered with `capReached` true (none does today), with the answer in `error.result`. `results.values` leaves either out. `results["8.8.8.8"]` gets one back on its own, and `results.keys` is the order you passed in.

How many chunks are in flight at once, how many times a failed chunk is retried, and how long each attempt at a chunk may take, are configurable per call:

```swift
let results = try await client.lookupBatch(manyIps, options: .init(concurrency: 4, retries: 4, timeout: .seconds(10)))
```

### Caching

Answers are cached by default, so repeat lookups of the same address are free:

```swift
let client = InternetDataClient(apiKey: key)

let result = try await client.lookup("146.70.116.130")
print(result.asn.name)    // M247 Europe SRL, API request

let result2 = try await client.lookup("146.70.116.130")
print(result2.asn.name)   // M247 Europe SRL, no API request, result was cached
```

You can change the default cache variables (max size, TTL, etc) on initialization, or even disable it:

```swift
let client = InternetDataClient(options: .init(apiKey: key, cache: .init(maxEntries: 50_000, ttl: .seconds(6 * 3600))))
let clientNoCache = InternetDataClient(options: .init(apiKey: key, cache: nil))
```

An answer with `capReached` true (none does today) is cached for a minute at most, and each hit throws `quotaExceeded` again: a busy address costs one request a minute, never one per call.

### Private and reserved addresses

Private, loopback, link-local, documentation and multicast addresses (and their IPv6 equivalents, including the 6to4 and Teredo ranges) are reserved space no database says anything about. The library answers them locally, so they cost no request and no quota. An IPv6 address is judged without its zone, so a link-local peer such as `fe80::1%eth0` is one of them:

```swift
let result = try await client.lookup("192.168.1.1")
result.isBogon   // true
result.isVpn     // Optional(false)
```

The check is available on the client, which is handy when your inputs are addresses anyway:

```swift
client.isBogon("10.0.0.1")   // true
client.isBogon("8.8.8.8")    // false
```

It is also a free function, if you want it without a client:

```swift
import InternetData

isBogon("10.0.0.1")   // true
```

### Errors

Failures throw an `InternetDataError` carrying a `kind`, the API's own message, and an `isRetryable` flag:

```swift
do {
    _ = try await client.lookup("146.70.116.130")
} catch let error as InternetDataError {
    print(error.kind, error.message, error.isRetryable)
}
```

`kind` is one of `badRequest`, `unauthorized`, `forbidden`, `rateLimited`, `quotaExceeded`, `serverError` or `network`. A database call's `message` is the API's `rc`, such as `NOT_LICENSED`.

Note that `rateLimited` and `quotaExceeded` both arrive as HTTP 429 and are not the same thing. A rate limit carries `Retry-After`, so retrying later works; a spent quota is a 429 without it, which is `quotaExceeded`. The library retries rate limits for you, waiting as long as the API asks, but never `quotaExceeded`. An answer with `capReached` true (none does today) throws `quotaExceeded` too, with the answer as `error.result` ([above](#when-your-quota-is-spent)).

Each attempt is abandoned after 30 seconds by default (`timeout` on the options), which fails as a retryable `network` error. A download is timed only until object storage starts answering, so a large file is never cut off. One call can set its own, longer or shorter - `lookup`, `myIP`, `lookupASN`, `lookupDomain`, `myEntitlement`, a batch, every `oauth` method, and every `client.database` call but the transfers:

```swift
let result = try await client.lookup("146.70.116.130", timeout: .seconds(5))
let databases = try await client.database.list(timeout: .seconds(5))
```

`lookup`, `myIP`, `lookupASN`, `lookupDomain`, `myEntitlement` and a batch take `retries` for that call alone the same way, and one below zero is refused as `badRequest` before any request.

### Database downloads

Every database published today needs an API key carrying the `db.download` scope. The Open databases are licensed to every organization from the start and are free under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), and `list()` marks them `open`. The rest are licensed by contract, one family at a time: if your organization doesn't have a license yet, [request an evaluation](https://internetdata.io/contact?purpose=evaluation&subject=Evaluation+license&utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift).

```swift
let client = InternetDataClient(apiKey: ProcessInfo.processInfo.environment["INTERNETDATA_API_KEY"]!)

for database in try await client.database.list() {
    print(database.base, database.standing, database.versions.map(\.id))
    // vpn_ip  licensed  ["vpn_ip_v1"]
}
```

The database calls live under `client.database`, where the sibling VPNDetection client spells the same seven the same way, so a codebase holding both does not have to remember which one is flat.

A license is held against a FAMILY (`vpn_ip`), while a download names a VERSION (`vpn_ip_v1`), so the IDs everything below takes come from `versions`. Old versions are frozen rather than migrated, so both stay downloadable.

`list`, `metadata`, `checksums`, `downloads` and `downloadURL` each take a `timeout` of their own. The transfers deliberately take none, so there is nothing to pass and a call that tries does not compile rather than accepting the option and quietly doing nothing with it: a database runs to gigabytes and minutes, so any bound that suits a JSON call would abandon a healthy download. `downloadURL` does take one, because minting the link is an ordinary API request - it bounds that request, not whatever you do with the link afterwards.

### What is inside a database

`metadata` carries the build date, the row count, the columns and the size of every format, without downloading anything. Poll it to decide whether today's build is worth fetching, and read `size` to budget the transfer:

```swift
let metadata = try await client.database.metadata(id: "vpn_ip_v1")

print(metadata.updated)              // "2026-09-04"
print(metadata.entries)              // 3_214_887
print(metadata.size["mmdb"])         // Optional(48_213_504)
print(metadata.schema["csvgz"]?.map(\.name) ?? [])
print(metadata.sample["csvgz"]?.first ?? [:])
```

Not every database is built in every format: the `_provider` catalogs are keyed by provider ID rather than by IP range, so asking them for an MMDB is a `badRequest` rather than a gap. `DatabaseVersion.formats` says which exist.

### Downloading

`download` streams straight to disk, so nothing bigger than a single chunk is ever held in memory whatever the file weighs. It writes a neighbouring `.part` file and renames it over the destination in one step on success, so a transfer that dies half way leaves nothing that reads as a whole database, and a file already there stays until the new one takes its place:

```swift
let written = try await client.database.download(
    "vpn_ip_v1", format: .mmdb,
    to: URL(fileURLWithPath: "vpn_ip_v1.mmdb"),
)
print("\(written) bytes")
```

Hand it a closure instead when the bytes are going somewhere other than a file: a parser, an archive, another socket. The closure is awaited, so a slow sink slows the transfer rather than queueing behind it:

```swift
try await client.database.download("vpn_ip_v1", format: .csvgz) { chunk in
    try await gunzip.write(chunk)
}
```

`downloadBytes` hands the whole file back at once. It holds all of it in memory, and the catalog spans seven orders of magnitude, so reach for it at the small end and use `download` for anything you have not measured:

```swift
let bytes = try await client.database.downloadBytes("bogon_asn_v1", format: .csvgz)
```

### Download links you can hand out

The API answers a download with a `302` to a time-limited link that carries its own signature, so `downloadURL` gives you something you can pass to a job runner, a CDN or a shell script that holds no API key at all:

```swift
let url = try await client.database.downloadURL(id: "vpn_ip_v1", format: .mmdb)
```

The link only has to be valid when a transfer starts, so one already running isn't cut off when it lapses.

### Downloading a named build

Each download call fetches the build that is live unless you name one. A `database.updated` webhook names the build it announces and carries its `sha256`, so a receiver that downloads after the next publish asks for that build to get the file the hash is of:

```swift
try await client.database.download("vpn_ip_v1", format: .mmdb, build: build, to: destination)
```

`downloadURL` and `downloadBytes` take `build:` the same way. A build is kept 7 days. Past that the call throws `badRequest` with the message `BUILD_GONE`, and downloading without a build fetches the live one.

### Verifying a download

`checksums` returns the whole published digest set for one file rather than a single algorithm:

```swift
let checksums = try await client.database.checksums(id: "vpn_ip_v1", format: .mmdb)
print(checksums.sha256)
```

### Recent download attempts

`downloads` lists what your organization has fetched, newest first. Refusals are listed too, because a denial is what answers "it stopped working" and its absence answers nothing:

```swift
for attempt in try await client.database.downloads(limit: 20) {
    print(attempt.created, attempt.datasetId, attempt.outcome, attempt.bytes ?? 0)
}
```

### What `list` shows you

Nothing here is cached, deliberately, and you should not cache it either: a listing belongs to the key that fetched it, and reusing one across keys will show an organization a catalog that is not its own.

### Sign in with OAuth (device flow)

A program running on the person's own machine can let them sign in with a browser and pick one of their API keys, instead of asking them to paste it:

```swift
let client = InternetDataClient()

let device = try await client.oauth.deviceAuthorization(
    clientID: "your-client-id", scope: "account.read apikeys.read apikeys.reveal",
)
print("Open \(device.verificationURI) and enter \(device.userCode)")

let token = try await client.oauth.pollDeviceToken(device, clientID: "your-client-id")
guard let apikey = token.apikey else {
    fatalError("no API key came back: none was picked, or it can't be shown again")
}
let keyed = InternetDataClient(apiKey: apikey)
```

A denied sign-in throws `OauthError.accessDenied` and a code that ran out `OauthError.expiredToken`. `client.oauth.revoke(refreshToken, clientID: "your-client-id")` signs the machine out again. Only a client we registered, such as our CLI, can use the device flow: an app of your own signs people in with the authorization code flow below.

### Sign in with OAuth (authorization code)

An app that can take a browser redirect signs the person in there instead, with a PKCE pair made for that one sign-in:

```swift
let client = InternetDataClient()
let redirectURI = "http://127.0.0.1:8765/callback"
let pkce = client.oauth.createPkce()

let url = try client.oauth.authorizationURL(
    clientID: "your-client-id", redirectURI: redirectURI, codeChallenge: pkce.challenge,
    scope: "apikeys.use", state: "your-state",
)
// Open url in the browser. Its redirect to redirectURI carries code and state.
let token = try await client.oauth.exchangeAuthorizationCode(
    code, clientID: "your-client-id", codeVerifier: pkce.verifier, redirectURI: redirectURI,
)
```

Check that `state` came back as you sent it before you exchange `code`, which works once. The client ID can also be the https URL of a client metadata document your app serves, and such an app is never handed a key, so `token.apikey` stays `nil`.

### Register a client

An app with no client ID, and no client metadata document to use as one, registers itself, then signs in with the `clientID` it gets back as the client ID for `authorizationURL` and `exchangeAuthorizationCode`:

```swift
let client = InternetDataClient()
let registration = try await client.oauth.register(
    redirectURIs: ["http://127.0.0.1:8765/callback"], clientName: "Your App")
```

Each redirect URI must be https on a public host name, or http on a loopback address, which then matches any port. Nothing is kept until a person approves the client, so an app with no client ID saved can register again.

### Absent is not false

A free key's answers are the basics, which leave out `isVpn`, the proxy, hosting, CDN, bot, carrier, satellite, SSH, SMTP, web, DNS resolver, BitTorrent and place flags and the detail behind them, the company and the abuse contact, the Whois records and the paid members inside `location` and `asn`, such as `location.city` and `asn.type`; every answer carries `capReached`, which is always false and stays for the clients that read it ([above](#when-your-quota-is-spent)). Every member an answer can leave out is `Optional`, where `nil` means "not in this answer" rather than "checked, and no". Since 4.0.0 that includes the eight flags `isBot`, `isCarrier`, `isSatellite`, `isSsh`, `isSmtp`, `isWeb`, `isDnsResolver` and `isBittorrent`, `asn.type`, `company` and `abuse`, which read `false`, `""` and an empty object through 3.5.0. One the answer carries reads as served, and a `null` where the API allows none is still an answer the call cannot read.

```swift
result.isHosting ?? false   // when you only want the flag
result.isHosting == nil     // in the basics: not in this answer
result.location.city == nil // the same, inside a shared object
result.company == nil       // no company in the answer, as in the basics
result.capReached == false  // on every answer; a true one throws
```

### A value the API adds

A plan's tier, a database's standing and license type, a format, a download's outcome and a user agent's verdict are each a struct with a constant per value this release knows. From 3.0.0, a value the API adds later reads as itself rather than failing the call, so compare with `==` and keep a `default:` in a `switch`:

```swift
if database.standing == .licensed { /* download it */ }
database.standing.rawValue  // "licensed", as the API spells it
database.standing.isKnown   // false for a value added after this release
Database.Standing.known     // every value this release knows
```

A format you pass in must be one of `DatabaseFormat.known`; any other is a `badRequest` before a request is made.

### Supplying your own transport

By default the library talks to the API over [AsyncHTTPClient](https://github.com/swift-server/async-http-client), configured to refuse redirects. Anything conforming to `ClientTransport` can take its place. To use `URLSession` on an Apple platform, add [swift-openapi-urlsession](https://github.com/apple/swift-openapi-urlsession) to your own package and hand its transport in:

```swift
import OpenAPIURLSession

let client = InternetDataClient(options: .init(apiKey: key, transport: URLSessionTransport()))
```

One thing to know if you do: the download endpoint answers `302`, and the library follows that redirect itself as a second request rather than letting the transport do it. That is what keeps your API key off object storage, and it is what stops a whole database being read into memory before the library ever sees the link. Configure yours not to follow redirects. The library refuses such a response rather than reading it, but the transfer has already started by then.

Every request, object storage's included, names the library in its `User-Agent` (`internetdata-swift/<version>`), set before it reaches your transport, so a transport that wraps another can put its own name first.

## Other Libraries

There are official InternetData client libraries available for many languages including PHP, Python, Go, Java, and Ruby. See our GitHub at https://github.com/internetdata for more.

## About InternetData

Geolocation, anonymity, ownership, network, service and domain data for any IP address, AS or domain, by API or as databases you download.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.internetdata.io/internetdata-public/brand/logo-dark.svg"><img src="https://s3.internetdata.io/internetdata-public/brand/logo.svg" alt="InternetData" height="40"/></picture>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift)

## License

This project is licensed under the [MIT License](LICENSE).
