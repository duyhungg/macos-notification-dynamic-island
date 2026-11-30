import DynamicNotiCore
@preconcurrency import EventKit
import Foundation

/// EventKit-powered upcoming meeting monitor with automatic video-call link detection
/// (Google Meet, Zoom, Microsoft Teams, Webex, FaceTime).
@MainActor
public final class CalendarService {
    public enum AccessState: Equatable {
        case notDetermined
        case authorized
        case denied
    }

    public var onEventsChanged: (([CalendarEventItem]) -> Void)?
    public var onAccessStateChanged: ((AccessState) -> Void)?
    public var onPermissionJustGranted: (() -> Void)?

    public private(set) var events: [CalendarEventItem] = []
    public private(set) var accessState: AccessState = .notDetermined

    private let store = EKEventStore()
    private var storeObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?

    public init() {}

    public func start() {
        syncAuthorizationState()
        if accessState == .authorized {
            beginObserving()
            refreshEvents()
        }
    }

    public func stop() {
        if let obs = storeObserver {
            NotificationCenter.default.removeObserver(obs)
            storeObserver = nil
        }
        refreshTask?.cancel()
        refreshTask = nil
    }

    public func requestAccess() {
        let eventStore = store
        Task { @MainActor [weak self] in
            let granted = await Self.requestFullAccessOffActor(store: eventStore)
            guard let self else { return }
            self.accessState = granted ? .authorized : .denied
            self.onAccessStateChanged?(self.accessState)
            if granted {
                self.beginObserving()
                self.refreshEvents()
                self.onPermissionJustGranted?()
            }
        }
    }

    /// Runs outside @MainActor so Swift 6 does not inject a MainActor runtime assertion
    /// into EventKit's background XPC completion queue.
    private nonisolated static func requestFullAccessOffActor(store: EKEventStore) async -> Bool {
        await withCheckedContinuation { continuation in
            store.requestFullAccessToEvents { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    public func refreshEvents() {
        guard accessState == .authorized else { return }

        let now = Date()
        let end = now.addingTimeInterval(24 * 3600)
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: end, calendars: nil)
        let ekEvents = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(5)

        let mapped: [CalendarEventItem] = ekEvents.map { ev in
            let meetingURL = Self.extractMeetingURL(from: [ev.url?.absoluteString, ev.location, ev.notes])
            let rgb = Self.rgbColor(from: ev.calendar.cgColor)
            return CalendarEventItem(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: ev.title ?? "Untitled Event",
                startDate: ev.startDate,
                endDate: ev.endDate,
                meetingURL: meetingURL,
                location: ev.location,
                accentColor: rgb
            )
        }

        events = mapped
        onEventsChanged?(mapped)
    }

    private func syncAuthorizationState() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            accessState = .authorized
        case .denied, .restricted, .writeOnly:
            accessState = .denied
        case .notDetermined:
            accessState = .notDetermined
        @unknown default:
            accessState = .notDetermined
        }
        onAccessStateChanged?(accessState)
    }

    private func beginObserving() {
        if storeObserver == nil {
            storeObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: store,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshEvents()
                }
            }
        }

        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                guard !Task.isCancelled else { break }
                self?.refreshEvents()
            }
        }
    }

    private static func extractMeetingURL(from candidates: [String?]) -> URL? {
        let patterns = [
            "https://meet\\.google\\.com/[a-zA-Z0-9\\-]+",
            "https://[a-zA-Z0-9\\.]*zoom\\.us/j/[0-9a-zA-Z\\?=&_\\-]+",
            "https://teams\\.microsoft\\.com/l/meetup-join/[^\\s\"<>]+",
            "https://[a-zA-Z0-9\\.]*webex\\.com/[^\\s\"<>]+",
            "https://facetime\\.apple\\.com/join[^\\s\"<>]+"
        ]

        let combined = candidates.compactMap { $0 }.joined(separator: "\n")
        guard !combined.isEmpty else { return nil }

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: combined, range: NSRange(combined.startIndex..., in: combined)),
               let range = Range(match.range, in: combined),
               let url = URL(string: String(combined[range])) {
                return url
            }
        }
        return nil
    }

    private static func rgbColor(from cgColor: CGColor?) -> IslandColor {
        guard let cgColor,
              let converted = cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
              let components = converted.components,
              components.count >= 3 else {
            return .accentBlue
        }
        return IslandColor(red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]))
    }
}
