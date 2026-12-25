import Darwin
import Foundation
import Security

/// Accepts commands only from the app this helper was installed by.
/// The app's code requirement is stored in the root-owned LaunchDaemon plist at install time.
struct PeerVerifier: Sendable {
    let requirementText: String

    /// Checks the process on the other end of a connected Unix socket.
    /// The audit token identifies that exact process, so a reused pid cannot pass for it.
    func isTrusted(clientFD: Int32) -> Bool {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(clientFD, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
              length == socklen_t(MemoryLayout<audit_token_t>.size) else { return false }

        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        var code: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
