import CryptoKit
import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("One-Time Code Tests")
struct OneTimeCodesTests {
    private func rfcAccount(_ algorithm: OTPAccount.Algorithm, _ secret: String) throws -> OTPAccount {
        try #require(OTPAccount(issuer: "RFC", name: "", secret: Data(secret.utf8), algorithm: algorithm, digits: 8))
    }

    @Test("Matches every test value in RFC 6238")
    func rfc6238() throws {
        let sha1 = try rfcAccount(.sha1, "12345678901234567890")
        let sha256 = try rfcAccount(.sha256, "12345678901234567890123456789012")
        let sha512 = try rfcAccount(.sha512, "1234567890123456789012345678901234567890123456789012345678901234")
        let expected: [(TimeInterval, String, String, String)] = [
            (59, "94287082", "46119246", "90693936"),
            (1_111_111_109, "07081804", "68084774", "25091201"),
            (1_111_111_111, "14050471", "67062674", "99943326"),
            (1_234_567_890, "89005924", "91819424", "93441116"),
            (2_000_000_000, "69279037", "90698825", "38618901"),
            (20_000_000_000, "65353130", "77737706", "47863826")
        ]
        for (time, first, second, third) in expected {
            let date = Date(timeIntervalSince1970: time)
            #expect(sha1.code(at: date) == first)
            #expect(sha256.code(at: date) == second)
            #expect(sha512.code(at: date) == third)
        }
    }

    @Test("Waits for a new code only when the current one is about to expire")
    func freshCode() throws {
        let account = try rfcAccount(.sha1, "12345678901234567890")
        #expect(account.secondsRemaining(at: Date(timeIntervalSince1970: 60)) == 30)
        #expect(account.delayForFreshCode(at: Date(timeIntervalSince1970: 85)) == 0)
        let late = Date(timeIntervalSince1970: 88.5)
        let delay = account.delayForFreshCode(at: late)
        #expect(delay > 1.5 && delay < 1.6)
        #expect(account.code(at: late.addingTimeInterval(delay)) == account.code(at: Date(timeIntervalSince1970: 90)))
        #expect(OTPAccount.grouped("123456") == "123 456")
        #expect(OTPAccount.grouped("12345678") == "1234 5678")
    }

    @Test("Reads keys as websites print them")
    func base32() {
        #expect(OTPImport.decodeBase32("jbsw y3dp-EHPK3PXP") == Data([0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x21, 0xDE, 0xAD, 0xBE, 0xEF]))
        #expect(OTPImport.decodeBase32("MZXW6YTB") == Data("fooba".utf8))
        #expect(OTPImport.decodeBase32("MZXW6===") == Data("foo".utf8))
        #expect(OTPImport.decodeBase32("JBSW1") == nil)
        #expect(OTPImport.decodeBase32("") == nil)
    }

    @Test("Reads the QR code a website shows")
    func setupLink() throws {
        let payload = try #require(OTPImport.parse(
            "otpauth://totp/ACME%20Co:john%40example.com?secret=HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ&issuer=ACME%20Co&algorithm=SHA256&digits=8&period=60"
        ))
        let account = try #require(payload.accounts.first)
        #expect(account.issuer == "ACME Co" && account.name == "john@example.com")
        #expect(account.algorithm == .sha256 && account.digits == 8 && account.period == 60)
        let short = OTPImport.parse("otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP")?.accounts.first
        #expect(short?.issuer == "GitHub" && short?.name == "me" && short?.digits == 6)
        #expect(OTPImport.parse("otpauth://hotp/A?secret=JBSWY3DPEHPK3PXP&counter=1")?.counterBasedCount == 1)
        #expect(OTPImport.parse("otpauth://totp/A?secret=1")?.unreadableCount == 1)
        #expect(OTPImport.parse("otpauth://totp/A?secret=JBSWY3DPEHPK3PXP&period=0")?.unreadableCount == 1)
        #expect(OTPImport.parse("https://example.com") == nil)
        #expect(OTPImport.parse("xin chào") == nil)
    }

    @Test("Reads a Google Authenticator export")
    func migration() throws {
        // Widely published sample: Example:alice@google.com with key JBSWY3DPEHPK3PXP
        let payload = try #require(OTPImport.parse(
            "otpauth-migration://offline?data=CjEKCkhlbGxvId6tvu8SGEV4YW1wbGU6YWxpY2VAZ29vZ2xlLmNvbRoHRXhhbXBsZTAC"
        ))
        let account = try #require(payload.accounts.first)
        #expect(account.issuer == "Example" && account.name == "alice@google.com")
        #expect(account.secret == OTPImport.decodeBase32("JBSWY3DPEHPK3PXP"))
        #expect(payload.batch == nil)
        #expect(OTPImport.parse("otpauth-migration://offline?data=CjEKCkhl") == nil)
        #expect(OTPImport.parse("otpauth-migration://offline?data=%%%") == nil)
    }

    // Encoder for test exports, written from Google Authenticator's published message layout
    private func field(_ number: UInt8, _ value: UInt64) -> [UInt8] {
        var bytes = [number << 3], value = value
        repeat {
            bytes.append(UInt8(value & 0x7F) | (value > 0x7F ? 0x80 : 0))
            value >>= 7
        } while value > 0
        return bytes
    }

    private func field(_ number: UInt8, _ bytes: [UInt8]) -> [UInt8] {
        [number << 3 | 2] + field(0, UInt64(bytes.count)).dropFirst() + bytes
    }

    private func export(_ names: [String], type: UInt64 = 2, digits: UInt64 = 1, part: UInt64 = 0, of parts: UInt64 = 1, id: Int32 = -7) -> String {
        var data: [UInt8] = []
        for name in names {
            data += field(1, field(1, Array("key-\(name)".utf8)) + field(2, Array(name.utf8)) + field(3, Array("Bank".utf8))
                + field(4, 1) + field(5, digits) + field(6, type) + field(8, Array("future".utf8)))
        }
        data += field(2, 1) + field(3, parts) + field(4, part) + field(5, UInt64(bitPattern: Int64(id)))
        let text = Data(data).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        return "otpauth-migration://offline?data=\(text)"
    }

    @Test("Collects an export split over several codes, in any order")
    func splitExport() {
        var session = OTPImportSession()
        #expect(session.add(export(["c"], part: 1, of: 2)) == .added(1))
        #expect(session.remainingParts == 1 && !session.isComplete)
        #expect(session.add(export(["c"], part: 1, of: 2)) == .alreadyScanned)
        #expect(session.add(export(["a", "đ"], digits: 2, part: 0, of: 2)) == .added(2))
        #expect(session.isComplete)
        #expect(session.accounts.map(\.name) == ["c", "a", "đ"])
        #expect(session.accounts.map(\.digits) == [6, 8, 8])
        #expect(session.add("https://example.com") == .notACode)
        #expect(session.add(export(["a"], digits: 2)) == .alreadyScanned)
        #expect(session.add(export(["counter"], type: 1)) == .nothingUsable)
        #expect(session.counterBasedCount == 1 && session.accounts.count == 3)
    }

    @Test("Damaged exports never crash")
    func damagedExport() throws {
        let text = export(["abc", "def"], part: 1, of: 3)
        let value = try #require(URLComponents(string: text)?.queryItems?.first?.value)
        let data = try #require(Data(base64Encoded: value))
        for index in data.indices {
            for change: UInt8 in [0x01, 0x80, 0xFF] {
                var bad = data
                bad[index] ^= change
                _ = OTPImport.parse("otpauth-migration://offline?data=" + bad.base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
            }
            _ = OTPImport.parse("otpauth-migration://offline?data=" + data.prefix(index).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        }
    }

    @Test("The saved file opens only with its own key and hides everything")
    func vault() throws {
        let key = P256.KeyAgreement.PrivateKey()
        let account = try #require(OTPAccount(issuer: "GitHub", name: "me", secret: Data("very secret".utf8)))
        let file = try OTPVaultFile(accounts: [account], keyBlob: Data("blob".utf8), publicKey: key.publicKey)
        let data = try JSONEncoder().encode(file)
        let decoded = try JSONDecoder().decode(OTPVaultFile.self, from: data)
        #expect(try decoded.open { try key.sharedSecretFromKeyAgreement(with: $0) } == [account])
        let other = P256.KeyAgreement.PrivateKey()
        #expect(throws: OTPVaultFile.Failure.damaged) { try decoded.open { try other.sharedSecretFromKeyAgreement(with: $0) } }
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("GitHub") && !text.contains(Data("very secret".utf8).base64EncodedString()))
        #expect("\(account)" == "OTPAccount(GitHub)")
        var dumped = ""
        dump(account, to: &dumped)
        #expect(!dumped.contains("very secret") && !dumped.contains("11 bytes"))
    }

    @Test("Search finds accounts by any word, without marks")
    func search() throws {
        let accounts = [("Ngân hàng Á Châu", "hung"), ("GitHub", "work@mail.com"), ("GitHub", "home@mail.com")].map {
            OTPAccount(issuer: $0.0, name: $0.1, secret: Data($0.1.utf8))!
        }
        #expect(OTPAccount.filter(accounts, by: "ngan hang").count == 1)
        #expect(OTPAccount.filter(accounts, by: "git ho").map(\.name) == ["home@mail.com"])
        #expect(OTPAccount.filter(accounts, by: " ").count == 3)
    }
}
