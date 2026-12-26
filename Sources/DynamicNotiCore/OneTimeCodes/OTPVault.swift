import CryptoKit
import Foundation

/// The saved accounts, encrypted for a key that never leaves this Mac's Secure Enclave.
/// Saving needs only the public half; reading asks the Secure Enclave, which asks for Touch ID.
public struct OTPVaultFile: Sendable, Equatable, Codable {
    public enum Failure: Error, Equatable {
        case damaged
    }

    public var version = 1
    /// The Secure Enclave's own encrypted form of the key: useless on any other Mac.
    public var keyBlob: Data
    public var publicKey: Data
    private var ephemeralKey: Data
    private var sealed: Data

    private static let context = Data("com.duyhung.notchspace.codes.v1".utf8)

    public init(accounts: [OTPAccount], keyBlob: Data, publicKey: P256.KeyAgreement.PublicKey) throws {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let ephemeralKey = ephemeral.publicKey.x963Representation
        let key = Self.encryptionKey(
            try ephemeral.sharedSecretFromKeyAgreement(with: publicKey),
            ephemeralKey: ephemeralKey, publicKey: publicKey.x963Representation
        )
        self.keyBlob = keyBlob
        self.publicKey = publicKey.x963Representation
        self.ephemeralKey = ephemeralKey
        sealed = try ChaChaPoly.seal(JSONEncoder().encode(accounts), using: key, authenticating: Self.context).combined
    }

    /// `agree` runs the key agreement with the private key, wherever it lives.
    public func open(agree: (P256.KeyAgreement.PublicKey) throws -> SharedSecret) throws -> [OTPAccount] {
        guard version == 1, let ephemeral = try? P256.KeyAgreement.PublicKey(x963Representation: ephemeralKey) else {
            throw Failure.damaged
        }
        let secret = try agree(ephemeral)
        let key = Self.encryptionKey(secret, ephemeralKey: ephemeralKey, publicKey: publicKey)
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let data = try? ChaChaPoly.open(box, using: key, authenticating: Self.context),
              let accounts = try? JSONDecoder().decode([OTPAccount].self, from: data)
        else { throw Failure.damaged }
        return accounts
    }

    private static func encryptionKey(_ secret: SharedSecret, ephemeralKey: Data, publicKey: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: context, sharedInfo: ephemeralKey + publicKey, outputByteCount: 32
        )
    }
}
