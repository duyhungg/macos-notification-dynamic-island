import AppKit
import DynamicNotiCore
import SwiftUI

/// Two-step verification codes: a locked list, and a page that adds accounts from Google Authenticator.
public struct CodesWidget: View {
    @Bindable var coordinator: IslandCoordinator
    @State private var hoveredID: UUID?
    @State private var isEnteringKey = false
    @State private var newName = ""
    @State private var newKey = ""
    @FocusState private var isSearchFocused: Bool

    private var codes: CodesService { coordinator.codes }
    /// Opened with the shortcut: the keyboard chooses, and choosing types the code.
    private var isPicking: Bool { coordinator.codesPicker != nil }

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        Group {
            if codes.isAdding {
                addPage
            } else {
                switch codes.lockState {
                case .empty:
                    message(
                        "key.fill", "No verification codes yet",
                        "Add them from Google Authenticator or any website’s QR code",
                        button: "Add Codes", action: codes.beginAdding
                    )
                case .locked, .unlocking:
                    message(
                        "lock.fill", "Codes are locked", "They stay open for 5 minutes",
                        button: codes.lockState == .unlocking ? "Waiting…" : "Unlock", action: coordinator.unlockCodes
                    )
                    .disabled(codes.lockState == .unlocking)
                case .damaged:
                    VStack(spacing: 7) {
                        Text("The saved codes can’t be read on this Mac")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.white)
                        Text("Add them again from your phone.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.6))
                        IslandConfirmButton(title: "Start Over", confirmTitle: "Start over?", action: codes.startOver)
                    }
                case .unlocked:
                    listPage
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { isSearchFocused = isPicking }
        .onChange(of: isPicking) { _, picking in isSearchFocused = picking }
        .onChange(of: codes.lockState) { _, state in
            if state == .unlocked { isSearchFocused = isPicking }
        }
    }

    private func message(
        _ symbol: String, _ title: String, _ detail: String, button: String, action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.white)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.55))
            blueButton(button, action: action)
                .padding(.top, 2)
        }
    }

    // MARK: - List

    private var listPage: some View {
        let accounts = coordinator.visibleCodeAccounts
        let selection = coordinator.codesPicker?.selection
        return VStack(spacing: 8) {
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))
                    TextField("Search accounts…", text: $coordinator.codesQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white)
                        .focused($isSearchFocused)
                        .onTapGesture { coordinator.dispatch(.clicked) }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())

                if isPicking {
                    Text("↑↓ Select   ↩ Type   \(coordinator.codesQuery.isEmpty ? "1–9" : "⌘1–9")")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .fixedSize()
                } else {
                    iconButton("lock.fill", "Lock now", action: codes.lock)
                    iconButton("plus", "Add codes", action: codes.beginAdding)
                }
            }

            if accounts.isEmpty {
                Text("No matching account")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { timeline in
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 5) {
                                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                                    row(account, index: index, isSelected: index == selection, now: timeline.date)
                                }
                            }
                        }
                        .onChange(of: selection) { _, selected in
                            if let selected, accounts.indices.contains(selected) {
                                proxy.scrollTo(accounts[selected].id)
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(_ account: OTPAccount, index: Int, isSelected: Bool, now: Date) -> some View {
        let isCopied = codes.copiedID == account.id
        // Everything else stays hidden from people looking at the screen
        let isRevealed = isSelected || hoveredID == account.id || isCopied
        return HStack(spacing: 9) {
            if isPicking {
                Text(index < 9 ? "\(index + 1)" : "")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(isSelected ? 0.95 : 0.5))
                    .frame(width: 10)
            }
            names(account)
            Spacer(minLength: 6)
            codeText(account, isRevealed: isRevealed, now: now)
            countdown(account, now: now)

            if !isPicking {
                IslandConfirmButton(title: "Delete", confirmTitle: "Delete?") { codes.delete(id: account.id) }
                    .opacity(hoveredID == account.id ? 1 : 0)
                    .help("Removes it from this Mac only; your phone keeps it")
            }
            blueButton(isCopied ? "Copied" : (isPicking ? "Type" : "Copy")) { choose(account) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            isSelected ? Color.blue.opacity(0.45) : Color.white.opacity(hoveredID == account.id ? 0.14 : 0.065),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture { choose(account) }
        .onHover { inside in
            if inside {
                hoveredID = account.id
            } else if hoveredID == account.id {
                hoveredID = nil
            }
        }
    }

    private func choose(_ account: OTPAccount) {
        if isPicking {
            coordinator.typeCode(of: account)
        } else {
            coordinator.dispatch(.clicked)
            codes.copyCode(of: account)
        }
    }

    private func names(_ account: OTPAccount) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(account.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
            if !account.subtitle.isEmpty {
                Text(account.subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
    }

    private func codeText(_ account: OTPAccount, isRevealed: Bool, now: Date) -> some View {
        Text(isRevealed ? OTPAccount.grouped(account.code(at: now)) : "••• •••")
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(isRevealed ? 1 : 0.4))
            .fixedSize()
            .accessibilityLabel(isRevealed ? account.code(at: now) : "Hidden code")
    }

    private func countdown(_ account: OTPAccount, now: Date) -> some View {
        let remaining = account.secondsRemaining(at: now)
        let tint: Color = remaining <= 5 ? .orange : .white.opacity(0.7)
        return ZStack {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: 2)
            Circle()
                .trim(from: 0, to: remaining / Double(account.period))
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(remaining.rounded(.up)))")
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel("\(Int(remaining)) seconds left")
    }

    // MARK: - Adding

    private var addPage: some View {
        HStack(spacing: 12) {
            cameraBox
                .frame(width: 178)
                .frame(maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                let found = codes.importing?.accounts ?? []
                if isEnteringKey {
                    keyForm
                } else if found.isEmpty {
                    Text("Show the QR code to the camera")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("In Google Authenticator: menu ▸ Transfer accounts ▸ Export accounts. You can also drop a picture of a QR code here.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Compare with your phone, then save")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white)
                    foundList(found)
                }

                if let message = codes.importMessage {
                    Text(message)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.orange)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                addButtons(found: found)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var cameraBox: some View {
        ZStack {
            Color.white.opacity(0.06)
            switch codes.cameraStatus {
            case .running:
                if let session = codes.scanner.session {
                    CameraPreviewRepresentable(session: session)
                        .scaleEffect(x: -1, y: 1)
                }
            case .starting, .askingPermission:
                ProgressView().controlSize(.small)
            case .denied:
                VStack(spacing: 6) {
                    Text("Camera access is off")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            case .unavailable:
                Text("No camera available")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.6))
            case .off:
                Image(systemName: codes.importing?.isComplete == true ? "checkmark.circle.fill" : "qrcode.viewfinder")
                    .font(.system(size: 28))
                    .foregroundStyle(codes.importing?.isComplete == true ? Color.green : Color.white.opacity(0.4))
            }
        }
    }

    private func foundList(_ found: [OTPAccount]) -> some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { timeline in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(found) { account in
                        HStack(spacing: 8) {
                            names(account)
                            Spacer(minLength: 4)
                            codeText(account, isRevealed: true, now: timeline.date)
                            countdown(account, now: timeline.date)
                            Button { codes.discardFound(id: account.id) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.55))
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(IslandButtonStyle())
                            .help("Don’t add this one")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
    }

    private var keyForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Enter a setup key")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.white)
            Group {
                TextField("Name, for example GitHub", text: $newName)
                TextField("Key from the website", text: $newKey)
                    .onSubmit(addKey)
            }
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    @ViewBuilder
    private func addButtons(found: [OTPAccount]) -> some View {
        HStack(spacing: 6) {
            if isEnteringKey {
                grayButton("Back") { closeKeyForm() }
                Spacer(minLength: 0)
                blueButton("Add", action: addKey)
                    .disabled(newName.isEmpty || newKey.isEmpty)
            } else {
                grayButton("Cancel", action: codes.cancelAdding)
                Spacer(minLength: 0)
                Menu {
                    Button("Choose Picture…", action: choosePicture)
                    Button("Paste from Clipboard", action: codes.addFromClipboard)
                    Button("Enter Key…") {
                        isEnteringKey = true
                        coordinator.onKeyFocusRequested?()
                    }
                } label: {
                    Text("Other Ways")
                        .font(.system(size: 11, weight: .semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                if !found.isEmpty {
                    blueButton(found.count == 1 ? "Save 1 Account" : "Save \(found.count) Accounts", action: codes.saveFound)
                }
            }
        }
    }

    private func addKey() {
        guard codes.addManually(name: newName, key: newKey) else { return }
        closeKeyForm()
    }

    private func closeKeyForm() {
        isEnteringKey = false
        newName = ""
        newKey = ""
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            codes.addFromFiles(panel.urls)
        }
    }

    // MARK: - Buttons

    private func blueButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.blue.opacity(0.8), in: Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .fixedSize()
    }

    private func grayButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .fixedSize()
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}
