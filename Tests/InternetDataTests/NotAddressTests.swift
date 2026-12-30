import Foundation
import Testing

@testable import InternetData

/// The shared cases for text that is no IP address.
@Suite("Text that is no address")
struct NotAddressTests {
    private struct Shared: Decodable, Sendable {
        let notAddresses: Cases

        struct Cases: Decodable, Sendable {
            let expect: Expect
            let texts: [String]
        }

        struct Expect: Decodable, Sendable {
            let kind: String
            let retryable: Bool
            let requests: Int
            let messageStarts: String
        }
    }

    private static let shared = Corpus.section(Shared.self).notAddresses

    @Test("lookup refuses it with nothing sent, and never repeats it", arguments: shared.texts)
    func textThatIsNoAddressIsRefused(_ text: String) async throws {
        let stub = StubTransport()
        let client = InternetDataClient(options: .init(transport: stub))

        let failure = await #expect(throws: InternetDataError.self) { try await client.lookup(text) }

        let refusal = try #require(failure)
        #expect(refusal.kind.rawValue == Self.shared.expect.kind)
        #expect(refusal.isRetryable == Self.shared.expect.retryable)
        #expect(refusal.status == nil)
        #expect(refusal.message.hasPrefix(Self.shared.expect.messageStarts))
        // The whole message, so none of the text, which a visitor may have written, is in it.
        #expect(refusal.message == "not an IP address: look up an AS with lookupASN, and a domain with lookupDomain")
        await #expect(stub.callCount == Self.shared.expect.requests)
    }

    // Read as decimal, `010.8.8.8` is inside 10.0.0.0/8 and was answered as a clean private address.
    @Test("an IPv4 part with a leading zero is no address, a private-looking one included")
    func aZeroPaddedPartIsNoAddress() async throws {
        for text in ["010.8.8.8", "010.0.0.1", "127.000.000.001", "::ffff:010.8.8.8", "::ffff:08.8.8.8"] {
            let stub = StubTransport.answering(text)
            let client = InternetDataClient(options: .init(transport: stub))

            let failure = await #expect(throws: InternetDataError.self, "\(text)") {
                try await client.lookup(text)
            }

            #expect(failure?.kind == .badRequest, "\(text)")
            #expect(failure?.status == nil, "\(text)")
            #expect(!isBogon(text), "\(text)")
            await #expect(stub.callCount == 0, "\(text)")
        }
    }
}

extension Corpus {
    /// One part of the shared file, decoded by the suite that asserts it.
    static func section<T: Decodable>(_ type: T.Type) -> T {
        let path = repositoryRoot.appendingPathComponent("testdata/testdata.json")
        guard let data = try? Data(contentsOf: path), let section = try? JSONDecoder().decode(type, from: data) else {
            fatalError("could not read \(type) from the shared test data")
        }
        return section
    }
}
