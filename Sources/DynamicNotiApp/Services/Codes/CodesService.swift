import AppKit
import CoreImage
import DynamicNotiCore
import Foundation
import Observation

/// Two-step verification codes: locked accounts, unlocking for a few minutes, and adding new ones.
@MainActor
@Observable
public final class CodesService {
    public enum LockState: Equatable {
        case empty, locked, unlocking, unlocked
        /// The saved file cannot be read on this Mac.
        case damaged
    }

    static let unlockedDuration: TimeInterval = 5 * 60

    public private(set) var lockState = LockState.empty
    /// Filled only while unlocked.
    public private(set) var accounts: [OTPAccount] = []
    /// Accounts found but not saved yet; `nil` when nothing is being added.
    public private(set) var importing: OTPImportSession?
    public private(set) var importMessage: String?
    private(set) var cameraStatus = QRCodeScanner.Status.off
    public private(set) var copiedID: UUID?

    public var isAdding: Bool { importing != nil }

    @ObservationIgnored let scanner = QRCodeScanner()
    /// Reopens the tab after the camera question, which takes the click that closes the island.
    @ObservationIgnored var onCameraPermissionGranted: (() -> Void)?
    @ObservationIgnored private let vault: CodesVault
    @ObservationIgnored private var lockTask: Task<Void, Never>?
    @ObservationIgnored private var clearClipboardTask: Task<Void, Never>?
    /// Changes on every lock, so an unlock that finishes late is thrown away.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isShown = false
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(vault: CodesVault = CodesVault()) {
        self.vault = vault
        lockState = vault.exists ? .locked : .empty
        scanner.onStatusChanged = { [weak self] in self?.cameraStatus = $0 }
        scanner.onText = { [weak self] in self?.addFound([$0]) }
        scanner.onPermissionJustGranted = { [weak self] in self?.onCameraPermissionGranted?() }
        lockWhenMacIsLeft()
    }

    // MARK: - Locking

    /// Asks for Touch ID when needed. Returns whether the codes are available now.
    public func unlock() async -> Bool {
        switch lockState {
        case .unlocked: return true
        case .empty, .unlocking, .damaged: return false
        case .locked: break
        }
        lockState = .unlocking
        let started = generation
        let vault = vault
        let result = await Task.detached(priority: .userInitiated) { () -> Result<[OTPAccount], CodesVault.Failure> in
            do throws(CodesVault.Failure) {
                return .success(try vault.load(reason: "show your verification codes"))
            } catch {
                return .failure(error)
            }
        }.value
        guard started == generation else { return false }
        switch result {
        case .success(let accounts):
            self.accounts = accounts
            lockState = .unlocked
            scheduleLock()
            return true
        case .failure(.damaged):
            lockState = .damaged
        case .failure:
            lockState = .locked
        }
        return false
    }

    public func lock() {
        generation += 1
        lockTask?.cancel()
        scanner.stop()
        accounts = []
        importing = nil
        importMessage = nil
        lockState = vault.exists ? .locked : .empty
    }

    private func scheduleLock() {
        lockTask?.cancel()
        lockTask = Task { @MainActor [weak self] in
            repeat {
                try? await Task.sleep(for: .seconds(Self.unlockedDuration))
                guard !Task.isCancelled, let self else { return }
                // Do not throw away accounts that are being added right now
                if self.isAdding, self.isShown { continue }
                self.lock()
                return
            } while !Task.isCancelled
        }
    }

    private func lockWhenMacIsLeft() {
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"))
        ]
        observers = names.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            })
        }
    }

    public func stop() {
        lock()
        observers.forEach { $0.removeObserver($1) }
        observers = []
        clearCopiedCode()
    }

    // MARK: - Adding Accounts

    public func beginAdding() {
        guard lockState == .empty || lockState == .unlocked else { return }
        importing = OTPImportSession()
        importMessage = nil
        scanner.start()
        scheduleLock()
    }

    public func cancelAdding() {
        importing = nil
        importMessage = nil
        scanner.stop()
    }

    /// The camera is on only while the tab is open; accounts already found stay until they are saved or locked away.
    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        guard let importing else { return }
        if !shown {
            scanner.stop()
            if importing.accounts.isEmpty, cameraStatus != .askingPermission { cancelAdding() }
        } else if !importing.isComplete {
            scanner.start()
        }
    }

    func restartCamera() {
        guard isAdding, isShown else { return }
        scanner.start()
    }

    public func addFromFiles(_ urls: [URL]) {
        read {
            urls.flatMap { url in CIImage(contentsOf: url).map(QRCodeReader.texts) ?? [] }
        }
    }

    /// A picture of a QR code, or the `otpauth://` link itself.
    public func addFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            addFromFiles(urls)
        } else if let image = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            read { CIImage(data: image).map(QRCodeReader.texts) ?? [] }
        } else if let text = pasteboard.string(forType: .string) {
            addFound([text])
        } else {
            importMessage = "The clipboard has no QR code."
        }
    }

    /// Returns false when the key is not valid, so the form can stay open.
    public func addManually(name: String, key: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let secret = OTPImport.decodeBase32(key),
              let account = OTPAccount(issuer: name, name: "", secret: secret) else {
            importMessage = "That key is not valid. It has only letters A–Z and digits 2–7."
            return false
        }
        report(importing?.add(account) ?? .notACode)
        return true
    }

    public func discardFound(id: UUID) {
        importing?.remove(id: id)
    }

    /// Adds what was found to the saved accounts.
    public func saveFound() {
        guard let found = importing?.accounts, !found.isEmpty, lockState == .empty || lockState == .unlocked else { return }
        let new = found.filter { account in !accounts.contains { $0.hasSameKey(as: account) } }
        guard store(accounts + new) else { return }
        cancelAdding()
        lockState = .unlocked
        scheduleLock()
    }

    public func delete(id: UUID) {
        guard lockState == .unlocked else { return }
        let remaining = accounts.filter { $0.id != id }
        if remaining.isEmpty {
            vault.delete()
            accounts = []
            lockState = .empty
        } else {
            _ = store(remaining)
        }
    }

    public func startOver() {
        guard lockState == .damaged else { return }
        vault.setAside()
        lock()
    }

    private func store(_ updated: [OTPAccount]) -> Bool {
        do throws(CodesVault.Failure) {
            try vault.save(updated)
            accounts = updated
            return true
        } catch {
            if case .unsupportedMac = error {
                importMessage = "This Mac has no Secure Enclave to keep the keys safe."
            } else {
                importMessage = "Couldn’t save. Nothing was changed."
            }
            return false
        }
    }

    private func read(_ work: @escaping @Sendable () -> [String]) {
        importMessage = "Reading…"
        Task { @MainActor [weak self] in
            let texts = await Task.detached(priority: .userInitiated, operation: work).value
            guard let self, self.isAdding else { return }
            if texts.isEmpty {
                self.importMessage = "No QR code found in that picture."
            } else {
                self.addFound(texts)
            }
        }
    }

    private func addFound(_ texts: [String]) {
        guard isAdding else { return }
        for text in texts {
            if let outcome = importing?.add(text) { report(outcome) }
        }
        if importing?.isComplete == true { scanner.stop() }
    }

    private func report(_ outcome: OTPImportSession.Outcome) {
        guard let importing else { return }
        switch outcome {
        case .added:
            NSSound(named: "Pop")?.play()
            if importing.remainingParts > 0 {
                importMessage = "Code \(importing.totalParts - importing.remainingParts) of \(importing.totalParts) read. Show the next one."
            } else if importing.counterBasedCount + importing.unreadableCount > 0 {
                importMessage = "\(importing.counterBasedCount + importing.unreadableCount) not supported here. Keep using your phone for those."
            } else {
                importMessage = nil
            }
        case .alreadyScanned:
            importMessage = importing.remainingParts > 0
                ? "Already read. Tap Next on your phone and show the next code." : "Already in the list."
        case .nothingUsable:
            importMessage = "That account type is not supported here. Keep using your phone for it."
        case .notACode:
            importMessage = "That is not a verification code setup."
        }
    }

    // MARK: - Copying

    /// Marked as confidential, so clipboard histories skip it, and removed after 30 seconds.
    public func copyCode(of account: OTPAccount) {
        clearClipboardTask?.cancel()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(account.code(at: Date()), forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        copiedChangeCount = pasteboard.changeCount
        copiedID = account.id
        clearClipboardTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.copiedID = nil
            try? await Task.sleep(for: .seconds(28))
            guard !Task.isCancelled else { return }
            self?.clearCopiedCode()
        }
    }

    @ObservationIgnored private var copiedChangeCount: Int?

    private func clearCopiedCode() {
        clearClipboardTask?.cancel()
        copiedID = nil
        // Leave anything copied since then alone
        if let copiedChangeCount, NSPasteboard.general.changeCount == copiedChangeCount {
            NSPasteboard.general.clearContents()
        }
        copiedChangeCount = nil
    }
}
