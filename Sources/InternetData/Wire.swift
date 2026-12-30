import AsyncHTTPClient
import Foundation
import HTTPTypes
import OpenAPIAsyncHTTPClient
import OpenAPIRuntime

/// The transport used when ``InternetDataClient/Options/transport`` is left unset.
///
/// Its `HTTPClient`s are one pair for the whole process, held in a global so they
/// are never deallocated. That matters: AsyncHTTPClient's `deinit` traps in debug
/// builds when a client was not shut down, and an SDK whose first README line is
/// `InternetDataClient(apiKey:)` must not impose a shutdown contract on its
/// caller. This is the model `HTTPClient.shared` already uses, with one
/// difference that is the whole reason we do not simply use it: **redirects are
/// refused**.
///
/// The download endpoint answers `302` to object storage, and a transport that
/// follows the redirect reads a database that routinely runs to gigabytes into
/// memory. `.disallow` is one value rather than a delegate to get right, and it
/// behaves identically on Linux and on Apple platforms.
///
/// Its own deadline is pushed out of the way. It stops at the response head, and
/// at its default of a minute it would cut short a client whose own
/// ``InternetDataClient/Options/timeout`` is longer; the library's per-attempt
/// bound is the one that fires.
struct DefaultTransport: ClientTransport {
    static let shared: any ClientTransport = DefaultTransport()

    // A connection that fails (refused, no DNS answer, a bad certificate) fails its attempt at once.
    // Retried inside AsyncHTTPClient it held each attempt 10 s, and a shorter timeout said only that it
    // timed out. This library does its own retries.
    private let calls = DefaultTransport.over(retryingConnections: false)
    // Nothing retries an OAuth token call, so there AsyncHTTPClient still does: a device sign-in
    // outlasts a network that drops for a moment.
    private let tokenCalls = DefaultTransport.over(retryingConnections: true)

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let transport = request.path == "/oauth/token" ? tokenCalls : calls
        return try await transport.send(request, body: body, baseURL: baseURL, operationID: operationID)
    }

    private static func over(retryingConnections: Bool) -> AsyncHTTPClientTransport {
        var configuration = HTTPClient.Configuration(redirectConfiguration: .disallow)
        // At its default of 8 a host, a ninth HTTP/1.1 request waited for a connection against its own
        // timeout, whatever `concurrency` asked for. Not higher: a burst opens this many sockets before
        // HTTP/2 is agreed, and macOS commonly gives a process 256 file descriptors.
        configuration.connectionPool.concurrentHTTP1ConnectionsPerHostSoftLimit = 64
        configuration.connectionPool.retryConnectionEstablishment = retryingConnections
        // On Apple platforms Network.framework would hold a failed connection until the network changes,
        // which keeps a call that retries from trying again (measured on macOS: refused after 10 s).
        configuration.networkFrameworkWaitForConnectivity = false
        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: configuration)
        return AsyncHTTPClientTransport(configuration: .init(client: client, timeout: .hours(24 * 365)))
    }
}

/// Names this library in every request's `User-Agent`: the API's, OAuth's and
/// object storage's transfer all go through it. Set before the request reaches
/// the transport, so one passed in sees the header already set, and a transport
/// that wraps another can put its own name first.
struct NamedTransport: ClientTransport {
    static let userAgent = "internetdata-swift/\(sdkVersion)"

    let base: any ClientTransport

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // The client's initializer cannot throw, so a base URL it cannot use is refused here: one whose
        // password names another host, and a port or host the default transport traps on.
        guard !holdsStrayAt(baseURL) else {
            throw InternetDataError(kind: .badRequest, message: strayAtMessage)
        }
        guard hasDialablePort(baseURL) else {
            throw InternetDataError(kind: .badRequest, message: "the base URL's port is past 65535")
        }
        guard hasDialableHost(baseURL) else {
            throw InternetDataError(kind: .badRequest, message: "the base URL's host is brackets alone")
        }
        var request = request
        request.headerFields[.userAgent] = Self.userAgent
        return try await base.send(request, body: body, baseURL: baseURL, operationID: operationID)
    }
}

let strayAtMessage = "the base URL has a bare @ past its host: percent-encode a password holding /, ? or #,"
    + " and write an @ in a path as %40"

/// Whether a base URL holds a bare `@` past its host. A password with a raw `/`, `?` or `#` ends the host early,
/// so `https://alice:12/3@host` is read as the host `alice`, and the API key would go there. No shape of path is
/// exempt, since each one also fits some password.
func holdsStrayAt(_ url: URL) -> Bool {
    let text = url.absoluteString
    // With no `//` after the scheme there is no host for a login to be in front of.
    guard let colon = text.firstIndex(of: ":"), text[colon...].hasPrefix("://") else {
        return text.contains("@")
    }
    return text[text.index(colon, offsetBy: 3)...].drop { !"/?#".contains($0) }.contains("@")
}

/// Reads an RFC 3339 `date-time`, and nothing else.
///
/// The runtime ships two ISO 8601 transcoders and each refuses what the other
/// accepts: `.iso8601` refuses `2026-09-04T18:04:26.431Z`, which is what a
/// license term and a download's `created` are served as, and
/// `.iso8601WithFractionalSeconds` refuses the same without its fraction. Both
/// also take what RFC 3339 does not: on Linux, 30 February as 2 March, `24:00`
/// as the next day, `+0500`, `+05` and `UTC` as zones, and `+24:00` as two
/// hours. A value that is no `date-time` fails the call like any other answer
/// it cannot read.
struct RFC3339DateTranscoder: DateTranscoder {
    private let fractional: any DateTranscoder = .iso8601WithFractionalSeconds

    func encode(_ date: Date) throws -> String {
        try fractional.encode(date)
    }

    func decode(_ string: String) throws -> Date {
        guard let date = RFC3339.dateTime(string) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "\(string.debugDescription) is not an RFC 3339 date-time"),
            )
        }
        return date
    }
}

/// RFC 3339's `date-time` and `full-date`, read by position.
enum RFC3339 {
    /// `2026-10-05T07:49:45Z`: any fraction of a second, then `Z` or an offset
    /// `+hh:mm` or `-hh:mm`, with `T` and `Z` in either case. A leap second is
    /// refused, since a `Date` cannot hold one.
    static func dateTime(_ text: String) -> Date? {
        let c = Array(text.utf8)
        guard c.count >= 20, let days = fullDate(c[0..<10]), c[10] == ascii("T") || c[10] == ascii("t"),
            c[13] == ascii(":"), c[16] == ascii(":"),
            let hour = digits(c[11..<13]), let minute = digits(c[14..<16]), let second = digits(c[17..<19]),
            hour <= 23, minute <= 59, second <= 59
        else {
            return nil
        }
        var i = 19
        var fraction = 0.0
        if c[i] == ascii(".") {
            let end = c[(i + 1)...].firstIndex(where: { !isDigit($0) }) ?? c.endIndex
            guard end > i + 1, let value = Double("0." + String(decoding: c[(i + 1)..<end], as: UTF8.self)) else {
                return nil
            }
            fraction = value
            i = end
        }
        guard i < c.count else {
            return nil
        }
        var offset: Int64 = 0
        if c[i] == ascii("Z") || c[i] == ascii("z") {
            guard i + 1 == c.count else {
                return nil
            }
        } else {
            guard c[i] == ascii("+") || c[i] == ascii("-"), c.count == i + 6, c[i + 3] == ascii(":"),
                let hours = digits(c[(i + 1)..<(i + 3)]), let minutes = digits(c[(i + 4)..<(i + 6)]),
                hours <= 23, minutes <= 59
            else {
                return nil
            }
            offset = (hours * 60 + minutes) * 60 * (c[i] == ascii("-") ? -1 : 1)
        }
        // From the reference date rather than 1970, so a fraction lands on the
        // same `Date` the runtime's own transcoders produced.
        let seconds = days * 86_400 + hour * 3_600 + minute * 60 + second - offset - 978_307_200
        return Date(timeIntervalSinceReferenceDate: Double(seconds) + fraction)
    }

    /// `2026-10-05`, on a day its month has.
    static func isFullDate(_ text: String) -> Bool {
        let c = Array(text.utf8)
        return c.count == 10 && fullDate(c[0..<10]) != nil
    }

    // Days from 1970-01-01 to a `full-date`.
    private static func fullDate(_ c: ArraySlice<UInt8>) -> Int64? {
        let s = c.startIndex
        guard c.count == 10, c[s + 4] == ascii("-"), c[s + 7] == ascii("-"),
            let year = digits(c[s..<(s + 4)]), let month = digits(c[(s + 5)..<(s + 7)]),
            let day = digits(c[(s + 8)..<(s + 10)])
        else {
            return nil
        }
        return daysSinceEpoch(year: year, month: month, day: day)
    }

    private static func digits(_ c: ArraySlice<UInt8>) -> Int64? {
        guard !c.isEmpty, c.allSatisfy(isDigit) else {
            return nil
        }
        return c.reduce(0) { $0 * 10 + Int64($1 - ascii("0")) }
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= ascii("0") && byte <= ascii("9")
    }

    private static func ascii(_ scalar: Unicode.Scalar) -> UInt8 {
        UInt8(ascii: scalar)
    }
}

/// Turns every non-2xx answer into an ``InternetDataError`` before the generated
/// client can decode it.
///
/// Classifying here rather than over the generated per-status output cases is
/// what makes the range rule enforceable: a status this API does not document
/// today arrives with its real number rather than as an `undocumented` case that
/// has to be re-derived.
struct ErrorMiddleware: ClientMiddleware {
    // Enough for an error envelope from the API or from an intermediary, and
    // small enough that a runaway body cannot be used to exhaust memory.
    private static let maxErrorBodyBytes = 64 * 1024

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?),
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, responseBody) = try await next(request, body, baseURL)
        let status = response.status.code

        // A success here means the transport followed the 302 and is holding the
        // database itself. Refused before the body is touched, which is what
        // stops a caller-supplied transport from streaming gigabytes into RAM.
        if operationID == "downloadDatabaseV2", (200..<300).contains(status) {
            throw InternetDataError(
                kind: .serverError,
                message: "the download endpoint answered \(status) rather than a redirect, which"
                    + " means the transport followed it; supply a transport that does not",
                status: Int(status),
            )
        }
        if operationID == "downloadDatabaseV2" {
            ServedLocation.current?.record(response.headerFields[.location])
        }
        guard status >= 400 else {
            // An answer is the answer whatever 2xx status it comes under, and the generated
            // client decodes only a 200: any other was an unexpected response, sent three times.
            // A batch reads its answer itself, under whatever status it came.
            guard (201..<300).contains(status), operationID != "lookupBatch" else {
                return (response, responseBody)
            }
            ServedStatus.current?.record(Int(status))
            var served = response
            served.status = .ok
            return (served, responseBody)
        }
        let collected = try? await ArraySlice(
            collecting: responseBody ?? HTTPBody(), upTo: Self.maxErrorBodyBytes,
        )
        throw InternetDataError.from(
            status: Int(status), headers: response.headerFields, body: collected ?? [],
        )
    }
}

/// Whether an answer read as `schema`, a lookup's unless said otherwise, serves a
/// `null` in a member that allows none. The generated reader takes one for an
/// optional member as the member left out, so a `vpn` or a `location.city` of `null`
/// read as one your plan does not include. A place's point alone may be `null`, and
/// a member this release does not know is ignored, as the reader ignores it.
func servesNull(
    _ answer: Any, as schema: any Decodable.Type = Components.Schemas.LookupResponse.self,
) -> Bool {
    var found = false
    let marked = markingNulls(answer, at: "", &found)
    guard found, let bytes = try? JSONSerialization.data(withJSONObject: marked) else {
        return false
    }
    return (try? answerDecoder().decode(schema, from: bytes)) == nil
}

// The answer with each `null` replaced by `[[]]`, which no member of it takes, so
// the reader itself says whether one sat in a member it reads.
private func markingNulls(_ value: Any, at path: String, _ found: inout Bool) -> Any {
    if value is NSNull {
        guard path != "place.latitude", path != "place.longitude" else {
            return value
        }
        found = true
        return [[Any]()]
    }
    if let members = value as? [String: Any] {
        return Dictionary(uniqueKeysWithValues: members.map { name, member in
            (name, markingNulls(member, at: path.isEmpty ? name : "\(path).\(name)", &found))
        })
    }
    if let items = value as? [Any] {
        return items.map { markingNulls($0, at: "\(path)[]", &found) }
    }
    return value
}

/// Refuses the answer about one address, AS or domain that serves a `null` the spec
/// does not allow, before the generated client reads it; a batch entry is held to the
/// same where the batch is read.
struct NullMiddleware: ClientMiddleware {
    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?),
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, responseBody) = try await next(request, body, baseURL)
        let status = Int(response.status.code)
        guard let schema = Self.schema(of: operationID), (200..<300).contains(status), let responseBody
        else {
            return (response, responseBody)
        }
        // A failure to read the body is what the generated decoder's was: the 2xx's own.
        guard let bytes = try? await ArraySlice(collecting: responseBody, upTo: .max) else {
            throw InternetDataError.unreadable("the response", status: status)
        }
        if let answer = try? JSONSerialization.jsonObject(with: Data(bytes)), servesNull(answer, as: schema) {
            throw InternetDataError.unreadable("the response", status: status)
        }
        return (response, HTTPBody(bytes))
    }

    private static func schema(of operationID: String) -> (any Decodable.Type)? {
        switch operationID {
        case "lookupIp", "lookupMyIp": Components.Schemas.LookupResponse.self
        case "lookupAsn": Components.Schemas.AsnLookupResponse.self
        case "lookupDomain": Components.Schemas.DomainLookupResponse.self
        default: nil
        }
    }
}

/// The `Location` a download redirect carried, exactly as served.
///
/// The generated client reads that header as a URI component and percent-decodes
/// it, so a signed link's `%26` came back as a parameter separator, its `%2B` as a
/// `+` that object storage reads as a space, and a `%2F` in the object key as a
/// path separator. ``ErrorMiddleware`` records the header as it arrived into the
/// capture ``DatabaseAPI/downloadURL(id:format:build:timeout:)`` binds around its
/// one request.
enum ServedLocation {
    @TaskLocal static var current: Capture<String>?
}

/// The 2xx status an answer came under where ``ErrorMiddleware`` handed it on as a
/// 200. Bound around each attempt by ``withDeadline(_:_:)``, so an answer the call
/// refuses is reported under its own status.
enum ServedStatus {
    @TaskLocal static var current: Capture<Int>?

    static func restored(_ error: any Error, _ status: Int?) -> any Error {
        guard let status else {
            return error
        }
        // What is no answer's failure, a cancellation included, carries no 200 and passes as it is.
        let failure = InternetDataError.wrapping(error)
        guard failure.status == 200 else {
            return error
        }
        return InternetDataError(kind: failure.kind, message: failure.message, status: status)
    }
}

/// One thing a response carried that the generated client does not pass on as served.
final class Capture<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? { lock.withLock { stored } }

    func record(_ value: Value?) {
        lock.withLock { stored = value }
    }
}

/// Presents the API key.
///
/// `Authorization: Bearer` of the three schemes the API accepts, because the
/// other two put the key in a query string where it lands in access logs.
struct AuthMiddleware: ClientMiddleware {
    let apiKey: String

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?),
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // HTTPTypes turns a control character into a space, so such a key went
        // out as another key. Refused before anything is sent, because the
        // client's initializer cannot throw.
        if apiKey.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            throw InternetDataError(kind: .badRequest, message: "the API key holds a control character")
        }
        var request = request
        request.headerFields[.authorization] = "Bearer \(apiKey)"
        return try await next(request, body, baseURL)
    }
}

/// Runs an operation, retrying only what is worth retrying.
///
/// A `429` carrying `Retry-After` is a transient rate limit and the header is
/// the wait; a `429` without one is a spent quota, and retrying it hammers a
/// quota that will not recover until it resets. Everything else in
/// the 4xx range is a client error and is never retried.
func withRetry<T>(_ retries: Int, _ operation: () async throws -> T) async throws -> T {
    var attempt = 0
    while true {
        do {
            return try await operation()
        } catch {
            // A canceled task must not be retried, and the failure it reports
            // is the cancellation rather than whatever the transport made of
            // it. Checking the task is more robust than matching on an error
            // type the transport may have wrapped or renamed.
            try Task.checkCancellation()
            // An authorization server's refusal is final, and wrapping it would
            // turn it into a retryable network error.
            if error is OauthError {
                throw error
            }
            let failure = InternetDataError.wrapping(error)
            guard attempt < retries, failure.isRetryable else {
                throw failure
            }
            // `Retry-After` is the server's number. Slept as given, `2147484`
            // held a call 24.8 days and a year-9999 date for good, while one past
            // `maxTimeout` never ended or trapped: `9223372036854775807` crashed
            // the caller's process. One past ``maxRetryAfter`` is waited out on
            // the client's own backoff instead; the 429 is still a throttle, and
            // the error keeps the value the server sent.
            let asked = failure.retryAfter.flatMap { $0 <= maxRetryAfter ? $0 : nil }
            try await Task.sleep(for: asked ?? backoff(attempt))
            attempt += 1
        }
    }
}

private func backoff(_ attempt: Int) -> Duration {
    .milliseconds(min(5_000, 200 << min(attempt, 5)))
}

/// The longest `Retry-After` ``withRetry(_:_:)`` will wait out: 2^31 - 1
/// milliseconds, about 24.8 days, the bound every client of this API keeps.
let maxRetryAfter: Duration = .milliseconds(Int64(Int32.max))

/// The longest bound ``withDeadline(_:_:)`` can be given.
///
/// `Task.sleep(for:)` turns the deadline - now PLUS the bound - into whole
/// seconds in an `Int64`, and one that does not fit TRAPS inside the concurrency
/// runtime with `Fatal error: Not enough bits to represent the passed value`,
/// which no caller and no test can handle. Measured on Swift 6.3, Linux,
/// 2026-09-20: `.seconds(Int64.max)` and `.seconds(Int64.max - 1)` both crash
/// the process, while `.seconds(Int64.max / 2)` and `.seconds(8e18)` are slept
/// on happily, because what has to fit alongside the bound is the monotonic
/// clock's own reading. Half the range is refused rather than the exact
/// headroom, which moves as the machine runs; the ~146 billion years left over
/// are past anything a caller means by a timeout.
let maxTimeout: Duration = .seconds(Int64.max / 2)

/// Refuses a per-call bound no attempt could meet, as ``InternetDataErrorKind/badRequest``.
///
/// Refused rather than trapped: a `precondition` crashes a caller's process over
/// an argument it could have been handed back. Same shape as a per-call
/// `concurrency` below 1 in `lookupBatch`.
func checkTimeout(_ timeout: Duration) throws {
    guard timeout > .zero, timeout <= maxTimeout else {
        throw InternetDataError(
            kind: .badRequest,
            message: "timeout must be positive and at most \(maxTimeout), got \(timeout)",
        )
    }
}

/// Refuses a per-call retry count below zero, before anything is sent, so a
/// bogon or a cached address cannot answer it. The client's own is a
/// `precondition`, since its initializer cannot throw.
func checkRetries(_ retries: Int) throws {
    guard retries >= 0 else {
        throw InternetDataError(kind: .badRequest, message: "retries cannot be negative, got \(retries)")
    }
}

/// Bounds one attempt with a deadline the library owns.
///
/// Raced rather than left to cancellation: canceling the attempt releases its
/// connection, but only a transport that HONORS cancellation then returns, and
/// one supplied through ``InternetDataClient/Options/transport`` need not. So
/// the caller is answered at the deadline, and the attempt is canceled and
/// left to finish on its own.
func withDeadline<T: Sendable>(
    _ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T,
) async throws -> T {
    try checkTimeout(timeout)
    let race = Race<T>()
    let served = Capture<Int>()
    let attempt = Task {
        do {
            race.settle(.success(try await ServedStatus.$current.withValue(served) { try await operation() }))
        } catch {
            race.settle(.failure(ServedStatus.restored(error, served.value)))
        }
    }
    let timer = Task {
        try await Task.sleep(for: timeout)
        race.settle(.failure(InternetDataError(
            kind: .network, message: "the request timed out after \(timeout)",
        )))
    }
    defer {
        attempt.cancel()
        timer.cancel()
    }
    return try await withTaskCancellationHandler {
        try await race.value
    } onCancel: {
        race.settle(.failure(CancellationError()))
    }
}

/// An outcome decided once, by whichever side of a race gets there first.
///
/// A lock rather than an actor, because the cancellation handler that settles
/// it is synchronous and cannot wait for one.
private final class Race<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: Result<T, any Error>?
    private var waiter: CheckedContinuation<T, any Error>?

    var value: T {
        get async throws {
            try await withCheckedThrowingContinuation { continuation in
                let decided: Result<T, any Error>? = lock.withLock {
                    if outcome == nil {
                        waiter = continuation
                    }
                    return outcome
                }
                if let decided {
                    continuation.resume(with: decided)
                }
            }
        }
    }

    func settle(_ result: Result<T, any Error>) {
        let waiting: CheckedContinuation<T, any Error>? = lock.withLock {
            guard outcome == nil else {
                return nil
            }
            outcome = result
            let waiting = waiter
            waiter = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}
