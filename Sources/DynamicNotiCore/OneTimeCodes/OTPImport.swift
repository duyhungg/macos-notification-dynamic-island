import Foundation

/// Reads the text of setup QR codes and of the codes Google Authenticator shows under "Transfer accounts".
public enum OTPImport {
    public struct Batch: Sendable, Equatable {
        public var id: Int32
        public var index: Int
        public var count: Int
    }

    public struct Payload: Sendable, Equatable {
        public var accounts: [OTPAccount] = []
        /// Accounts whose codes count up on each use; using them in two places would break them.
        public var counterBasedCount = 0
        public var unreadableCount = 0
        /// Set when Google Authenticator split the export over several QR codes.
        public var batch: Batch?
    }

    /// `nil` when the text is not a two-step verification code at all.
    public static func parse(_ text: String) -> Payload? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: text) else { return nil }
        switch components.scheme?.lowercased() {
        case "otpauth": return parseSetup(components)
        case "otpauth-migration": return parseMigration(components)
        default: return nil
        }
    }

    /// Letters A–Z and digits 2–7, as shown by websites; spaces, dashes and case do not matter.
    public static func decodeBase32(_ text: String) -> Data? {
        var result = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for character in text.uppercased().unicodeScalars where character != "=" {
            let value: UInt32
            switch character {
            case "A"..."Z": value = character.value - 65
            case "2"..."7": value = character.value - 50 + 26
            case " ", "-", "\t", "\n", "\r", "\u{A0}": continue
            default: return nil
            }
            buffer = (buffer << 5 | value) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                result.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
            }
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - otpauth://totp/Issuer:name?secret=…

    private static func parseSetup(_ components: URLComponents) -> Payload {
        var payload = Payload()
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name.lowercased()] = item.value
        }
        if components.host?.lowercased() == "hotp" {
            payload.counterBasedCount = 1
            return payload
        }
        let label = splitLabel(String(components.path.drop { $0 == "/" }), issuer: query["issuer"] ?? "")
        guard components.host?.lowercased() == "totp",
              let secret = decodeBase32(query["secret"] ?? ""),
              let algorithm = OTPAccount.Algorithm(rawValue: (query["algorithm"] ?? "sha1").lowercased()),
              let digits = Int(query["digits"] ?? "6"),
              let period = Int(query["period"] ?? "30"),
              let account = OTPAccount(
                  issuer: label.issuer, name: label.name, secret: secret,
                  algorithm: algorithm, digits: digits, period: period
              )
        else {
            payload.unreadableCount = 1
            return payload
        }
        payload.accounts = [account]
        return payload
    }

    /// "GitHub:me" carries the issuer inside the name.
    private static func splitLabel(_ label: String, issuer: String) -> (issuer: String, name: String) {
        let parts = label.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, issuer.isEmpty || parts[0].lowercased() == issuer.lowercased() else {
            return (issuer, label.trimmingCharacters(in: .whitespaces))
        }
        return (issuer.isEmpty ? parts[0] : issuer, parts[1])
    }

    // MARK: - otpauth-migration://offline?data=…

    private static func parseMigration(_ components: URLComponents) -> Payload? {
        // A "+" that was not percent-encoded may arrive as a space
        guard let value = components.queryItems?.first(where: { $0.name == "data" })?.value?
            .replacingOccurrences(of: " ", with: "+"),
              let data = Data(base64Encoded: value.padding(
                  toLength: (value.count + 3) / 4 * 4, withPad: "=", startingAt: 0
              )),
              let fields = ProtobufFields(data)
        else { return nil }

        var payload = Payload()
        var batch = Batch(id: 0, index: 0, count: 1)
        for (number, value) in fields.values {
            switch (number, value) {
            case (1, .bytes(let bytes)): readAccount(bytes, into: &payload)
            case (3, .number(let count)): batch.count = Int(clamping: count)
            case (4, .number(let index)): batch.index = Int(clamping: index)
            case (5, .number(let id)): batch.id = Int32(truncatingIfNeeded: id)
            default: break
            }
        }
        if batch.count > 1, batch.count <= 100, (0..<batch.count).contains(batch.index) {
            payload.batch = batch
        }
        return payload
    }

    private static func readAccount(_ data: Data, into payload: inout Payload) {
        guard let fields = ProtobufFields(data) else {
            payload.unreadableCount += 1
            return
        }
        var secret = Data(), name = "", issuer = ""
        var algorithm: OTPAccount.Algorithm? = .sha1
        var digits: Int? = 6
        var isCounterBased = false
        for (number, value) in fields.values {
            switch (number, value) {
            case (1, .bytes(let bytes)): secret = bytes
            case (2, .bytes(let bytes)): name = String(decoding: bytes, as: UTF8.self)
            case (3, .bytes(let bytes)): issuer = String(decoding: bytes, as: UTF8.self)
            case (4, .number(let value)): algorithm = [0: .sha1, 1: .sha1, 2: .sha256, 3: .sha512, 4: .md5][value]
            case (5, .number(let value)): digits = [0: 6, 1: 6, 2: 8][value]
            case (6, .number(let value)): isCounterBased = value == 1
            default: break
            }
        }
        if isCounterBased {
            payload.counterBasedCount += 1
            return
        }
        let label = splitLabel(name, issuer: issuer)
        guard let algorithm, let digits, let account = OTPAccount(
            issuer: label.issuer, name: label.name, secret: secret, algorithm: algorithm, digits: digits
        ) else {
            payload.unreadableCount += 1
            return
        }
        payload.accounts.append(account)
    }
}

/// Collects accounts while the user shows one QR code after another, before anything is saved.
public struct OTPImportSession: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case added(Int)
        case alreadyScanned
        case nothingUsable
        case notACode
    }

    public private(set) var accounts: [OTPAccount] = []
    public private(set) var counterBasedCount = 0
    public private(set) var unreadableCount = 0
    private var batch: OTPImport.Batch?
    private var scannedParts: Set<Int> = []

    public init() {}

    public var totalParts: Int { batch?.count ?? 1 }
    public var remainingParts: Int { batch.map { $0.count - scannedParts.count } ?? 0 }
    public var isComplete: Bool { !accounts.isEmpty && remainingParts == 0 }

    public mutating func add(_ text: String) -> Outcome {
        guard let payload = OTPImport.parse(text) else { return .notACode }
        if let part = payload.batch {
            if part.id != batch?.id || part.count != batch?.count {
                batch = part
                scannedParts = []
            }
            guard scannedParts.insert(part.index).inserted else { return .alreadyScanned }
        }
        let new = payload.accounts.filter { account in !accounts.contains { $0.hasSameKey(as: account) } }
        guard !new.isEmpty || payload.accounts.isEmpty else { return .alreadyScanned }
        counterBasedCount += payload.counterBasedCount
        unreadableCount += payload.unreadableCount
        accounts += new
        return new.isEmpty ? .nothingUsable : .added(new.count)
    }

    public mutating func add(_ account: OTPAccount) -> Outcome {
        guard !accounts.contains(where: { $0.hasSameKey(as: account) }) else { return .alreadyScanned }
        accounts.append(account)
        return .added(1)
    }

    public mutating func remove(id: UUID) {
        accounts.removeAll { $0.id == id }
    }
}

/// The two Protocol Buffers field kinds Google Authenticator uses; `nil` for damaged data.
private struct ProtobufFields {
    enum Value {
        case number(UInt64)
        case bytes(Data)
    }

    var values: [(Int, Value)] = []

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        var position = 0

        func readNumber() -> UInt64? {
            var result: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 70, by: 7) {
                guard position < bytes.count else { return nil }
                let byte = bytes[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
            }
            return nil
        }

        while position < bytes.count {
            guard let tag = readNumber() else { return nil }
            let number = Int(clamping: tag >> 3)
            switch tag & 7 {
            case 0:
                guard let value = readNumber() else { return nil }
                values.append((number, .number(value)))
            case 2:
                guard let length = readNumber(), length <= UInt64(bytes.count - position) else { return nil }
                values.append((number, .bytes(Data(bytes[position..<position + Int(length)]))))
                position += Int(length)
            case 1, 5:
                position += tag & 7 == 1 ? 8 : 4
                guard position <= bytes.count else { return nil }
            default:
                return nil
            }
        }
    }
}
