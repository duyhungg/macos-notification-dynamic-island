import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("Lunar Reminder Tests")
struct LunarReminderTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = VietnameseLunarCalendar.vietnamTimeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func day(_ date: Date?) -> String? {
        date.map {
            let formatter = DateFormatter()
            formatter.timeZone = VietnameseLunarCalendar.vietnamTimeZone
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: $0)
        }
    }

    @Test("Finds the next solar date of a lunar anniversary")
    func nextDates() {
        let hungKings = LunarAnniversary(title: "Giỗ Tổ", day: 10, month: 3)
        #expect(day(LunarReminderPlanner.nextDate(of: hungKings, from: date(2026, 4, 26))) == "2026-04-26")
        #expect(day(LunarReminderPlanner.nextDate(of: hungKings, from: date(2024, 4, 19))) == "2025-04-07")
        let tet = LunarAnniversary(title: "Tết", day: 1, month: 1)
        #expect(day(LunarReminderPlanner.nextDate(of: tet, from: date(2026, 2, 18))) == "2027-02-06")
    }

    @Test("Ignores leap months and falls back to the 29th in short months")
    func leapAndShortMonths() {
        // 2025 has a leap 6th month (from 25 July); only the regular one counts
        let sixth = LunarAnniversary(title: "Giỗ", day: 10, month: 6)
        #expect(day(LunarReminderPlanner.nextDate(of: sixth, from: date(2025, 7, 1))) == "2025-07-04")
        #expect(day(LunarReminderPlanner.nextDate(of: sixth, from: date(2025, 7, 5))) == "2026-07-23")

        for month in 1...12 {
            let last = LunarAnniversary(title: "Giỗ", day: 30, month: month)
            for year in 2024...2028 {
                guard let next = LunarReminderPlanner.nextDate(of: last, from: date(year, 3, 1)) else {
                    Issue.record("No date for 30/\(month)")
                    continue
                }
                let after = VietnameseLunarCalendar.convert(date: next.addingTimeInterval(36 * 3600))
                #expect(after.day == 1, "30/\(month) must be the last day of its month")
            }
        }
    }

    @Test("Reminds on the day and ahead of it, with a stable id per day")
    func remindersForDay() {
        let anniversary = LunarAnniversary(title: "Giỗ ông", day: 15, month: 8)
        func reminders(_ date: Date, monthly: Bool = true, lead: Int = 1) -> [LunarReminder] {
            LunarReminderPlanner.reminders(
                on: date, includeFirstAndFifteenth: monthly, anniversaries: [anniversary], leadDays: lead
            )
        }
        // Mid-autumn 2026 falls on 25 September
        #expect(reminders(date(2026, 9, 25)).map(\.title) == ["Giỗ ông", "Tết Trung Thu"])
        #expect(reminders(date(2026, 9, 24)).map(\.subtitle).first == "Ngày mai • 15/8 âm lịch")
        #expect(reminders(date(2026, 9, 22), lead: 3).map(\.subtitle).first == "Còn 3 ngày • 15/8 âm lịch")
        #expect(reminders(date(2026, 9, 25), monthly: false, lead: 0).map(\.title) == ["Giỗ ông"])
        #expect(reminders(date(2026, 9, 20)).isEmpty)
        #expect(reminders(date(2026, 9, 25, hour: 8)).map(\.id) == reminders(date(2026, 9, 25, hour: 22)).map(\.id))
        // Leap months still have a 1st and a 15th
        #expect(reminders(date(2025, 7, 25), lead: 0).map(\.title) == ["Mùng 1 tháng 6 nhuận"])
    }
}
