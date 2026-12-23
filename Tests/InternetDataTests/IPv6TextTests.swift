import Testing

@testable import InternetData

/// The canonical text of an IPv6 address, written by `V6Address` itself.
@Suite("IPv6 canonical text")
struct IPv6TextTests {
    @Test("RFC 5952: the first longest run of zero groups, never a single one")
    func theTextIsRFC5952() {
        let cases: [(String, String)] = [
            ("2001:DB8:0:0:1:0:0:1", "2001:db8::1:0:0:1"),
            ("2001:db8:0:1:0:0:0:1", "2001:db8:0:1::1"),
            ("2001:db8:0:0:1:0:0:0", "2001:db8:0:0:1::"),
            ("1:0:2:3:4:5:6:7", "1:0:2:3:4:5:6:7"),
            ("1:2:3:4:5:6:7:0", "1:2:3:4:5:6:7:0"),
            ("0:0:0:0:0:0:0:0", "::"),
            ("0:0:0:0:0:0:0:1", "::1"),
            ("1:0:0:0:0:0:0:0", "1::"),
            ("::1.2.3.4", "::102:304"),
            ("::A:B", "::a:b"),
            ("64:ff9b::1.2.3.4", "64:ff9b::102:304"),
            ("2A00:1450:0000:0000:0000:0000:0000:0001", "2a00:1450::1"),
        ]
        for (passed, canonical) in cases {
            #expect(V6Address(passed)?.canonicalText == canonical, "\(passed)")
            #expect(carriedAddress(passed) == (isBogon(passed) ? passed : canonical), "\(passed)")
        }
    }

    @Test("what is no plain IPv6 address, and an IPv4 address, is returned as given")
    func nonAddressesAreLeftAlone() {
        let texts = [
            "8.8.8.8", "1.2.3", "2A00:1450::1%eth0", "2A00:1450::1/64", "1:2:3:4:5:6:7:8:9",
            "not an address", "",
        ]
        for text in texts {
            #expect(carriedAddress(text) == text, "\(text)")
        }
        #expect(carriedAddress("::FFFF:8.8.8.8") == "8.8.8.8")
        #expect(carriedAddress("::ffff:10.0.0.1") == "10.0.0.1")
    }

    @Test("a `::` that stands for no group makes no address, so it is not rewritten")
    func aRunOfNoGroupsIsNoAddress() {
        let texts = ["2606:4700:1:2::3:4:5:6", "fe80::1:2:3:4:5:6:7", "2606:1.2.3.4::1"]
        for text in texts {
            #expect(isAddress(text) == false, "\(text)")
            #expect(carriedAddress(text) == text, "\(text)")
        }
        #expect(carriedAddress("2606:2:3:4:5:6:7::") == "2606:2:3:4:5:6:7:0")
    }
}
