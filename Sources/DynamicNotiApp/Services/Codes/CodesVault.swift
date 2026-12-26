import CryptoKit
import DynamicNotiCore
import Foundation
import LocalAuthentication

/// The encrypted accounts on disk. Touch ID (or the Mac's password) is enforced by the Secure Enclave,
/// so a copy of the file is useless without this Mac and its owner.
struct CodesVault: Sendable {
    enum Failure: Error {
        case unsupportedMac, cancelled, damaged, notSaved
    }

    static let standardURL = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support"))
        .appendingPathComponent("Notch Space/Codes/accounts.vault")

    var url = standardURL
    /// Off only in tests, which cannot touch the sensor.
    var requiresOwner = true

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Blocks while macOS asks for Touch ID: call it off the main thread.
    func load(reason: String) throws(Failure) -> [OTPAccount] {
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(OTPVaultFile.self, from: data) else {
            throw .damaged
        }
        let context = LAContext()
        context.localizedReason = reason
        guard let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(
            dataRepresentation: file.keyBlob, authenticationContext: context
        ) else { throw .damaged }
        do {
            return try file.open { try key.sharedSecretFromKeyAgreement(with: $0) }
        } catch is OTPVaultFile.Failure {
            throw .damaged
        } catch {
            throw .cancelled
        }
    }

    /// Reuses the existing key, so saving never asks for Touch ID.
    func save(_ accounts: [OTPAccount]) throws(Failure) {
        let folder = url.deletingLastPathComponent()
        do {
            let file: OTPVaultFile
            if exists {
                let old = try JSONDecoder().decode(OTPVaultFile.self, from: Data(contentsOf: url))
                file = try OTPVaultFile(
                    accounts: accounts, keyBlob: old.keyBlob,
                    publicKey: P256.KeyAgreement.PublicKey(x963Representation: old.publicKey)
                )
            } else {
                let key = try makeKey()
                file = try OTPVaultFile(accounts: accounts, keyBlob: key.dataRepresentation, publicKey: key.publicKey)
            }
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try JSONEncoder().encode(file).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            var excluded = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw .notSaved
        }
    }

    func delete() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Keeps an unreadable file next to the new one instead of deleting it.
    func setAside() {
        let old = url.deletingLastPathComponent().appendingPathComponent("unreadable-\(Int(Date().timeIntervalSince1970)).vault")
        try? FileManager.default.moveItem(at: url, to: old)
    }

    private func makeKey() throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        guard SecureEnclave.isAvailable else { throw Failure.unsupportedMac }
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            requiresOwner ? [.privateKeyUsage, .userPresence] : [.privateKeyUsage], nil
        ) else { throw Failure.unsupportedMac }
        return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
    }
}
