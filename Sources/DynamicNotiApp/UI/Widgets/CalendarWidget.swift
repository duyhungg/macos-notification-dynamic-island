import AppKit
import DynamicNotiCore
import SwiftUI

/// Upcoming meetings widget powered by EventKit with 1-click Google Meet / Zoom / Teams Join.
public struct CalendarWidget: View {
    @Bindable var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        switch coordinator.calendarAccessState {
        case .notDetermined:
            permissionPrompt(
                title: "Connect macOS Calendar",
                subtitle: "See your next meeting countdown and 1-click Join links.",
                buttonTitle: "Allow Calendar Access"
            ) {
                coordinator.calendarService.requestAccess()
            }

        case .denied:
            permissionPrompt(
                title: "Calendar Access Disabled",
                subtitle: "Enable DynamicNoti in System Settings → Privacy & Security → Calendars.",
                buttonTitle: "Open Privacy Settings"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }

        case .authorized:
            eventsListView
        }
    }

    private var eventsListView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Upcoming Events")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                Spacer()
                Button {
                    coordinator.calendarService.refreshEvents()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Refresh Calendar")
            }

            if coordinator.calendarEvents.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.green.opacity(0.8))
                    Text("No upcoming events in the next 24 hours")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(coordinator.calendarEvents.prefix(3)) { event in
                            eventRow(event: event)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func eventRow(event: CalendarEventItem) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.accentColor.swiftUIColor)
                .frame(width: 3.5, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(Self.timeFormatter.string(from: event.startDate))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                    Text("• \(event.countdownLabel())")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(event.countdownLabel() == "Now" ? Color.green : Color.orange)
                }
            }

            Spacer()

            if let meetingURL = event.meetingURL {
                Button {
                    NSWorkspace.shared.open(meetingURL)
                } label: {
                    Label("Join", systemImage: "video.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Color.green.opacity(0.8), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func permissionPrompt(title: String, subtitle: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 7) {
            Image(systemName: "calendar")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.blue)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.6))
                .multilineTextAlignment(.center)
            Button(action: action) {
                Text(buttonTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.blue, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()
}
