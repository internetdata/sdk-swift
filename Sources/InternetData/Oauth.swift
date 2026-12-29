import Crypto
import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Sign a person in with OAuth: the device flow, or the authorization code flow.
///
/// Reached as ``InternetDataClient/oauth``. A program on the person's own machine
/// starts a sign-in with ``deviceAuthorization(clientID:scope:resource:timeout:)``,
/// shows them ``DeviceAuthorization/verificationURI`` and
/// ``DeviceAuthorization/userCode``, and waits in
/// ``pollDeviceToken(_:clientID:timeout:)`` while they approve it in a browser.
/// An app that can take a browser redirect sends them to
/// ``authorizationURL(clientID:redirectURI:codeChallenge:scope:state:resource:)``
/// instead, with a pair from ``createPkce()``, and trades the code the redirect
/// brings back in ``exchangeAuthorizationCode(_:clientID:codeVerifier:redirectURI:timeout:)``.
///
/// No request here carries the client's API key, and none needs one: build the
/// client without a key to sign someone in. Only a client InternetData
/// registered, such as its CLI, can use the device flow. Any other app uses the
/// authorization code flow, and its client ID is the https URL of a client
/// metadata document it serves, or the ID that
/// ``register(redirectURIs:clientName:timeout:)`` returns.
///
/// Every request goes straight to the transport rather than through the
/// generated client, whose middleware presents the key and classifies an error
/// status before an OAuth body can be read.
public struct OauthAPI: Sendable {
    // An OAuth answer is a small JSON document; this only stops a runaway body.
    private static let maxBodyBytes = 1 << 20
    private static let deviceCodeGrant = "urn:ietf:params:oauth:grant-type:device_code"
    /// The only PKCE method the server accepts.
    private static let pkceMethod = "S256"

    private let transport: any ClientTransport
    private let baseURL: URL
    private let retries: Int
    private let timeout: Duration

    // The poll's wait and its monotonic clock, replaced together by the tests so
    // the deadline reads the same time the waits spent.
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }

    init(transport: any ClientTransport, baseURL: URL, retries: Int, timeout: Duration) {
        self.transport = transport
        // Without a trailing slash already: the client drops every one before
        // handing it over.
        self.baseURL = baseURL
        self.retries = retries
        self.timeout = timeout
    }

    /// The authorization server's metadata document (RFC 8414).
    ///
    /// - Parameter timeout: Overrides the client's ``InternetDataClient/Options/timeout``
    ///   for each attempt of this call.
    public func metadata(timeout: Duration? = nil) async throws -> OauthMetadata {
        try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                try await send(.get, "/.well-known/oauth-authorization-server", form: nil)
            }
        }
    }

    /// Start a device sign-in: the codes to show the person, and the one to poll
    /// with.
    ///
    /// Consumes nothing, so a transient failure is retried like any other call.
    /// Throws ``OauthError/rejected(_:)`` with `slow_down` when this address
    /// starts too many.
    ///
    /// - Parameters:
    ///   - scope: The scopes to request, space-delimited and sent verbatim, such
    ///     as `account.read apikeys.read apikeys.reveal`. The server narrows it
    ///     to what the client may ask for.
    ///   - resource: The RFC 8707 resource the token is meant for.
    ///   - timeout: Overrides the client's timeout for each attempt of this call.
    public func deviceAuthorization(
        clientID: String, scope: String? = nil, resource: String? = nil, timeout: Duration? = nil,
    ) async throws -> DeviceAuthorization {
        var form = [("client_id", clientID)]
        if let scope {
            form.append(("scope", scope))
        }
        if let resource {
            form.append(("resource", resource))
        }
        let fields = form
        return try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                try await send(.post, "/oauth/device_authorization", form: fields)
            }
        }
    }

    /// Exchange an approved device code for tokens, once.
    ///
    /// Never retried: the server spends the code on approval, so a retry after a
    /// lost success loses the tokens. `authorization_pending` and `slow_down`
    /// throw ``OauthError/rejected(_:)``; ``pollDeviceToken(_:clientID:timeout:)``
    /// is the loop around them. ``TokenResponse/apikey`` is the key the person
    /// picked, when its secret can be read back.
    public func exchangeDeviceCode(
        _ deviceCode: String, clientID: String, timeout: Duration? = nil,
    ) async throws -> TokenResponse {
        try await exchange(
            [("grant_type", Self.deviceCodeGrant), ("device_code", deviceCode), ("client_id", clientID)],
            timeout: timeout,
        )
    }

    /// Exchange a refresh token for a new pair, once.
    ///
    /// Never retried: the server spends the refresh token before minting the new
    /// pair, so keep the ``TokenResponse/refreshToken`` this answers. A refresh
    /// names the key (``TokenResponse/apikeyID``) but never reveals it.
    public func exchangeRefreshToken(
        _ refreshToken: String, clientID: String, timeout: Duration? = nil,
    ) async throws -> TokenResponse {
        try await exchange(
            [("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID)],
            timeout: timeout,
        )
    }

    /// Register a client for the authorization code flow, for an app that cannot
    /// serve a Client ID Metadata Document, and get its ``ClientRegistration/clientID``.
    ///
    /// Each redirect URI must be https on a public host name, or http on a
    /// loopback address, which then matches on any port; the server refuses any
    /// other with ``OauthError/rejected(_:)`` coded `invalid_redirect_uri`.
    /// Nothing is kept until a person approves the client, so registering again
    /// costs nothing, and a transient failure is retried like any other call. No
    /// URI at all, or an empty one, throws ``InternetDataError`` `.badRequest`
    /// before anything is sent.
    ///
    /// - Parameters:
    ///   - clientName: Shown to the person as the client's own claim, marked
    ///     unverified, beside where its redirect goes. Left out when empty.
    ///   - timeout: Overrides the client's timeout for each attempt of this call.
    public func register(
        redirectURIs: [String], clientName: String? = nil, timeout: Duration? = nil,
    ) async throws -> ClientRegistration {
        guard !redirectURIs.isEmpty, !redirectURIs.contains(where: \.isEmpty) else {
            throw InternetDataError(
                kind: .badRequest, message: "redirectURIs must list at least one URI, and none empty",
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let request = RegistrationRequest(
            redirectURIs: redirectURIs, clientName: clientName.flatMap { $0.isEmpty ? nil : $0 },
        )
        let json = Array(try encoder.encode(request))
        return try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                try await send(.post, "/oauth/register", form: nil, json: json)
            }
        }
    }

    /// Revoke a token. A refresh token ends the whole sign-in and every token it
    /// issued, which is how a machine signs out.
    ///
    /// The server answers success for any token, known or not, and its body is
    /// never read.
    public func revoke(_ token: String, clientID: String, timeout: Duration? = nil) async throws {
        let fields = [("token", token), ("client_id", clientID)]
        try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                _ = try await respond(.post, "/oauth/revoke", form: fields, readBody: false)
            }
        }
    }

    /// The URL to open in the person's browser for the authorization code flow.
    ///
    /// Makes no request. Once they decide, the server redirects to `redirectURI`
    /// with a `code` for ``exchangeAuthorizationCode(_:clientID:codeVerifier:redirectURI:timeout:)``
    /// and the `state` given here, or with an `error`. Every value is
    /// percent-encoded over UTF-8, leaving only `A-Z a-z 0-9 - . _ ~` literal.
    ///
    /// - Parameters:
    ///   - codeChallenge: The ``Pkce/challenge`` of a pair from ``createPkce()``.
    ///   - scope: The scopes to request, space-delimited, such as `apikeys.use`.
    ///   - state: A value of your own that the redirect brings back as sent.
    ///     Check it before exchanging the code.
    ///   - resource: The RFC 8707 resource the token is meant for.
    /// - Throws: ``InternetDataError`` with kind `badRequest` for an empty
    ///   `clientID`, `redirectURI` or `codeChallenge`, and for a base URL with a
    ///   bare `@` past its host. An empty option is left out, like one not given.
    public func authorizationURL(
        clientID: String, redirectURI: String, codeChallenge: String,
        scope: String? = nil, state: String? = nil, resource: String? = nil,
    ) throws -> URL {
        let required = [("client_id", clientID), ("redirect_uri", redirectURI), ("code_challenge", codeChallenge)]
        if let empty = required.first(where: { $0.1.isEmpty }) {
            throw InternetDataError(kind: .badRequest, message: "\(empty.0) must not be empty")
        }
        guard !holdsStrayAt(baseURL) else {
            throw InternetDataError(kind: .badRequest, message: strayAtMessage)
        }
        var params = [("response_type", "code")] + required + [("code_challenge_method", Self.pkceMethod)]
        for (name, value) in [("scope", scope), ("state", state), ("resource", resource)] {
            if let value, !value.isEmpty {
                params.append((name, value))
            }
        }
        let query = params.map { "\($0)=\(percentEncoded($1))" }.joined(separator: "&")
        guard let url = URL(string: "\(withoutLogin(baseURL))/oauth/authorize?\(query)") else {
            throw InternetDataError(kind: .badRequest, message: "the base URL cannot carry an authorization URL")
        }
        return url
    }

    /// Exchange the `code` a sign-in's redirect brought back for tokens, once.
    ///
    /// `codeVerifier` is the ``Pkce/verifier`` whose challenge went into the
    /// authorization URL, and `redirectURI` that URL's, exactly. Never retried:
    /// the server spends the code on first read, before it checks the verifier,
    /// so a retry could only be refused.
    public func exchangeAuthorizationCode(
        _ code: String, clientID: String, codeVerifier: String, redirectURI: String, timeout: Duration? = nil,
    ) async throws -> TokenResponse {
        try await exchange(
            [
                ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirectURI),
                ("client_id", clientID), ("code_verifier", codeVerifier),
            ],
            timeout: timeout,
        )
    }

    /// A fresh PKCE pair for one sign-in: 32 bytes from the system's secure
    /// random source as the verifier, with its challenge.
    public func createPkce() -> Pkce {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        let verifier = base64URL(bytes)
        return Pkce(verifier: verifier, challenge: pkceChallenge(verifier), method: Self.pkceMethod)
    }

    /// The `S256` challenge for a PKCE verifier: its SHA-256, as unpadded
    /// base64url.
    public func pkceChallenge(_ verifier: String) -> String {
        base64URL(Array(SHA256.hash(data: Array(verifier.utf8))))
    }

    /// Wait for the person to approve a device sign-in, and answer its tokens.
    ///
    /// Waits ``DeviceAuthorization/interval`` seconds before every poll, the first
    /// included, and five more for the rest of the call after each `slow_down`;
    /// a wait that would outlast the code ends when it expires instead. Ends with
    /// ``OauthError/accessDenied(_:)`` when the person refuses and with
    /// ``OauthError/expiredToken(_:)`` when the code expires; one with no status
    /// means the code's lifetime, counted from this call, ran out locally.
    ///
    /// Any other failure ends the poll unchanged, and calling again with the same
    /// `device` is safe until it expires. Cancel the task to stop waiting; the
    /// call then throws `CancellationError`.
    ///
    /// - Parameter timeout: Bounds each poll, never the poll as a whole.
    public func pollDeviceToken(
        _ device: DeviceAuthorization, clientID: String, timeout: Duration? = nil,
    ) async throws -> TokenResponse {
        // Before the first wait, which a bad value would otherwise sit through,
        // and which a code expiring first would let it pass unseen.
        if let timeout {
            try checkTimeout(timeout)
        }
        // Both are the server's numbers. A `Duration` cannot overflow on a widening,
        // and a lifetime past `maxTimeout` is one `Task.sleep` cannot count to.
        var interval = Duration.seconds(device.interval >= 1 ? device.interval : 5)
        let deadline = now() + min(.seconds(device.expiresIn), maxTimeout)
        while true {
            // Slept AFTER each answer rather than on a ticker: every poll restarts
            // the server's own five second clock, early or not. A wait that would
            // end past the deadline ends at it, and expires with no request sent.
            let left = max(deadline - now(), .zero)
            try await sleep(min(interval, left))
            if interval >= left || now() >= deadline {
                throw OauthError.expiredToken(
                    OauthErrorResponse(errorCode: "expired_token", errorDescription: nil, status: nil),
                )
            }
            do {
                return try await exchangeDeviceCode(device.deviceCode, clientID: clientID, timeout: timeout)
            } catch OauthError.rejected(let refusal) where refusal.errorCode == "authorization_pending" {
                continue
            } catch OauthError.rejected(let refusal) where refusal.errorCode == "slow_down" {
                interval += .seconds(5)
            }
        }
    }

    private func exchange(_ fields: [(String, String)], timeout: Duration?) async throws -> TokenResponse {
        try await withRetry(0) {
            try await withDeadline(timeout ?? self.timeout) {
                try await send(.post, "/oauth/token", form: fields)
            }
        }
    }

    private func send<T: Decodable & Sendable>(
        _ method: HTTPRequest.Method, _ path: String, form: [(String, String)]?, json: [UInt8]? = nil,
    ) async throws -> T {
        let (status, body) = try await respond(method, path, form: form, json: json, readBody: true)
        do {
            return try JSONDecoder().decode(T.self, from: Data(body))
        } catch {
            // A 2xx that does not parse, or lacks a member the type always carries,
            // is the server failing rather than a refusal.
            throw InternetDataError(
                kind: .serverError,
                message: "the authorization server answered \(status) without a valid \(T.self)",
                status: status,
            )
        }
    }

    private func respond(
        _ method: HTTPRequest.Method, _ path: String, form: [(String, String)]?, json: [UInt8]? = nil,
        readBody: Bool,
    ) async throws -> (status: Int, body: ArraySlice<UInt8>) {
        var fields = HTTPFields()
        fields[.accept] = "application/json"
        var body: HTTPBody?
        if let form {
            fields[.contentType] = "application/x-www-form-urlencoded"
            body = HTTPBody(formEncoded(form))
        }
        if let json {
            fields[.contentType] = "application/json"
            body = HTTPBody(json)
        }
        let (response, responseBody) = try await transport.send(
            HTTPRequest(method: method, scheme: nil, authority: nil, path: path, headerFields: fields),
            body: body,
            baseURL: baseURL,
            operationID: "oauth",
        )
        let status = Int(response.status.code)
        guard (200..<300).contains(status) else {
            let collected = (try? await ArraySlice(
                collecting: responseBody ?? HTTPBody(), upTo: Self.maxBodyBytes,
            )) ?? []
            if (400..<500).contains(status), let refusal = OauthError(status: status, body: collected) {
                throw refusal
            }
            throw InternetDataError.from(status: status, headers: response.headerFields, body: collected)
        }
        guard readBody else {
            return (status, [])
        }
        return (status, try await ArraySlice(collecting: responseBody ?? HTTPBody(), upTo: Self.maxBodyBytes))
    }
}

extension OauthAPI: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "OauthAPI(baseURL: \(withoutLogin(baseURL)))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["baseURL": withoutLogin(baseURL)], displayStyle: .struct)
    }
}

/// One sign-in's PKCE pair, from ``OauthAPI/createPkce()``: ``challenge`` goes
/// into the authorization URL, ``verifier`` only to the exchange. Its
/// description leaves the verifier out.
public struct Pkce: Sendable, Hashable {
    /// 32 random bytes as 43 characters of unpadded base64url.
    public let verifier: String
    /// The verifier's SHA-256, as unpadded base64url.
    public let challenge: String
    /// `S256`, the only method the server accepts.
    public let method: String
}

extension Pkce: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "Pkce(challenge: \(challenge), method: \(method))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["challenge": challenge, "method": method], displayStyle: .struct)
    }
}

/// The authorization server refused an OAuth request: an answer in the 4xx range
/// whose body names an RFC 6749 error code.
///
/// Never retryable, and never retried by the library. `access_denied` and
/// `expired_token` have their own cases; every other code, including one the
/// library has never seen, is ``rejected(_:)``. Anything else that goes wrong is
/// a ``InternetDataError``.
public enum OauthError: Error, Sendable, Hashable {
    /// The person refused the sign-in. The device code is spent.
    case accessDenied(OauthErrorResponse)
    /// The device code is no longer valid: it expired, or it was already
    /// exchanged or refused. A `nil` status means the poll ran past the code's
    /// lifetime without asking the server.
    case expiredToken(OauthErrorResponse)
    /// Any other refusal, such as `invalid_grant`, `slow_down`, or `invalid_client`
    /// (status 401) for a client ID that is not registered.
    case rejected(OauthErrorResponse)

    init?(status: Int, body: ArraySlice<UInt8>) {
        guard case .object(let members)? = try? JSONDecoder().decode(JSONValue.self, from: Data(body)),
            case .string(let code)? = members["error"]
        else {
            return nil
        }
        let response = OauthErrorResponse(
            errorCode: code, errorDescription: members["error_description"]?.stringValue, status: status,
        )
        switch code {
        case "access_denied": self = .accessDenied(response)
        case "expired_token": self = .expiredToken(response)
        default: self = .rejected(response)
        }
    }

    var response: OauthErrorResponse {
        switch self {
        case .accessDenied(let response), .expiredToken(let response), .rejected(let response):
            return response
        }
    }
}

/// What an authorization server said when it refused.
public struct OauthErrorResponse: Sendable, Hashable {
    /// The RFC 6749 `error`, such as `invalid_grant` or `slow_down`.
    public let errorCode: String
    /// The server's `error_description`, when it sent one as a string.
    public let errorDescription: String?
    /// The HTTP status, or `nil` for an expiry the poll decided locally.
    public let status: Int?
}

extension OauthError: CustomStringConvertible {
    public var description: String {
        response.errorDescription.map { "\(response.errorCode): \($0)" } ?? response.errorCode
    }
}

extension OauthError: LocalizedError {
    public var errorDescription: String? { description }
}

/// A registered client, from ``OauthAPI/register(redirectURIs:clientName:timeout:)``:
/// public and with no secret, it proves each sign-in with PKCE.
public struct ClientRegistration: Sendable, Hashable, Codable {
    /// The client ID for the authorization code flow.
    public let clientID: String
    /// When it was issued, in Unix seconds.
    public let clientIDIssuedAt: Int64
    /// The name the person will see, a placeholder when none was given or none
    /// can be shown.
    public let clientName: String
    public let redirectURIs: [String]
    public let grantTypes: [String]?
    public let responseTypes: [String]?
    /// Always `none`.
    public let tokenEndpointAuthMethod: String
    /// The most this client may be granted.
    public let scope: String?

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientIDIssuedAt = "client_id_issued_at"
        case clientName = "client_name"
        case redirectURIs = "redirect_uris"
        case grantTypes = "grant_types"
        case responseTypes = "response_types"
        case tokenEndpointAuthMethod = "token_endpoint_auth_method"
        case scope
    }
}

/// `register`'s body: the redirect URIs in the order given, then the name.
private struct RegistrationRequest: Encodable {
    let redirectURIs: [String]
    let clientName: String?

    enum CodingKeys: String, CodingKey {
        case redirectURIs = "redirect_uris"
        case clientName = "client_name"
    }
}

/// The authorization server's metadata document (RFC 8414).
public struct OauthMetadata: Sendable, Hashable, Codable {
    public let issuer: String
    public let authorizationEndpoint: String
    public let tokenEndpoint: String
    public let deviceAuthorizationEndpoint: String?
    public let revocationEndpoint: String?
    public let scopesSupported: [String]?
    public let responseTypesSupported: [String]?
    public let grantTypesSupported: [String]?
    public let codeChallengeMethodsSupported: [String]?
    public let tokenEndpointAuthMethodsSupported: [String]?
    public let authorizationResponseIssParameterSupported: Bool?
    public let clientIdMetadataDocumentSupported: Bool?
    public let registrationEndpoint: String?
    public let serviceDocumentation: String?

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case deviceAuthorizationEndpoint = "device_authorization_endpoint"
        case revocationEndpoint = "revocation_endpoint"
        case scopesSupported = "scopes_supported"
        case responseTypesSupported = "response_types_supported"
        case grantTypesSupported = "grant_types_supported"
        case codeChallengeMethodsSupported = "code_challenge_methods_supported"
        case tokenEndpointAuthMethodsSupported = "token_endpoint_auth_methods_supported"
        case authorizationResponseIssParameterSupported = "authorization_response_iss_parameter_supported"
        case clientIdMetadataDocumentSupported = "client_id_metadata_document_supported"
        case registrationEndpoint = "registration_endpoint"
        case serviceDocumentation = "service_documentation"
    }
}

/// A started device sign-in.
///
/// `Codable`, so a program can keep one across a restart and still hand it to
/// ``OauthAPI/pollDeviceToken(_:clientID:timeout:)``. Its description leaves the
/// codes out, so print ``userCode`` itself for the person to read.
public struct DeviceAuthorization: Sendable, Hashable, Codable {
    /// The code to poll with. Never show it.
    public let deviceCode: String
    /// The code the person types at ``verificationURI``.
    public let userCode: String
    public let verificationURI: String
    /// The same page with the code already filled in.
    public let verificationURIComplete: String?
    /// Seconds until both codes expire.
    public let expiresIn: Int
    /// Seconds between polls.
    public let interval: Int

    public init(
        deviceCode: String, userCode: String, verificationURI: String,
        verificationURIComplete: String? = nil, expiresIn: Int, interval: Int,
    ) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.verificationURI = verificationURI
        self.verificationURIComplete = verificationURIComplete
        self.expiresIn = expiresIn
        self.interval = interval
    }

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURI = "verification_uri"
        case verificationURIComplete = "verification_uri_complete"
        case expiresIn = "expires_in"
        case interval
    }
}

extension DeviceAuthorization: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "DeviceAuthorization(deviceCode: hidden, userCode: hidden, verificationURI: \(verificationURI), "
            + "verificationURIComplete: \(hidden(verificationURIComplete)), expiresIn: \(expiresIn), "
            + "interval: \(interval))"
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "deviceCode": "hidden", "userCode": "hidden", "verificationURI": verificationURI,
                "verificationURIComplete": hidden(verificationURIComplete), "expiresIn": expiresIn,
                "interval": interval,
            ],
            displayStyle: .struct,
        )
    }
}

/// The tokens a sign-in or a refresh answers. Its description says which are set
/// and shows none of them.
public struct TokenResponse: Sendable, Hashable, Codable {
    public let accessToken: String
    /// Always `Bearer`.
    public let tokenType: String
    /// Seconds until the access token expires.
    public let expiresIn: Int
    /// A refresh consumes the token it presents, so keep this one.
    public let refreshToken: String?
    /// What was actually granted, which may be narrower than what was asked for.
    /// An empty string is a grant of nothing, not an absent member.
    public let scope: String?
    /// The ID of the API key the person picked, while this sign-in may still read
    /// that key back.
    public let apikeyID: String?
    /// The API key itself. Only a device code exchange returns it, and only when
    /// the key's secret can be read back.
    public let apikey: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
        case apikeyID = "mslm:apikey_id"
        case apikey = "mslm:apikey"
    }
}

extension TokenResponse: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "TokenResponse(accessToken: hidden, tokenType: \(tokenType), expiresIn: \(expiresIn), "
            + "refreshToken: \(hidden(refreshToken)), scope: \(scope ?? "nil"), "
            + "apikeyID: \(apikeyID ?? "nil"), apikey: \(hidden(apikey)))"
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "accessToken": "hidden", "tokenType": tokenType, "expiresIn": expiresIn,
                "refreshToken": hidden(refreshToken), "scope": scope as Any, "apikeyID": apikeyID as Any,
                "apikey": hidden(apikey),
            ],
            displayStyle: .struct,
        )
    }
}

// What a description says of a secret: whether there is one.
private func hidden(_ secret: String?) -> String {
    secret == nil ? "nil" : "hidden"
}

// Only RFC 3986's unreserved characters stay literal, so a `+` in a token travels
// as %2B instead of reading as a space.
private let formSafe = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~",
)

private func percentEncoded(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: formSafe) ?? value
}

/// Unpadded base64url (RFC 4648 section 5).
private func base64URL(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func formEncoded(_ fields: [(String, String)]) -> [UInt8] {
    let pairs = fields.map { name, value in
        "\(name.addingPercentEncoding(withAllowedCharacters: formSafe) ?? name)="
            + (value.addingPercentEncoding(withAllowedCharacters: formSafe) ?? value)
    }
    return Array(pairs.joined(separator: "&").utf8)
}
