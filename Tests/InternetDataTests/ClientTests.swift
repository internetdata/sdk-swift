import AsyncHTTPClient
import Foundation
import HTTPTypes
import OpenAPIAsyncHTTPClient
import OpenAPIRuntime
import Testing

@testable import InternetData

/// The Swift API surface, as distinct from the shared conformance corpus.
@Suite("Client")
struct ClientTests {
    @Test("the api key is presented as a bearer token on every call")
    func apiKeyIsPresented() async throws {
        let stub = StubTransport([
            StubTransport.listPath: .json(["databases": []]),
            StubTransport.downloadsPath: .json(["downloads": []]),
        ])
        let client = client(stub, apiKey: "sk-test")

        _ = try await client.database.list()
        _ = try await client.database.downloads()

        // Bearer is the only scheme v2 accepts; v1's `?apikey=` put the key in a
        // query string, where it lands in every access log on the way.
        await #expect(stub.authorizations == ["Bearer sk-test", "Bearer sk-test"])
    }

    // Every database endpoint is licensed, so a keyless client gets a 401 from
    // each. It still has to BUILD and to send no credential at all: an empty key
    // is what an unset `${{ secrets.X }}` interpolates to, and `Bearer ` with
    // nothing behind it is a worse answer than no header.
    @Test("a keyless client builds and sends no authorization header")
    func keylessClientSendsNoAuthorization() async throws {
        for apiKey in [nil, ""] as [String?] {
            let stub = StubTransport([StubTransport.listPath: .json(["databases": []])])

            _ = try await InternetDataClient(options: .init(apiKey: apiKey, transport: stub))
                .database.list()

            await #expect(stub.authorizations == [nil], "apiKey \(String(describing: apiKey))")
        }
    }

    // A key of blanks alone is no key, and the blanks around a key, a file's
    // newline among them, are no part of it.
    @Test("a blank key sends no authorization, and a key is sent trimmed")
    func blankKeySendsNoAuthorization() async throws {
        for apiKey in ["   ", "\t", " \r\n "] {
            let stub = StubTransport([StubTransport.listPath: .json(["databases": []])])
            _ = try await client(stub, apiKey: apiKey).database.list()
            await #expect(stub.authorizations == [nil], "apiKey \(apiKey.debugDescription)")
        }
        let stub = StubTransport([StubTransport.listPath: .json(["databases": []])])
        _ = try await client(stub, apiKey: " sk-test\r\n").database.list()
        await #expect(stub.authorizations == ["Bearer sk-test"])
    }

    // HTTPTypes turned a control character into a space, so `k\u{01}ey` went out
    // as `Bearer k ey`, another key altogether.
    @Test("a key holding a control character is refused before anything is sent")
    func controlCharacterKeyIsRefused() async throws {
        for apiKey in ["sk\u{01}test", "sk-test\u{7F}", "sk\ttest", "sk-test\r\nX-Injected: 1"] {
            let stub = StubTransport([StubTransport.listPath: .json(["databases": []])])
            let failure = await #expect(throws: InternetDataError.self) {
                try await client(stub, apiKey: apiKey, retries: 2).database.list()
            }
            #expect(try #require(failure).kind == .badRequest, "apiKey \(apiKey.debugDescription)")
            await #expect(stub.callCount == 0, "apiKey \(apiKey.debugDescription)")
        }
    }

    // A proxy's page, a cut-off or empty body, or an answer without the member
    // it requires is the server's fault: it came back `network` with no status.
    @Test("a 2xx the call cannot read is a retried server error carrying its status")
    func unreadableAnswerIsRetriedServerError() async throws {
        let bodies = ["<html>gateway</html>", "{\"databases\":", "", "null", "[]", "{}", "{\"databases\":{}}"]
        for body in bodies {
            let stub = StubTransport([StubTransport.listPath: .init(body: Data(body.utf8))])
            let failure = await #expect(throws: InternetDataError.self) {
                try await client(stub, retries: 2).database.list()
            }
            #expect(try #require(failure).kind == .serverError, "body \(body.debugDescription)")
            #expect(try #require(failure).status == 200, "body \(body.debugDescription)")
            await #expect(stub.callCount == 3, "body \(body.debugDescription)")
        }
    }

    @Test("an empty result code gives way to the status")
    func emptyResultCodeGivesWay() async throws {
        let stub = StubTransport([StubTransport.listPath: .json(["rc": ""], status: 403)])
        let failure = await #expect(throws: InternetDataError.self) {
            try await client(stub).database.list()
        }
        #expect(try #require(failure).message == "request failed with status 403")
    }

    // Digits, or one of RFC 9110's three date forms in GMT. `Int` took a sign, and
    // `DateFormatter` read one form only, in any zone it could name.
    @Test("a Retry-After is digits or an HTTP date in GMT, and nothing else")
    func retryAfterIsDigitsOrAnHttpDate() throws {
        let at = Date().addingTimeInterval(60)
        func format(_ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = pattern
            return formatter.string(from: at)
        }
        let imf = format("EEE, dd MMM yyyy HH:mm:ss")
        for value in ["0", "120", " 7 ", "\(imf) GMT", format("EEEE, dd-MMM-yy HH:mm:ss 'GMT'"),
                      format("EEE MMM d HH:mm:ss yyyy").replacingOccurrences(of: #"^(\w{3} \w{3}) (\d) "#,
                                                                              with: "$1  $2 ", options: .regularExpression)] {
            #expect(parseRetryAfter(value) != nil, "\(value.debugDescription) is a wait")
        }
        let next = Calendar(identifier: .gregorian).component(.year, from: at) + 1
        for value in ["\(imf) +0000", "\(imf) +0500", "\(imf) PST", "\(imf) gmt", "Xyz, 01 Jan \(next) 08:49:37 GMT",
                      "Tue, 31 Nov \(next) 08:49:37 GMT", "Fri, 01 Jan \(next) 25:00:00 GMT", "2026-10-11T06:00:00Z",
                      "1.5", "+1", "-1", "0x10", "1_0", "1e3", "tomorrow", ""] {
            #expect(parseRetryAfter(value) == nil, "\(value.debugDescription) is no wait")
        }
        let wait = try #require(parseRetryAfter("\(imf) GMT"))
        #expect(wait >= .seconds(55) && wait <= .seconds(61))
        #expect(parseRetryAfter("Sun, 06 Nov 1994 08:49:37 GMT") == .zero)
    }

    @Test("retries are configurable, and a client error still is not retried")
    func retriesAreConfigurable() async throws {
        let failing = StubTransport([
            StubTransport.metadataPath: .json(["rc": "UNAVAILABLE"], status: 503)
        ])
        await #expect(throws: InternetDataError.self) {
            try await client(failing, retries: 2).database.metadata(id: "bogon_ip_v1")
        }
        await #expect(failing.callCount == 3, "one attempt plus two retries")

        let refusing = StubTransport([
            StubTransport.metadataPath: .json(["rc": "UNKNOWN_DATASET"], status: 404)
        ])
        let failure = await #expect(throws: InternetDataError.self) {
            try await client(refusing, retries: 3).database.metadata(id: "nope_v1")
        }
        #expect(try #require(failure).kind == .badRequest)
        #expect(try #require(failure).isRetryable == false)
        #expect(try #require(failure).message == "UNKNOWN_DATASET", "the `rc` went unread")
        await #expect(refusing.callCount == 1)
    }

    @Test("a spent quota is never retried")
    func spentQuotaIsNeverRetried() async throws {
        let stub = StubTransport([
            StubTransport.listPath: .json(["rc": "QUOTA_EXCEEDED"], status: 429)
        ])

        let failure = await #expect(throws: InternetDataError.self) {
            try await client(stub, retries: 5).database.list()
        }
        #expect(try #require(failure).kind == .quotaExceeded)
        await #expect(stub.callCount == 1)
    }

    @Test("a rate limit is retried after the server-supplied wait")
    func rateLimitWaitsForRetryAfter() async throws {
        var route = StubTransport.Route.json(["rc": "RATE_LIMITED"], status: 429)
        route.headers = ["Retry-After": "1"]
        let stub = StubTransport([StubTransport.listPath: route])

        let started = ContinuousClock.now
        await #expect(throws: InternetDataError.self) {
            try await client(stub, retries: 1).database.list()
        }
        await #expect(stub.callCount == 2)
        // The header, not the backoff schedule, decides the wait.
        #expect(ContinuousClock.now - started >= .seconds(1))
    }

    // `Retry-After` is the server's number, and `Task.sleep` traps on one near the
    // top of `Int64` seconds: `9223372036854775807` crashes the caller's process,
    // and `4611686018427387904` would sleep for ~146 billion years. Through 2.5.2
    // `2147484` held the call 24.8 days and a year-9999 date for good. Past
    // 2^31 - 1 ms it is waited out on the client's own backoff, and the 429 is
    // still a throttle.
    @Test(
        "a Retry-After past 2^31 - 1 ms is waited out on the backoff", .timeLimit(.minutes(1)),
        arguments: [
            "9223372036854775807", "4611686018427387904", "4611686018427387903", "2147484",
            "Fri, 31 Dec 9999 23:59:59 GMT",
        ],
    )
    func aRetryAfterTooLongToCountIsWaitedOutOnTheBackoff(_ header: String) async throws {
        var route = StubTransport.Route.json(["rc": "RATE_LIMITED"], status: 429)
        route.headers = ["Retry-After": header]
        let stub = StubTransport([StubTransport.listPath: route])

        let started = ContinuousClock.now
        let failure = await #expect(throws: InternetDataError.self) {
            try await client(stub, retries: 1).database.list()
        }
        #expect(try #require(failure).kind == .rateLimited)
        await #expect(stub.callCount == 2)
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test("cancelling a call propagates rather than becoming a network failure")
    func cancellingACallPropagates() async throws {
        let stub = StubTransport(
            [StubTransport.listPath: .json(["databases": []])], delay: .seconds(5),
        )
        // Retries OFF on purpose: with them on the backoff sleep is itself
        // cancelled and the error escapes that way, so only a zero-retry client
        // reaches the code that decides what a cancellation looks like.
        let client = client(stub, retries: 0)

        let call = Task { try await client.database.list() }
        try await Task.sleep(for: .milliseconds(100))
        call.cancel()

        await #expect(throws: CancellationError.self) { try await call.value }
    }

    // The license is held against the FAMILY, and the IDs a download takes hang
    // off `versions`. A listing that stopped at the family would leave a caller
    // with nothing to pass to `download`.
    @Test("the catalog carries each family's versions, standing and licence term")
    func listCarriesVersionsAndTerm() async throws {
        let stub = StubTransport([
            StubTransport.listPath: .json([
                "databases": [
                    [
                        "base": "bogon_ip",
                        "name": "Bogon IP",
                        "summary": "Reserved, private or otherwise non-routable IP ranges.",
                        "standing": "licensed",
                        "open": false,
                        "license_type": "standard",
                        "starts": "2026-09-04T18:04:26.431Z",
                        "expires": NSNull(),
                        "versions": [[
                            "id": "bogon_ip_v1",
                            "version": 1,
                            "summary": "v1",
                            "formats": ["csvgz", "mmdb"],
                        ]],
                    ],
                    [
                        "base": "vpn_ip",
                        "name": "VPN IP",
                        "summary": "VPN exit addresses.",
                        "standing": "unlicensed",
                        "open": true,
                        "license_type": NSNull(),
                        "starts": NSNull(),
                        "expires": NSNull(),
                        "versions": [[
                            "id": "vpn_ip_v1", "version": 1, "summary": "v1", "formats": ["csvgz"],
                        ]],
                    ],
                ]
            ])
        ])

        let databases = try await client(stub).database.list()

        #expect(databases.count == 2)
        #expect(databases[0].base == "bogon_ip")
        #expect(databases[0].name == "Bogon IP")
        #expect(databases[0].standing == .licensed)
        #expect(databases[0].licenseType == .standard)
        #expect(databases[0].starts != nil)
        #expect(databases[0].expires == nil, "a license with no end date has no expiry")
        let version = try #require(databases[0].versions.first)
        #expect(version.id == "bogon_ip_v1")
        #expect(version.version == 1)
        #expect(version.formats == [.csvgz, .mmdb])

        // No license is a null on the wire, not an "unlicensed" license_type.
        #expect(databases[1].standing == .unlicensed)
        // An Open family's standing stays as served, never derived from `open`.
        #expect(databases.map(\.open) == [false, true])
        #expect(databases[1].licenseType == nil)
        #expect(databases[1].starts == nil)
    }

    // The runtime's stock transcoders each reject what the other accepts, and
    // this API serves the fractional form, so a strict client decodes the whole
    // listing as a corrupt-date failure. No fixture written from the spec can
    // catch it: `format: date-time` says nothing about fractional seconds.
    @Test("a licence date decodes with or without fractional seconds")
    func licenceDatesDecodeEitherWay() async throws {
        let stub = StubTransport([
            StubTransport.listPath: .json([
                "databases": [
                    family("bogon_ip", starts: "2026-09-04T18:04:26.431Z"),
                    family("bogon_asn", starts: "2026-09-04T18:04:26Z"),
                ]
            ])
        ])

        let databases = try await client(stub).database.list()

        #expect(databases.count == 2)
        for database in databases {
            #expect(database.starts != nil, "\(database.base) lost its start date")
        }
        #expect(databases[0].starts == databases[1].starts?.addingTimeInterval(0.431))
    }

    @Test("a download attempt decodes every field, including a fractional timestamp")
    func downloadsCarryTheWholeAttempt() async throws {
        let stub = StubTransport([
            StubTransport.downloadsPath: .json([
                "downloads": [[
                    "dataset_id": "bogon_asn_v1",
                    "format": "csvgz",
                    "outcome": "ok",
                    "sample": true,
                    "open": true,
                    "bytes": 264,
                    "http_status": 302,
                    "apikey_id": "86be2651-2c75-4180-8287-25c72a758a72",
                    "client_ip": "203.0.113.7",
                    "user_agent": "InternetData Swift",
                    "created": "2026-09-05T00:24:59.666Z",
                ]]
            ])
        ])

        let downloads = try await client(stub).database.downloads(limit: 3)

        let attempt = try #require(downloads.first)
        #expect(attempt.datasetId == "bogon_asn_v1")
        #expect(attempt.format == "csvgz")
        #expect(attempt.outcome == .ok)
        #expect(attempt.sample)
        #expect(attempt.open)
        #expect(attempt.bytes == 264)
        #expect(attempt.httpStatus == 302)
        #expect(attempt.apikeyId == "86be2651-2c75-4180-8287-25c72a758a72")
        #expect(attempt.clientIp == "203.0.113.7")
        #expect(attempt.userAgent == "InternetData Swift")
        #expect(attempt.created.timeIntervalSince1970 > 0)
        // Refusals are listed too, so `bytes` and `http_status` are nullable.
        #expect(Download.Outcome.known.contains(.denied))
    }

    @Test("the checksum endpoint answers the whole digest set")
    func checksumsReturnsEveryDigest() async throws {
        let stub = StubTransport([
            StubTransport.checksumPath: .json([
                "id": "bogon_asn_v1",
                "format": "csvgz",
                "checksums": [
                    "md5": "3d01a178473cc6e6f37275a2232db2e5",
                    "sha1": "ca849c17169355c0f8ffb7793651defa694a694d",
                    "sha256": "7708b4474d4955fa4c3f788cf216aeeed1a4f4b9e592fe35a2e4b9ab095e0f40",
                    "sha512": "8a868b4437c68e4f59b589133e888c307a256632b03b8c5aac48d6af2d24ec04",
                ],
            ])
        ])

        let checksums = try await client(stub).database.checksums(id: "bogon_asn_v1", format: .csvgz)

        // Nested under `checksums`, not at the top level, and all four come back.
        #expect(checksums.md5 == "3d01a178473cc6e6f37275a2232db2e5")
        #expect(checksums.sha1 == "ca849c17169355c0f8ffb7793651defa694a694d")
        #expect(
            checksums.sha256 == "7708b4474d4955fa4c3f788cf216aeeed1a4f4b9e592fe35a2e4b9ab095e0f40",
        )
        #expect(checksums.sha512 == "8a868b4437c68e4f59b589133e888c307a256632b03b8c5aac48d6af2d24ec04")
    }

    @Test("metadata unwraps schema, sample and size")
    func metadataUnwrapsItsNestedMaps() async throws {
        let stub = StubTransport([
            StubTransport.metadataPath: .json([
                "id": "bogon_ip_v1",
                "update_freq": "daily",
                "updated": "2026-09-04",
                "entries": 44,
                "schema": [
                    "csvgz": [["name": "start_ip", "type": "ipaddress", "description": "Start IP."]]
                ],
                "sample": [
                    "csvgz": [["start_ip": "::", "end_ip": "::ffff:ffff", "rows": 3, "ok": true]]
                ],
                "size": ["csvgz": 760, "mmdb": 3524],
            ])
        ])

        let metadata = try await client(stub).database.metadata(id: "bogon_ip_v1")

        #expect(metadata.id == "bogon_ip_v1")
        #expect(metadata.updateFreq == "daily")
        // A calendar date, left as the string the API published.
        #expect(metadata.updated == "2026-09-04")
        #expect(metadata.entries == 44)
        #expect(metadata.schema["csvgz"]?.first?.name == "start_ip")
        #expect(metadata.schema["csvgz"]?.first?.type == "ipaddress")
        #expect(metadata.schema["csvgz"]?.first?.description == "Start IP.")
        #expect(metadata.sample["csvgz"]?.first?["start_ip"] == .string("::"))
        #expect(metadata.sample["csvgz"]?.first?["rows"]?.intValue == 3)
        #expect(metadata.sample["csvgz"]?.first?["ok"] == .bool(true))
        #expect(metadata.size["csvgz"] == 760)
        #expect(metadata.size["mmdb"] == 3524)
    }

    // Byte counts are Int64 rather than Int because published files pass 5 GiB
    // and `Int` is 32 bits on watchOS's arm64_32.
    @Test("a size past Int32 survives the mapping")
    func aMultiGigabyteSizeIsNotTruncated() async throws {
        let huge: Int64 = 5_733_061_000
        let stub = StubTransport([
            StubTransport.metadataPath: .json([
                "id": "resproxy_ip_90d_v1",
                "updated": "2026-09-04",
                "entries": 4_000_000_000,
                "schema": ["csvgz": []],
                "size": ["csvgz": huge],
            ])
        ])

        let metadata = try await client(stub).database.metadata(id: "resproxy_ip_90d_v1")

        #expect(metadata.size["csvgz"] == huge)
        #expect(metadata.entries == 4_000_000_000)
    }

    // Linux's ISO 8601 transcoders read 30 February as 2 March, `24:00` as the
    // next day, `+0500` and `UTC` as zones and `+24:00` as two hours.
    @Test("a date-time is RFC 3339 and nothing else")
    func aDateTimeIsRfc3339Alone() throws {
        func at(_ text: String) -> Double? { RFC3339.dateTime(text)?.timeIntervalSince1970 }
        #expect(at("2026-10-05T07:49:45Z") == 1_791_186_585)
        #expect(at("2026-10-05t07:49:45z") == 1_791_186_585)
        #expect(at("2026-10-05T07:49:45-00:00") == 1_791_186_585)
        #expect(at("2026-10-05T07:49:45+05:00") == 1_791_168_585)
        #expect(at("2026-10-05T07:49:45-03:30") == 1_791_199_185)
        #expect(at("2024-02-29T00:00:00Z") == 1_709_164_800)
        #expect(at("0000-01-01T00:00:00Z") == -62_167_219_200)
        #expect(abs(try #require(at("2026-10-05T07:49:45.118Z")) - 1_791_186_585.118) < 1e-6)
        #expect(abs(try #require(at("2026-10-05T07:49:45.123456789+01:00")) - 1_791_182_985.123_456_789) < 1e-6)
        for value in [
            "", "x", "tomorrow", "monday", "1700000000", "1.5", "2026-10-05", "2026-10-05T07:49:45",
            "2026-02-30T00:00:00Z", "2026-11-31T00:00:00Z", "2025-02-29T00:00:00Z", "2026-13-05T07:49:45Z",
            "2026-00-05T07:49:45Z", "2026-10-00T07:49:45Z", "2026-10-05T24:00:00Z", "2026-10-05T07:60:00Z",
            "2026-12-31T23:59:60Z", "2026-10-5T07:49:45Z", " 2026-10-05T07:49:45Z", "2026-10-05T07:49:45Z ",
            "2026-10-05 07:49:45Z", "2026-10-05T07:49Z", "2026-10-05T07:49:45.Z", "2026-10-05T07:49:45,5Z",
            "2026-10-05T07:49:45+0500", "2026-10-05T07:49:45+05", "2026-10-05T07:49:45+24:00",
            "2026-10-05T07:49:45+05:60", "2026-10-05T07:49:45+05:00:30", "2026-10-05T07:49:45UTC",
            "2026-10-05T07:49:45 PST", "2026-10-05T07:49:45ZZ", "2026-10-05T07:49:45+05:00Z",
            "2026-W41-1T07:49:45Z", "2026-278T07:49:45Z", "20261005T074945Z", "+20261-10-05T07:49:45Z",
            "\u{FF12}026-10-05T07:49:45Z",
        ] {
            #expect(at(value) == nil, "\(value.debugDescription) is no date-time")
        }
    }

    @Test("a full-date is YYYY-MM-DD on a day that exists")
    func aFullDateIsADayThatExists() {
        for value in ["2026-10-05", "2024-02-29", "0000-01-01"] {
            #expect(RFC3339.isFullDate(value), "\(value.debugDescription) is a date")
        }
        for value in [
            "", "x", "tomorrow", "2026-02-30", "2025-02-29", "2026-13-05", "2026-00-05", "2026-10-00",
            "2026-10-5", "2026-10-05T00:00:00Z", "20261005", "2026-W41-1", "2026-278", " 2026-10-05",
            "2026-10-05 ", "+2026-10-05", "20261-10-05",
        ] {
            #expect(!RFC3339.isFullDate(value), "\(value.debugDescription) is no date")
        }
    }

    // Each was handed back as an answer: a date as the platform guessed it,
    // `updated` as served, and `""` as no license at all.
    @Test("a date or a license type the spec does not allow is a retried server error")
    func aValueTheSpecDoesNotAllowIsRetried() async throws {
        var download: [String: Any] = [
            "dataset_id": "bogon_asn_v1", "format": "csvgz", "outcome": "ok", "sample": false, "open": false,
            "bytes": 264, "http_status": 302, "apikey_id": NSNull(), "client_ip": NSNull(), "user_agent": NSNull(),
        ]
        var unlicensed = family("bogon_ip", starts: "2026-09-04T18:04:26.431Z")
        unlicensed["license_type"] = ""
        var routes: [(String, [String: Any])] = [(StubTransport.listPath, ["databases": [unlicensed]])]
        for value in ["2026-02-30T00:00:00Z", "2026-10-05T24:00:00Z", "2026-10-05T07:49:45+0500", " 2026-10-05T07:49:45Z"] {
            routes.append((StubTransport.listPath, ["databases": [family("bogon_ip", starts: value)]]))
            download["created"] = value
            routes.append((StubTransport.downloadsPath, ["downloads": [download]]))
        }
        for value in ["tomorrow", "2026-02-30", "2026-10-5", "2026-10-05T00:00:00Z"] {
            routes.append((
                StubTransport.metadataPath,
                ["id": "bogon_ip_v1", "updated": value, "entries": 44, "schema": ["csvgz": []], "size": ["csvgz": 760]],
            ))
        }
        for (path, body) in routes {
            let stub = StubTransport([path: .json(body)])
            let failure = await #expect(throws: InternetDataError.self) {
                let database = client(stub, retries: 1).database
                switch path {
                case StubTransport.listPath: _ = try await database.list()
                case StubTransport.downloadsPath: _ = try await database.downloads()
                default: _ = try await database.metadata(id: "bogon_ip_v1")
                }
            }
            #expect(try #require(failure).kind == .serverError, "\(path) \(body)")
            #expect(try #require(failure).status == 200, "\(path) \(body)")
            await #expect(stub.callCount == 2, "\(path) \(body)")
        }

        let offset = StubTransport([
            StubTransport.listPath: .json(["databases": [family("bogon_ip", starts: "2026-10-05T07:49:45+05:00")]])
        ])
        let databases = try await client(offset).database.list()
        #expect(databases.first?.starts?.timeIntervalSince1970 == 1_791_168_585)
    }

    @Test("an unusable option is rejected rather than silently clamped")
    func optionsAreValidated() {
        #expect(InternetDataClient.Options(apiKey: "k").retries == 2)
        #expect(InternetDataClient.Options(apiKey: "k").baseURL == InternetDataClient.defaultBaseURL)
        #expect(InternetDataClient.defaultBaseURL.absoluteString == "https://api.internetdata.io")
    }

    // The authorization server is the apex: the API host answers no OAuth path.
    @Test("oauth signs in at the apex, and every other call stays on the base URL, as the corpus says")
    func oauthSignsInAtTheApex() async throws {
        let cases = Corpus.shared.oauth["apex"]?["cases"]?.arrayValue ?? []
        #expect(cases.count >= 12)
        for testCase in cases {
            let base = try #require(testCase["baseUrl"]?.stringValue)
            let apex = try #require(testCase["apex"]?.stringValue)
            let stub = BaseRecorder()
            let client = InternetDataClient(
                options: .init(apiKey: "key", baseURL: URL(string: base)!, retries: 0, transport: stub),
            )

            let url = try client.oauth.authorizationURL(
                clientID: "c", redirectURI: "http://127.0.0.1/cb", codeChallenge: "x",
            )
            _ = try? await client.oauth.metadata()
            _ = try? await client.database.list()
            _ = try? await client.lookup("9.9.9.9")

            #expect(url.absoluteString.hasPrefix(apex + "/oauth/authorize?"), "\(base): \(url)")
            let api = String(base.reversed().drop { $0 == "/" }.reversed())
            #expect(await stub.bases == [apex, api, api], "\(base)")
            #expect(
                await stub.paths.first == "/.well-known/oauth-authorization-server", "\(base)",
            )
        }
    }

    // The transport appends the request path to whatever path the base URL
    // carries, so a trailing slash asks for `//api/v2/...`. The server answers
    // that with a `308` the default transport refuses to follow, so every call
    // fails. Only a real origin shows it: a stub is handed the base URL and the
    // path separately and never joins them.
    @Test("a trailing slash on the base URL is dropped", arguments: ["/", "//", "///"])
    func aTrailingSlashIsDropped(_ suffix: String) async throws {
        let api = try await TestOrigin.start { _ in .listing }
        defer { Task { try? await api.stop() } }

        let client = InternetDataClient(
            options: .init(
                apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)\(suffix)")!,
            ),
        )
        let databases = try await client.database.list()

        #expect(databases.isEmpty)
        #expect(api.receivedPaths == [StubTransport.listPath])
    }
}

/// The download endpoint answers `302` to object storage, and following it would
/// read a database that runs to gigabytes into memory. Both halves are asserted
/// against real local origins, because a stub cannot follow anything.
@Suite("Download redirect")
struct DownloadRedirectTests {
    @Test("the presigned url is returned, and storage is never contacted")
    func redirectIsNotFollowed() async throws {
        let storage = try await TestOrigin.start { _ in .neverEndingGigabyte }
        let location = "http://127.0.0.1:\(storage.port)/bogon_ip_v1.mmdb?signature=abc"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }

        let client = InternetDataClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )
        let url = try await client.database.downloadURL(id: "bogon_ip_v1", format: .mmdb)

        // The link carries its own signature, so it is safe to hand to something
        // holding no API key.
        #expect(url.absoluteString == location)
        #expect(api.receivedPaths.count == 1)
        #expect(
            storage.receivedPaths.isEmpty,
            "the transport followed the redirect and is holding the database",
        )
    }

    // The generated client percent-decodes `Location`, so a signed value holding
    // `%26` came back as a second parameter, `%2B` as a `+` that object storage
    // reads as a space, and `%2F` in the key as a path separator.
    @Test("the link keeps every escape the server sent, through to the transfer")
    func linkKeepsItsEscapes() async throws {
        let storage = try await TestOrigin.start { _ in
            .init(status: .ok, headers: [("Content-Length", "5")], body: Array("hello".utf8))
        }
        let path = "/dl/a%2Fb.csv.gz?sig=a%2Bb%26c%3Dd&cd=attachment%3B%20filename%3D%22x%22&p=100%25"
        let location = "http://127.0.0.1:\(storage.port)\(path)"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }

        let client = InternetDataClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )
        let url = try await client.database.downloadURL(id: "bogon_ip_v1", format: .csvgz, build: "20261105.0t53s5")
        let bytes = try await client.database.downloadBytes("bogon_ip_v1", format: .csvgz)

        #expect(url.absoluteString == location)
        #expect(bytes == Data("hello".utf8))
        #expect(storage.receivedPaths == [path])
    }

    @Test("a redirect with an empty or missing Location is retried, and never a link",
          arguments: [["Location": ""], [:]])
    func noUsableLocationIsAServerError(headers: [String: String]) async throws {
        let stub = StubTransport([StubTransport.downloadPath: .init(status: 302, headers: headers)])
        let client = InternetDataClient(options: .init(apiKey: "key", transport: stub))

        let failure = await #expect(throws: InternetDataError.self) {
            _ = try await client.database.downloadURL(id: "bogon_ip_v1", format: .csvgz)
        }

        #expect(failure?.kind == .serverError)
        #expect(failure?.isRetryable == true)
        #expect(failure?.status == 302)
        await #expect(stub.callCount == 3)
    }

    @Test("a transport that does follow redirects is refused before the body is read")
    func aFollowingTransportIsRefused() async throws {
        let storage = try await TestOrigin.start { _ in .neverEndingGigabyte }
        let location = "http://127.0.0.1:\(storage.port)/bogon_ip_v1.mmdb"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        let follower = HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: .init(redirectConfiguration: .follow(max: 5, allowCycles: false)),
        )
        defer {
            Task { try? await follower.shutdown() }
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }

        let client = InternetDataClient(
            options: .init(
                apiKey: "key",
                baseURL: URL(string: "http://127.0.0.1:\(api.port)")!,
                retries: 0,
                transport: AsyncHTTPClientTransport(configuration: .init(client: follower)),
            ),
        )

        let started = ContinuousClock.now
        let failure = await #expect(throws: InternetDataError.self) {
            try await client.database.downloadURL(id: "bogon_ip_v1", format: .mmdb)
        }
        let elapsed = ContinuousClock.now - started

        #expect(try #require(failure).status == 200)
        // Storage was reached, so the guard is what stopped the transfer rather
        // than the redirect never happening.
        #expect(storage.receivedPaths.count == 1)
        #expect(elapsed < .seconds(5), "the promised gigabyte was being read")
    }

    // Foundation parses any run of digits as a port, and one past 65535 ended the
    // process when the file was asked for.
    @Test(
        "a link to a port that does not exist is a retried server error",
        arguments: ["65536", "99999", "99999999999999999999"],
    )
    func aLinkToNoPortIsRefused(port: String) async throws {
        let api = try await TestOrigin.start { _ in
            .redirect(to: "http://127.0.0.1:\(port)/vpn_ip_v1.mmdb?signature=abc")
        }
        defer { Task { try? await api.stop() } }
        let client = InternetDataClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 1),
        )
        let calls: [() async throws -> Void] = [
            { _ = try await client.database.downloadBytes("vpn_ip_v1", format: .mmdb) },
            { _ = try await client.database.downloadURL(id: "vpn_ip_v1", format: .mmdb) },
        ]

        for (index, call) in calls.enumerated() {
            let failure = await #expect(throws: InternetDataError.self) { try await call() }

            #expect(failure?.kind == .serverError)
            #expect(failure?.status == 302)
            #expect(failure?.isRetryable == true)
            #expect(api.receivedPaths.count == 2 * (index + 1), "each call mints a link twice")
        }
    }

    @Test("a link to the last port there is is handed back")
    func theLastPortIsTaken() async throws {
        let location = "http://127.0.0.1:65535/vpn_ip_v1.mmdb?signature=abc"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer { Task { try? await api.stop() } }
        let client = InternetDataClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )

        let url = try await client.database.downloadURL(id: "vpn_ip_v1", format: .mmdb)

        #expect(url.absoluteString == location)
    }
}

@Suite("Download a named build")
struct DownloadBuildTests {
    @Test("a build goes on the download request, and none without one")
    func aBuildGoesOnTheDownloadRequestAndNoneWithoutOne() async throws {
        let stub = StubTransport([
            StubTransport.downloadPath: .init(
                status: 302, headers: ["Location": "https://s3.example.test/blob?sig=abc"],
            ),
        ])
        let client = InternetDataClient(options: .init(apiKey: "key", transport: stub))
        let named = "20261105.0t53s5"

        _ = try await client.database.downloadURL(id: "bogon_ip_v1", format: .csvgz, build: named)
        _ = try await client.database.downloadURL(
            id: "bogon_ip_v1", format: .csvgz, build: named, timeout: .seconds(5),
        )
        _ = try await client.database.downloadURL(id: "bogon_ip_v1", format: .csvgz, build: "")
        _ = try await client.database.downloadURL(id: "bogon_ip_v1", format: .csvgz, build: nil)
        _ = try await client.database.downloadURL(id: "bogon_ip_v1", format: .csvgz)

        let asked = await stub.targets
        let withBuild = "/api/v2/database/download?id=bogon_ip_v1&format=csvgz&build=\(named)"
        let live = "/api/v2/database/download?id=bogon_ip_v1&format=csvgz"
        #expect(asked == [withBuild, withBuild, live, live, live])
    }

    @Test("a gone build is a bad request, asked once")
    func aGoneBuildIsABadRequestAskedOnce() async throws {
        let stub = StubTransport([
            StubTransport.downloadPath: .json(["rc": "BUILD_GONE"], status: 410),
        ])
        let client = InternetDataClient(options: .init(apiKey: "key", transport: stub))

        let error = await #expect(throws: InternetDataError.self) {
            _ = try await client.database.downloadURL(
                id: "bogon_ip_v1", format: .csvgz, build: "20261029.aaaaaa",
            )
        }
        #expect(error?.kind == .badRequest)
        #expect(error?.isRetryable == false)
        #expect(error?.message == "BUILD_GONE")
        #expect(await stub.callCount == 1)
    }
}

/// The streaming transfer, against real local origins for the same reason: the
/// second request goes to object storage rather than to the API, and what it
/// must NOT carry is a header.
@Suite("Download transfer")
struct DownloadTransferTests {
    struct SinkStopped: Error {}

    static let payload: [UInt8] = Array("a small database, gzipped in real life".utf8)

    @Test("a download lands intact, and the key never reaches object storage")
    func downloadWritesTheFileAndWithholdsTheKey() async throws {
        let origins = try await Origins.start(.file(Self.payload))
        defer { origins.stop() }
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("bogon_ip_v1.csv.gz")

        let written = try await origins.client.database.download(
            "bogon_ip_v1", format: .csvgz, to: destination,
        )

        #expect(written == Int64(Self.payload.count))
        let landed = try Data(contentsOf: destination)
        #expect([UInt8](landed) == Self.payload)
        #expect(Int64(landed.count) == written, "the file is not the length the method reported")
        #expect(
            FileManager.default.fileExists(atPath: destination.path + ".part") == false,
            "the .part file outlived a successful transfer",
        )
        #expect(origins.api.receivedAuthorizations == ["Bearer key"])
        #expect(
            origins.storage.receivedAuthorizations == [nil],
            "the API key was presented to object storage",
        )
    }

    @Test("a move into place that fails leaves the file that was there")
    func aFailedMoveKeepsTheOldFile() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("bogon_ip_v1.csv.gz")
        try Data("old".utf8).write(to: destination)
        let part = destination.appendingPathExtension("part")
        // With the `.part` gone before the transfer ends, there is nothing to move.
        let storage = FileStorage { try FileManager.default.removeItem(at: part) }
        let client = InternetDataClient(options: .init(apiKey: "key", retries: 0, transport: storage))

        await #expect(throws: (any Error).self) {
            try await client.database.download("bogon_ip_v1", format: .csvgz, to: destination)
        }

        #expect(try Data(contentsOf: destination) == Data("old".utf8))
    }

    @Test("a directory where the file should go is refused, and keeps what it holds")
    func aDirectoryAtTheDestinationIsKept() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("databases")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let kept = destination.appendingPathComponent("kept")
        try Data("old".utf8).write(to: kept)
        let client = InternetDataClient(options: .init(apiKey: "key", transport: FileStorage()))

        await #expect(throws: (any Error).self) {
            try await client.database.download("bogon_ip_v1", format: .csvgz, to: destination)
        }

        #expect(try Data(contentsOf: kept) == Data("old".utf8))
        #expect(FileManager.default.fileExists(atPath: destination.path + ".part") == false)
    }

    // Removing the old file and then moving the new one in leaves a moment with
    // neither, which a reader on another thread lands in.
    @Test("there is never a moment without a file while it is replaced")
    func theFileIsNeverMissingWhileReplaced() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("bogon_ip_v1.csv.gz")
        try Data("old".utf8).write(to: destination)
        let client = InternetDataClient(options: .init(apiKey: "key", transport: FileStorage()))
        let watch = PathWatch(destination.path)
        while watch.seen.looks == 0 {
            await Task.yield()
        }

        for _ in 0..<200 {
            _ = try await client.database.download("bogon_ip_v1", format: .csvgz, to: destination)
        }
        let seen = watch.stop()

        #expect(seen.misses == 0, "\(seen.misses) of \(seen.looks) looks found no file")
        #expect(try Data(contentsOf: destination) == Data("new".utf8))
    }

    @Test("downloadBytes hands back the same bytes")
    func downloadBytesMatchesTheFile() async throws {
        let origins = try await Origins.start(.file(Self.payload))
        defer { origins.stop() }

        let bytes = try await origins.client.database.downloadBytes("bogon_ip_v1", format: .csvgz)

        #expect([UInt8](bytes) == Self.payload)
        #expect(origins.storage.receivedAuthorizations == [nil])
    }

    // Writing straight to the destination passes every other case here, because
    // a refusal fails before any file exists. Only a death mid-body produces the
    // truncated file that would otherwise read as a whole database.
    @Test("a transfer that dies leaves neither a partial nor a whole file")
    func aDeadTransferLeavesNothingBehind() async throws {
        let origins = try await Origins.start(.truncated(promising: 4096, writing: 16))
        defer { origins.stop() }
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("bogon_ip_v1.csv.gz")

        await #expect(throws: (any Error).self) {
            try await origins.client.database.download("bogon_ip_v1", format: .csvgz, to: destination)
        }

        let manager = FileManager.default
        #expect(manager.fileExists(atPath: destination.path) == false)
        #expect(manager.fileExists(atPath: destination.path + ".part") == false)
    }

    // The sink sees bytes while the body is still arriving, so nothing collected
    // the file first. The time limit is what makes a buffering implementation
    // FAIL rather than hang: collecting first waits on a gigabyte that never
    // comes, and minutes are the only granularity swift-testing offers.
    @Test("the sink is fed while the body is still arriving", .timeLimit(.minutes(1)))
    func theSinkSeesBytesBeforeTheBodyEnds() async throws {
        let origins = try await Origins.start(.neverEndingGigabyte)
        defer { origins.stop() }

        let started = ContinuousClock.now
        await #expect(throws: SinkStopped.self) {
            try await origins.client.database.download("bogon_ip_v1", format: .csvgz) { chunk in
                #expect(chunk.isEmpty == false)
                throw SinkStopped()
            }
        }
        let elapsed = ContinuousClock.now - started

        #expect(elapsed < .seconds(5), "the promised gigabyte was being collected first")
    }

    private func scratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("internetdata-download-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// An API that redirects and a storage host that answers, plus a client
    /// pointed at the first.
    struct Origins {
        let api: TestOrigin
        let storage: TestOrigin
        let client: InternetDataClient

        static func start(
            _ answer: TestOrigin.Answer, timeout: Duration = .seconds(30),
        ) async throws -> Origins {
            let storage = try await TestOrigin.start { _ in answer }
            let location = "http://127.0.0.1:\(storage.port)/bogon_ip_v1.csv.gz?signature=abc"
            let api = try await TestOrigin.start { _ in .redirect(to: location) }
            return Origins(
                api: api,
                storage: storage,
                client: InternetDataClient(
                    options: .init(
                        apiKey: "key",
                        baseURL: URL(string: "http://127.0.0.1:\(api.port)")!,
                        retries: 0,
                        timeout: timeout,
                    ),
                ),
            )
        }

        func stop() {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }
    }
}

/// An API that redirects and a storage host that answers `new`, in one transport,
/// with a step run while the file is being fetched.
struct FileStorage: ClientTransport {
    var whileFetching: @Sendable () throws -> Void = {}

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        if operationID == "downloadDatabaseV2" {
            var response = HTTPResponse(status: .found)
            response.headerFields[.location] = "https://storage.example.test/bogon_ip_v1.csv.gz"
            return (response, nil)
        }
        try whileFetching()
        return (HTTPResponse(status: .ok), HTTPBody("new"))
    }
}

/// Looks for a file from a thread of its own until stopped, and counts the looks
/// that found none.
final class PathWatch: @unchecked Sendable {
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var running = true
    private var counts = (looks: 0, misses: 0)

    init(_ path: String) {
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let found = FileManager.default.fileExists(atPath: path)
                lock.withLock {
                    counts.looks += 1
                    counts.misses += found ? 0 : 1
                }
            }
            done.signal()
        }
    }

    var seen: (looks: Int, misses: Int) { lock.withLock { counts } }

    func stop() -> (looks: Int, misses: Int) {
        lock.withLock { running = false }
        done.wait()
        return seen
    }
}

/// Records the base URL and the path every request was sent to, and answers
/// nothing a call could read.
final class BaseRecorder: ClientTransport {
    private let log = Log()

    var bases: [String] {
        get async { await log.bases }
    }

    var paths: [String] {
        get async { await log.paths }
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        await log.record(baseURL.absoluteString, path: request.path ?? "")
        return (HTTPResponse(status: .notFound), nil)
    }

    private actor Log {
        var bases: [String] = []
        var paths: [String] = []

        func record(_ base: String, path: String) {
            bases.append(base)
            paths.append(path)
        }
    }
}

extension ClientTests {
    func family(_ base: String, starts: String) -> [String: Any] {
        [
            "base": base,
            "name": base,
            "summary": "\(base) summary",
            "standing": "licensed",
            "open": false,
            "license_type": "standard",
            "starts": starts,
            "expires": NSNull(),
            "versions": [["id": "\(base)_v1", "version": 1, "summary": "v1", "formats": ["csvgz"]]],
        ]
    }

    func client(
        _ transport: StubTransport, apiKey: String = "key", retries: Int = 2,
    ) -> InternetDataClient {
        InternetDataClient(
            options: .init(apiKey: apiKey, retries: retries, transport: transport),
        )
    }
}
