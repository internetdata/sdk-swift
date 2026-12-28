import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import InternetData

/// `POST /batch` reads 512 KB of body and refuses a longer one whole, so a chunk is cut by its
/// bytes as well as its count.
extension BulkBatchTests {
    private static let limit = 524_288

    private static let good = (0..<940).map { "9.9.\($0 / 256).\($0 % 256)" }

    private static func client(_ transport: LimitedTransport) -> InternetDataClient {
        InternetDataClient(options: .init(apiKey: "key", cache: nil, concurrency: 1, transport: transport))
    }

    @Test("over-long lines never fail the addresses sent with them")
    func overLongLinesFailNoOtherAddress() async throws {
        let junk = (0..<60).map { "line-\($0)-" + String(repeating: "x", count: 9_000 - "line-\($0)-".utf8.count) }
        var asked: [String] = []
        for (index, ip) in Self.good.enumerated() {
            asked.append(ip)
            if index % 15 == 0, index / 15 < junk.count {
                asked.append(junk[index / 15])
            }
        }
        let transport = LimitedTransport(StubTransport(StubTransport.answers(for: Self.good)))

        let results = try await Self.client(transport).lookupBatch(asked)

        #expect(results.keys == asked)
        let answered = Self.good.count {
            if case .success = results[$0] { true } else { false }
        }
        #expect(answered == 940)
        let refused = junk.count {
            if case .failure(let error) = results[$0] { error.status == 400 } else { false }
        }
        #expect(refused == 60, "the API's own refusal of each, not of the body they were sent in")
        let sizes = await transport.sizes.all
        #expect(sizes.count == 2 && sizes.allSatisfy { $0 <= Self.limit }, "\(sizes)")
    }

    @Test("a line too long for any body is sent alone, and the 413 is its own error")
    func aLineTooLongForAnyBodyFailsAlone() async throws {
        let huge = String(repeating: "x", count: 600_000)
        let transport = LimitedTransport(StubTransport(StubTransport.answers(for: ["9.9.9.9", "1.1.1.1"])))

        let results = try await Self.client(transport).lookupBatch(["9.9.9.9", huge, "1.1.1.1"])

        for ip in ["9.9.9.9", "1.1.1.1"] {
            guard case .success = results[ip] else {
                Issue.record("\(ip): \(String(describing: results[ip]))")
                continue
            }
        }
        guard case .failure(let error) = results[huge] else {
            Issue.record("the huge line was answered")
            return
        }
        #expect(error.status == 413 && error.kind == .badRequest)
        await #expect(transport.sizes.all.count == 3, "not retried")
    }

    // Each of these characters is longer on the wire than in the string, and an agent sends its
    // address a second time beside it.
    @Test("JSON escaping and user agents count toward a body's size")
    func escapingAndUserAgentsAreCounted() async throws {
        let agent = String(repeating: "\"\\/\u{1}\n\té€😀 ", count: 300)
        let asked = Array(Self.good.prefix(300))
        let transport = LimitedTransport(StubTransport(StubTransport.answers(for: asked)))

        let results = try await Self.client(transport).lookupBatch(
            asked, userAgents: Dictionary(uniqueKeysWithValues: asked.map { ($0, agent) }),
        )

        let answered = asked.count {
            if case .success = results[$0] { true } else { false }
        }
        #expect(answered == 300)
        let sizes = await transport.sizes.all
        #expect(sizes.count > 1 && sizes.allSatisfy { $0 <= Self.limit }, "\(sizes)")
        // Counted closely enough that a body is not left far short of the limit.
        #expect(sizes.dropLast().allSatisfy { $0 > Self.limit / 2 }, "\(sizes)")
    }
}

/// Answers `413` to a batch body past the API's limit, and everything else as the stub does.
private final class LimitedTransport: ClientTransport {
    actor Sizes {
        var all: [Int] = []

        func add(_ size: Int) {
            all.append(size)
        }
    }

    let sizes = Sizes()
    private let stub: StubTransport

    init(_ stub: StubTransport) {
        self.stub = stub
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let bytes = try await ArraySlice(collecting: body ?? HTTPBody(), upTo: 16 << 20)
        await sizes.add(bytes.count)
        guard bytes.count <= 524_288 else {
            var fields = HTTPFields()
            fields[.contentType] = "application/json"
            return (
                HTTPResponse(status: .init(code: 413), headerFields: fields),
                HTTPBody(#"{"error":"request body too large"}"#),
            )
        }
        return try await stub.send(request, body: HTTPBody(bytes), baseURL: baseURL, operationID: operationID)
    }
}
