import CryptoKit
import Foundation

/// One two-step verification account that produces time-based codes (RFC 6238).
public struct OTPAccount: Sendable, Equatable, Identifiable, Codable {
    public enum Algorithm: String, Sendable, Codable {
        case sha1, sha256, sha512, md5
    }

    public var id: UUID
    public var issuer: String
    public var name: String
    public var secret: Data
    public var algorithm: Algorithm
    public var digits: Int
    public var period: Int

    /// `nil` when the values cannot produce a code.
    public init?(
        id: UUID = UUID(),
        issuer: String,
        name: String,
        secret: Data,
        algorithm: Algorithm = .sha1,
        digits: Int = 6,
        period: Int = 30
    ) {
        guard !secret.isEmpty, (6...8).contains(digits), (1...3600).contains(period) else { return nil }
        self.id = id
        self.issuer = issuer
        self.name = name
        self.secret = secret
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
    }

    public var title: String { issuer.isEmpty ? (name.isEmpty ? "Account" : name) : issuer }
    public var subtitle: String { issuer.isEmpty ? "" : name }

    public func code(at date: Date) -> String {
        var counter = UInt64(max(0, date.timeIntervalSince1970) / Double(period)).bigEndian
        let message = withUnsafeBytes(of: &counter) { Data($0) }
        let key = SymmetricKey(data: secret)
        let hash: [UInt8]
        switch algorithm {
        case .sha1: hash = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: hash = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: hash = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        case .md5: hash = Array(HMAC<Insecure.MD5>.authenticationCode(for: message, using: key))
        }
        // MD5 is only 16 bytes long, so its last possible offset has to be wrapped
        let offset = min(Int(hash[hash.count - 1] & 0x0F), hash.count - 4)
        let value = hash[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let modulus = (0..<digits).reduce(UInt32(1)) { result, _ in result * 10 }
        let text = String(value % modulus)
        return String(repeating: "0", count: digits - text.count) + text
    }

    /// Seconds until the current code is replaced.
    public func secondsRemaining(at date: Date) -> TimeInterval {
        Double(period) - max(0, date.timeIntervalSince1970).truncatingRemainder(dividingBy: Double(period))
    }

    /// How long to wait so the code does not expire while it is being entered.
    public func delayForFreshCode(at date: Date, minimumRemaining: TimeInterval = 3) -> TimeInterval {
        let remaining = secondsRemaining(at: date)
        return remaining < minimumRemaining ? remaining + 0.05 : 0
    }

    /// "123 456", easier to read and compare.
    public static func grouped(_ code: String) -> String {
        let middle = code.index(code.startIndex, offsetBy: (code.count + 1) / 2)
        return code[..<middle] + " " + code[middle...]
    }

    /// Whether both produce the same codes, whatever they are called.
    public func hasSameKey(as other: OTPAccount) -> Bool {
        secret == other.secret && algorithm == other.algorithm && digits == other.digits && period == other.period
    }

    public static func filter(_ accounts: [OTPAccount], by query: String) -> [OTPAccount] {
        let words = ClipboardHistoryStore.searchKey(query).split(separator: " ")
        guard !words.isEmpty else { return accounts }
        return accounts.filter { account in
            let text = ClipboardHistoryStore.searchKey(account.issuer + " " + account.name)
            return words.allSatisfy { text.contains($0) }
        }
    }
}

/// Keeps the secret out of logs and error messages.
extension OTPAccount: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "OTPAccount(\(title))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["title": title]) }
}
