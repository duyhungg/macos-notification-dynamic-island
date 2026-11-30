import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("VietnameseLunarCalendar Tests")
struct VietnameseLunarCalendarTests {

    @Test("Accurately converts major Vietnamese Tet (Lunar New Year) dates in UTC+7")
    func convertsVietnameseTetDates() {
        // 2024-02-10 -> Mùng 1 Tết Giáp Thìn (Ngày Giáp Thìn)
        let tet2024 = VietnameseLunarCalendar.convertSolarToLunar(day: 10, month: 2, year: 2024)
        #expect(tet2024.day == 1)
        #expect(tet2024.month == 1)
        #expect(tet2024.year == 2024)
        #expect(tet2024.isLeapMonth == false)
        #expect(tet2024.yearCanChi == "Giáp Thìn")
        #expect(tet2024.dayCanChi == "Giáp Thìn")
        #expect(tet2024.specialDayName == "Tết Nguyên Đán")

        // 2025-01-29 -> Mùng 1 Tết Ất Tỵ
        let tet2025 = VietnameseLunarCalendar.convertSolarToLunar(day: 29, month: 1, year: 2025)
        #expect(tet2025.day == 1)
        #expect(tet2025.month == 1)
        #expect(tet2025.year == 2025)
        #expect(tet2025.yearCanChi == "Ất Tỵ")

        // 2026-02-17 -> Mùng 1 Tết Bính Ngọ
        let tet2026 = VietnameseLunarCalendar.convertSolarToLunar(day: 17, month: 2, year: 2026)
        #expect(tet2026.day == 1)
        #expect(tet2026.month == 1)
        #expect(tet2026.year == 2026)
        #expect(tet2026.yearCanChi == "Bính Ngọ")

        // 2027-02-06 -> Mùng 1 Tết Đinh Mùi
        let tet2027 = VietnameseLunarCalendar.convertSolarToLunar(day: 6, month: 2, year: 2027)
        #expect(tet2027.day == 1)
        #expect(tet2027.month == 1)
        #expect(tet2027.year == 2027)
        #expect(tet2027.yearCanChi == "Đinh Mùi")
    }

    @Test("Accurately handles Vietnamese Mid-Autumn Festival and leap months")
    func convertsMidAutumnAndLeapMonth() {
        // 2026-09-25 -> 15/08 Âm lịch (Tết Trung Thu 2026)
        let trungThu2026 = VietnameseLunarCalendar.convertSolarToLunar(day: 25, month: 9, year: 2026)
        #expect(trungThu2026.day == 15)
        #expect(trungThu2026.month == 8)
        #expect(trungThu2026.year == 2026)
        #expect(trungThu2026.isLeapMonth == false)
        #expect(trungThu2026.specialDayName == "Tết Trung Thu")

        // 2025-07-25 -> Mùng 1 tháng 6 nhuận năm Ất Tỵ
        let leap2025 = VietnameseLunarCalendar.convertSolarToLunar(day: 25, month: 7, year: 2025)
        #expect(leap2025.day == 1)
        #expect(leap2025.month == 6)
        #expect(leap2025.year == 2025)
        #expect(leap2025.isLeapMonth == true)
        #expect(leap2025.shortDateString == "Mùng 1/6 (Nhuận)")
    }

    @Test("Accurately converts 2026-11-30 to Vietnamese Lunar Date")
    func convertsNov30_2026() {
        let d = VietnameseLunarCalendar.convertSolarToLunar(day: 30, month: 11, year: 2026)
        #expect(d.day == 22)
        #expect(d.month == 10)
        #expect(d.year == 2026)
        #expect(d.yearCanChi == "Bính Ngọ")
    }
}
