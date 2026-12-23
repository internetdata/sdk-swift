import Testing

@testable import InternetData

/// An IPv6 zone (`fe80::1%eth0`) names a local interface and is no part of the
/// address, so it is left out when an address is judged and nowhere else.
@Suite("Zoned addresses")
struct ZoneTests {
    @Test("a zoned bogon sends no request and keeps its text, a zoned public address goes as passed")
    func zonedBogonsAreAnsweredUnderTheTextAsked() async throws {
        let bogons = ["fe80::1%eth0", "::1%lo", "::ffff:10.0.0.1%eth0", "fe80::1%eth0.100"]
        let publicZoned = "2606:4700:4700::1111%eth0"
        let stub = StubTransport.answering(publicZoned)
        let client = InternetDataClient(options: .init(retries: 0, transport: stub))

        for ip in bogons {
            let result = try await client.lookup(ip)
            #expect(result.isBogon, "\(ip)")
            #expect(result.ip == ip)
        }
        await #expect(stub.calls == [], "a bogon must not reach the network")

        let results = try await client.lookupBatch(bogons + [publicZoned])
        #expect(results.keys == bogons + [publicZoned])
        for ip in bogons {
            let result = try results[ip]?.get()
            #expect(result?.isBogon == true, "\(ip)")
            #expect(result?.ip == ip)
        }
        await #expect(stub.batchIps == [publicZoned])
    }

    @Test("a lookup sends a zoned public address as passed")
    func aZonedPublicAddressIsSentAsPassed() async throws {
        let publicZoned = "2606:4700:4700::1111%eth0"
        let stub = StubTransport.answering(publicZoned)
        let client = InternetDataClient(options: .init(retries: 0, transport: stub))

        let result = try await client.lookup(publicZoned)

        #expect(result.isBogon == false)
        await #expect(stub.calls == [publicZoned])
    }

    // The code point rather than the character names a case: a NUL cuts the report.
    @Test("a zone holding any text shares no cache entry with another address's agent", arguments: [0x20, 0])
    func aZoneSharesNoEntryWithAnAgent(separator: Int) async throws {
        let zoned = "2606:4700:4700::1111%a"
        let lookalike = zoned + String(UnicodeScalar(UInt8(separator))) + "agent"
        // Serialized rather than templated, so a control character is escaped.
        let stub = StubTransport([
            zoned: .json(StubTransport.answer(for: zoned)),
            lookalike: .json(StubTransport.answer(for: lookalike)),
        ])
        let client = InternetDataClient(options: .init(retries: 0, transport: stub))

        _ = try await client.lookup(lookalike)
        let result = try await client.lookup(zoned, userAgent: "agent")

        #expect(result.ip == zoned)
        await #expect(stub.callCount == 2)
    }

    @Test("IPv4 has no zones, so a lookup refuses one before sending")
    func aZonedIPv4IsNoAddress() async {
        let stub = StubTransport()
        let client = InternetDataClient(options: .init(retries: 0, transport: stub))

        let refused = await #expect(throws: InternetDataError.self) {
            _ = try await client.lookup("10.0.0.1%eth0")
        }

        #expect(refused?.kind == .badRequest)
        await #expect(stub.calls == [])
    }
}
