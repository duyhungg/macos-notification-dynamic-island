import AppKit
import DynamicNotiCore
import SwiftUI

/// Dual-pane Calendar dashboard featuring:
/// - Left: Live International (Gregorian) Date + Vietnamese Lunar Date (Âm lịch Việt Nam UTC+7, Can Chi, holidays)
/// - Right: EventKit upcoming meetings with 1-click Google Meet / Zoom / Teams Join.
public struct CalendarWidget: View {
    @Bindable var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(spacing: 12) {
                dualDateCard(now: context.date)
                    .frame(width: 178)

                eventsPane(now: context.date)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Left Pane: International Solar + Vietnamese Lunar Date

    private func dualDateCard(now: Date) -> some View {
        let lunar = VietnameseLunarCalendar.convert(date: now)
        let dayNum = Self.dayNumberFormatter.string(from: now)
        let weekdayIntl = Self.weekdayFormatter.string(from: now).uppercased()
        let monthYearIntl = Self.monthYearFormatter.string(from: now)
        let isoDate = Self.isoFormatter.string(from: now)

        return VStack(alignment: .leading, spacing: 0) {
            // International Solar Date
            HStack(alignment: .center, spacing: 10) {
                Text(dayNum)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)

                VStack(alignment: .leading, spacing: 1) {
                    Text(weekdayIntl)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color.red.opacity(0.95))
                        .lineLimit(1)
                    Text(monthYearIntl)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineLimit(1)
                    Text(isoDate)
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }
            .padding(.bottom, 8)

            Divider()
                .background(Color.white.opacity(0.10))

            // Vietnamese Lunar Date (Âm lịch Việt Nam)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.yellow)
                    Text("ÂM LỊCH VN")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Color.yellow.opacity(0.9))
                    Spacer(minLength: 2)
                    if let holiday = lunar.specialDayName {
                        Text(holiday)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.yellow, in: Capsule())
                            .lineLimit(1)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(lunar.shortDateString)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Text("(\(lunar.yearCanChi))")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.orange.opacity(0.9))
                        .lineLimit(1)
                }

                Text("Ngày \(lunar.dayCanChi)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .lineLimit(1)
            }
            .padding(.top, 7)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
                )
        )
    }

    // MARK: - Right Pane: Upcoming Events

    @ViewBuilder
    private func eventsPane(now: Date) -> some View {
        switch coordinator.calendarAccessState {
        case .notDetermined:
            permissionPrompt(
                title: "Connect macOS Calendar",
                subtitle: "See upcoming meetings & 1-click Join links.",
                buttonTitle: "Allow Calendar Access"
            ) {
                coordinator.calendarService.requestAccess()
            }

        case .denied:
            permissionPrompt(
                title: "Calendar Access Disabled",
                subtitle: "Enable DynamicNoti in Privacy & Security → Calendars.",
                buttonTitle: "Open Privacy Settings"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }

        case .authorized:
            eventsListView(now: now)
        }
    }

    private func eventsListView(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Upcoming Events")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                Spacer()
                Button {
                    coordinator.calendarService.refreshEvents()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Refresh Calendar")
            }

            if coordinator.calendarEvents.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.green.opacity(0.85))
                    Text("No upcoming events")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                    Text("Your schedule is clear for the next 24h")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.48))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(coordinator.calendarEvents.prefix(3)) { event in
                            eventRow(event: event, now: now)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func eventRow(event: CalendarEventItem, now: Date) -> some View {
        let countdown = event.countdownLabel(from: now)
        return HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.accentColor.swiftUIColor)
                .frame(width: 3, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(Self.timeFormatter.string(from: event.startDate))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.58))
                    Text("• \(countdown)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(countdown == "Now" ? Color.green : Color.orange)
                }
            }

            Spacer(minLength: 4)

            if let meetingURL = event.meetingURL {
                Button {
                    NSWorkspace.shared.open(meetingURL)
                } label: {
                    Label("Join", systemImage: "video.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.82), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func permissionPrompt(title: String, subtitle: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.blue)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Button(action: action) {
                Text(buttonTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.blue, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Formatters

    private static let dayNumberFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd"
        return df
    }()

    private static let weekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEEE"
        return df
    }()

    private static let monthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM yyyy"
        return df
    }()

    private static let isoFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy"
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()
}
