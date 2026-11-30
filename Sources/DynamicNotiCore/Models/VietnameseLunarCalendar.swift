import Foundation

public struct VietnameseLunarDate: Sendable, Equatable {
    public let day: Int
    public let month: Int
    public let year: Int
    public let isLeapMonth: Bool
    public let yearCanChi: String
    public let monthCanChi: String
    public let dayCanChi: String
    public let specialDayName: String?

    public init(
        day: Int,
        month: Int,
        year: Int,
        isLeapMonth: Bool,
        yearCanChi: String,
        monthCanChi: String,
        dayCanChi: String,
        specialDayName: String? = nil
    ) {
        self.day = day
        self.month = month
        self.year = year
        self.isLeapMonth = isLeapMonth
        self.yearCanChi = yearCanChi
        self.monthCanChi = monthCanChi
        self.dayCanChi = dayCanChi
        self.specialDayName = specialDayName
    }

    public var shortDateString: String {
        let dayStr = day <= 10 ? "Mùng \(day)" : "\(day)"
        let leapSuffix = isLeapMonth ? " (Nhuận)" : ""
        return "\(dayStr)/\(month)\(leapSuffix)"
    }

    public var numericDateString: String {
        let leapSuffix = isLeapMonth ? " nhuận" : ""
        return String(format: "%02d/%02d%@", day, month, leapSuffix)
    }
}

/// Astronomically accurate Vietnamese Lunar Calendar (Âm lịch Việt Nam, UTC+7)
/// based on Jean Meeus / Hồ Ngọc Đức algorithms.
public enum VietnameseLunarCalendar {
    public static let vietnamTimeZoneOffset: Double = 7.0
    public static let vietnamTimeZone = TimeZone(secondsFromGMT: 7 * 3600) ?? .current

    private static let can = ["Giáp", "Ất", "Bính", "Đinh", "Mậu", "Kỷ", "Canh", "Tân", "Nhâm", "Quý"]
    private static let chi = ["Tý", "Sửu", "Dần", "Mão", "Thìn", "Tỵ", "Ngọ", "Mùi", "Thân", "Dậu", "Tuất", "Hợi"]

    /// Converts a `Date` in Vietnam local calendar (UTC+7) to its exact Vietnamese Lunar Date.
    public static func convert(date: Date, timeZone: TimeZone = vietnamTimeZone) -> VietnameseLunarDate {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        let comps = gregorian.dateComponents([.day, .month, .year], from: date)
        let dd = comps.day ?? 1
        let mm = comps.month ?? 1
        let yy = comps.year ?? 2026
        let tzHours = Double(timeZone.secondsFromGMT(for: date)) / 3600.0
        return convertSolarToLunar(day: dd, month: mm, year: yy, timeZoneOffset: tzHours)
    }

    public static func convertSolarToLunar(
        day dd: Int,
        month mm: Int,
        year yy: Int,
        timeZoneOffset: Double = vietnamTimeZoneOffset
    ) -> VietnameseLunarDate {
        let dayNumber = jdFromDate(dd: dd, mm: mm, yy: yy)
        let k = Int(floor((Double(dayNumber) - 2415021.076998695) / 29.530588853))
        var monthStart = getNewMoonDay(k: k + 1, timeZone: timeZoneOffset)
        if monthStart > dayNumber {
            monthStart = getNewMoonDay(k: k, timeZone: timeZoneOffset)
        }

        var a11 = getLunarMonth11(yy: yy, timeZone: timeZoneOffset)
        var b11 = a11
        let lunarYear: Int
        if a11 >= monthStart {
            lunarYear = yy
            a11 = getLunarMonth11(yy: yy - 1, timeZone: timeZoneOffset)
        } else {
            lunarYear = yy + 1
            b11 = getLunarMonth11(yy: yy + 1, timeZone: timeZoneOffset)
        }

        let lunarDay = dayNumber - monthStart + 1
        let diff = Int(floor(Double(monthStart - a11) / 29.0))
        var lunarLeap = false
        var lunarMonth = diff + 11

        if b11 - a11 > 365 {
            let leapMonthDiff = getLeapMonthOffset(a11: a11, timeZone: timeZoneOffset)
            if diff >= leapMonthDiff {
                lunarMonth = diff + 10
                if diff == leapMonthDiff {
                    lunarLeap = true
                }
            }
        }

        if lunarMonth > 12 {
            lunarMonth -= 12
        }
        let adjustedYear = (lunarMonth >= 11 && diff < 4) ? (lunarYear - 1) : lunarYear

        let yearCanChi = "\(can[positiveMod(adjustedYear + 6, 10)]) \(chi[positiveMod(adjustedYear + 8, 12)])"
        let monthCanIdx = positiveMod(adjustedYear * 12 + lunarMonth + 3, 10)
        let monthChiIdx = positiveMod(lunarMonth + 1, 12)
        let monthCanChi = "\(can[monthCanIdx]) \(chi[monthChiIdx])"
        let dayCanChi = "\(can[positiveMod(dayNumber + 9, 10)]) \(chi[positiveMod(dayNumber + 1, 12)])"

        let special = specialHoliday(day: lunarDay, month: lunarMonth, isLeap: lunarLeap)

        return VietnameseLunarDate(
            day: lunarDay,
            month: lunarMonth,
            year: adjustedYear,
            isLeapMonth: lunarLeap,
            yearCanChi: yearCanChi,
            monthCanChi: monthCanChi,
            dayCanChi: dayCanChi,
            specialDayName: special
        )
    }

    private static func specialHoliday(day: Int, month: Int, isLeap: Bool) -> String? {
        guard !isLeap else { return nil }
        switch (month, day) {
        case (1, 1): return "Tết Nguyên Đán"
        case (1, 2): return "Mùng 2 Tết"
        case (1, 3): return "Mùng 3 Tết"
        case (1, 15): return "Rằm Tháng Giêng"
        case (3, 10): return "Giỗ Tổ Hùng Vương"
        case (4, 15): return "Lễ Phật Đản"
        case (5, 5): return "Tết Đoan Ngọ"
        case (7, 15): return "Lễ Vu Lan"
        case (8, 15): return "Tết Trung Thu"
        case (12, 23): return "Ông Công Ông Táo"
        default:
            if day == 1 { return "Ngày Mùng 1" }
            if day == 15 { return "Ngày Rằm" }
            return nil
        }
    }

    // MARK: - Astronomical Core (Jean Meeus / Hồ Ngọc Đức)

    public static func jdFromDate(dd: Int, mm: Int, yy: Int) -> Int {
        let a = (14 - mm) / 12
        let y = yy + 4800 - a
        let m = mm + 12 * a - 3
        var jd = dd + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
        if jd < 2299161 {
            jd = dd + (153 * m + 2) / 5 + 365 * y + y / 4 - 32083
        }
        return jd
    }

    private static func newMoon(k: Int) -> Double {
        let kd = Double(k)
        let T = kd / 1236.85
        let T2 = T * T
        let T3 = T2 * T
        let dr = Double.pi / 180.0

        var jd1 = 2415020.75933 + 29.53058868 * kd + 0.0001178 * T2 - 0.000000155 * T3
        jd1 += 0.00033 * sin((166.56 + 132.87 * T - 0.009173 * T2) * dr)

        let M = 359.2242 + 29.10535608 * kd - 0.0000333 * T2 - 0.00000347 * T3
        let Mpr = 306.0253 + 385.81691806 * kd + 0.0107306 * T2 + 0.00001236 * T3
        let F = 21.2964 + 390.67050646 * kd - 0.0016528 * T2 - 0.00000239 * T3

        var C1 = (0.1734 - 0.000393 * T) * sin(M * dr) + 0.0021 * sin(2 * dr * M)
        C1 = C1 - 0.4068 * sin(Mpr * dr) + 0.0161 * sin(dr * 2 * Mpr)
        C1 = C1 - 0.0004 * sin(dr * 3 * Mpr)
        C1 = C1 + 0.0104 * sin(dr * 2 * F) - 0.0051 * sin(dr * (M + Mpr))
        C1 = C1 - 0.0074 * sin(dr * (M - Mpr)) + 0.0004 * sin(dr * (2 * F + M))
        C1 = C1 - 0.0004 * sin(dr * (2 * F - M)) - 0.0006 * sin(dr * (2 * F + Mpr))
        C1 = C1 + 0.0010 * sin(dr * (2 * F - Mpr)) + 0.0005 * sin(dr * (2 * Mpr + M))

        let deltat: Double
        if T < -11 {
            deltat = 0.001 + 0.000839 * T + 0.0002261 * T2 - 0.00000845 * T3 - 0.000000081 * T * T3
        } else {
            deltat = -0.000278 + 0.000265 * T + 0.000262 * T2
        }

        return jd1 + C1 - deltat
    }

    private static func getNewMoonDay(k: Int, timeZone: Double) -> Int {
        Int(floor(newMoon(k: k) + 0.5 + timeZone / 24.0))
    }

    private static func sunLongitude(jdn: Double) -> Double {
        let T = (jdn - 2451545.0) / 36525.0
        let T2 = T * T
        let dr = Double.pi / 180.0
        let M = 357.52910 + 35999.05030 * T - 0.0001559 * T2 - 0.00000048 * T * T2
        let L0 = 280.46645 + 36000.76983 * T + 0.0003032 * T2

        var DL = (1.914600 - 0.004817 * T - 0.000014 * T2) * sin(dr * M)
        DL += (0.019993 - 0.000101 * T) * sin(dr * 2 * M) + 0.000290 * sin(dr * 3 * M)

        var L = (L0 + DL) * dr
        L = L - Double.pi * 2.0 * floor(L / (Double.pi * 2.0))
        return L
    }

    private static func getSunLongitude(dayNumber: Int, timeZone: Double) -> Int {
        Int(floor(sunLongitude(jdn: Double(dayNumber) - 0.5 - timeZone / 24.0) / Double.pi * 6.0))
    }

    private static func getLunarMonth11(yy: Int, timeZone: Double) -> Int {
        let off = jdFromDate(dd: 31, mm: 12, yy: yy) - 2415021
        let k = Int(floor(Double(off) / 29.530588853))
        var nm = getNewMoonDay(k: k, timeZone: timeZone)
        let sunLong = getSunLongitude(dayNumber: nm, timeZone: timeZone)
        if sunLong >= 9 {
            nm = getNewMoonDay(k: k - 1, timeZone: timeZone)
        }
        return nm
    }

    private static func getLeapMonthOffset(a11: Int, timeZone: Double) -> Int {
        let k = Int(floor((Double(a11) - 2415021.076998695) / 29.530588853 + 0.5))
        var last = 0
        var i = 1
        var arc = getSunLongitude(dayNumber: getNewMoonDay(k: k + i, timeZone: timeZone), timeZone: timeZone)
        repeat {
            last = arc
            i += 1
            arc = getSunLongitude(dayNumber: getNewMoonDay(k: k + i, timeZone: timeZone), timeZone: timeZone)
        } while arc != last && i < 14
        return i - 1
    }

    private static func positiveMod(_ a: Int, _ n: Int) -> Int {
        let r = a % n
        return r >= 0 ? r : r + n
    }
}
