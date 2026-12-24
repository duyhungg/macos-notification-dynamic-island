import AppKit
import DynamicNotiCore
import SwiftUI

/// Multi-mode Calendar dashboard featuring:
/// - Left: Live International (Gregorian) Date + Vietnamese Lunar Date (Âm lịch Việt Nam UTC+7, Can Chi, holidays)
/// - Right: Switchable between Upcoming Meetings (EventKit), Event Countdowns (Tết/Holidays/Custom), and World Clock.
public struct CalendarWidget: View {
    private enum SubMode: String, CaseIterable {
        case events = "Events"
        case countdowns = "Countdowns"
        case worldClock = "World Clock"
    }

    @Bindable var coordinator: IslandCoordinator
    @State private var subMode: SubMode = .events
    @State private var isAddingCountdown = false
    @State private var newEventTitle = ""
    @State private var newEventDate = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(spacing: 12) {
                dualDateCard(now: context.date)
                    .frame(width: 176)

                VStack(spacing: 7) {
                    subModeSwitcher

                    Group {
                        switch subMode {
                        case .events:
                            eventsPane(now: context.date)
                        case .countdowns:
                            countdownsPane(now: context.date)
                        case .worldClock:
                            worldClockPane(now: context.date)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var subModeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(SubMode.allCases, id: \.self) { mode in
                Button {
                    isAddingCountdown = false
                    subMode = mode
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(subMode == mode ? Color.black : Color.white.opacity(0.68))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(subMode == mode ? Color.white : Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(IslandButtonStyle())
            }

            Spacer()

            if subMode == .events && coordinator.calendarAccessState == .authorized {
                Button {
                    coordinator.calendarService.refreshEvents()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(IslandButtonStyle())
                .help("Refresh Calendar")
            } else if subMode == .countdowns {
                Button {
                    coordinator.dispatch(.clicked)
                    isAddingCountdown.toggle()
                } label: {
                    Label(isAddingCountdown ? "Back" : "Add", systemImage: isAddingCountdown ? "chevron.left" : "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.blue.opacity(0.75), in: Capsule())
                }
                .buttonStyle(IslandButtonStyle())
            }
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

    // MARK: - Right Mode 1: Upcoming Events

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
                subtitle: "Enable Notch Space in Privacy & Security → Calendars.",
                buttonTitle: "Open Privacy Settings"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }

        case .authorized:
            if coordinator.calendarEvents.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.green.opacity(0.85))
                    Text("No upcoming events")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                    Text("Clear schedule for the next 24h")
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
    }

    private func eventRow(event: CalendarEventItem, now: Date) -> some View {
        let countdown = event.countdownLabel(from: now)
        return HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.accentColor.swiftUIColor)
                .frame(width: 3, height: 24)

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
                .buttonStyle(IslandButtonStyle())
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Right Mode 2: Vietnamese Lunar Milestones & Custom Countdowns

    @ViewBuilder
    private func countdownsPane(now: Date) -> some View {
        if isAddingCountdown {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Event title (e.g. Project Deadline)…", text: $newEventTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    DatePicker("Date", selection: $newEventDate, in: Date()..., displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.small)
                    Spacer()
                    Button("Save Event") {
                        coordinator.countdownStore.addCustom(title: newEventTitle, targetDate: newEventDate)
                        newEventTitle = ""
                        isAddingCountdown = false
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.blue, in: Capsule())
                    .buttonStyle(IslandButtonStyle())
                    .disabled(newEventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            let items = coordinator.countdownItems.isEmpty
                ? coordinator.countdownStore.allCountdowns(from: now)
                : coordinator.countdownItems
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.symbolName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(item.accentColor.swiftUIColor)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                                Text(Self.isoFormatter.string(from: item.targetDate))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Color.white.opacity(0.45))
                            }

                            Spacer()

                            Text(item.badgeText(from: now))
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(item.accentColor.swiftUIColor, in: Capsule())

                            if !item.isSystemMilestone {
                                Button {
                                    coordinator.countdownStore.removeCustom(id: item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                }
                                .buttonStyle(IslandButtonStyle())
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - Right Mode 3: World Clock

    private func worldClockPane(now: Date) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 5) {
                ForEach(WorldClockCity.defaults) { city in
                    let daytime = city.isDaytime(at: now)
                    HStack(spacing: 8) {
                        Text(city.flagEmoji)
                            .font(.system(size: 13))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(city.cityName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                            Text(city.offsetLabel(at: now))
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.white.opacity(0.48))
                        }

                        Spacer()

                        Image(systemName: daytime ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(daytime ? Color.yellow : Color.indigo)

                        Text(city.formattedTime(at: now))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.white)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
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
            .buttonStyle(IslandButtonStyle())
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
