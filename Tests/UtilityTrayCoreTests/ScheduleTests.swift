import XCTest
@testable import UtilityTrayCore

final class ScheduleTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    func testParsesDailyEveryAndCron() {
        XCTAssertEqual(parseSchedule("daily 03:17"), .daily([DayTime(hour: 3, minute: 17)]))
        XCTAssertEqual(parseSchedule("daily 09:00 21:00"), .daily([DayTime(hour: 9, minute: 0), DayTime(hour: 21, minute: 0)]))
        XCTAssertEqual(parseSchedule("every 6h"), .every(minutes: 360))
        XCTAssertEqual(parseSchedule("every 30m"), .every(minutes: 30))
        guard case .cron = parseSchedule("*/15 9-17 * * 1-5") else { return XCTFail("cron") }
    }

    func testRejectsBadSchedules() {
        for bad in ["", "daily", "daily 3:17", "daily 24:00", "every 4m", "every 6", "every 99999999999999999999h",
                    "every 200h", "hourly", "* * * *", "61 * * * *", "* * * * 8", "a b c d e"] {
            XCTAssertNil(parseSchedule(bad), bad)
        }
    }

    func testDescribe() {
        XCTAssertEqual(describeSchedule("daily 03:17"), "daily at 03:17")
        XCTAssertEqual(describeSchedule("daily 09:00 21:00"), "daily at 09:00, 21:00")
        XCTAssertEqual(describeSchedule("every 6h"), "every 6 hours")
        XCTAssertEqual(describeSchedule("every 60m"), "every hour")
        XCTAssertEqual(describeSchedule("every 30m"), "every 30 minutes")
        XCTAssertEqual(describeSchedule("0 3 * * *"), "cron 0 3 * * *")
    }

    func testNeverRunIsDue() {
        XCTAssertTrue(isDue(now: date("2026-12-18 10:00"), lastRun: nil, finished: true, schedule: .every(minutes: 60), calendar: cal))
    }

    func testDailyDueAfterSlotAndCatchUpAfterSleep() {
        let s = Schedule.daily([DayTime(hour: 3, minute: 17)])
        // Ran yesterday at 03:17; now 03:16 today: not yet.
        XCTAssertFalse(isDue(now: date("2026-12-18 03:16"), lastRun: date("2026-12-17 03:17"), finished: true, schedule: s, calendar: cal))
        XCTAssertTrue(isDue(now: date("2026-12-18 03:17"), lastRun: date("2026-12-17 03:17"), finished: true, schedule: s, calendar: cal))
        // Asleep at 03:17, awake at 09:00: catch up once.
        XCTAssertTrue(isDue(now: date("2026-12-18 09:00"), lastRun: date("2026-12-17 03:17"), finished: true, schedule: s, calendar: cal))
        XCTAssertFalse(isDue(now: date("2026-12-18 09:05"), lastRun: date("2026-12-18 09:00"), finished: true, schedule: s, calendar: cal))
    }

    func testEveryDueAfterInterval() {
        let s = Schedule.every(minutes: 30)
        XCTAssertFalse(isDue(now: date("2026-12-18 10:29"), lastRun: date("2026-12-18 10:00"), finished: true, schedule: s, calendar: cal))
        XCTAssertTrue(isDue(now: date("2026-12-18 10:30"), lastRun: date("2026-12-18 10:00"), finished: true, schedule: s, calendar: cal))
    }

    func testUnfinishedOrFutureLastRunIsDue() {
        let s = Schedule.every(minutes: 30)
        XCTAssertTrue(isDue(now: date("2026-12-18 10:01"), lastRun: date("2026-12-18 10:00"), finished: false, schedule: s, calendar: cal))
        XCTAssertTrue(isDue(now: date("2026-12-18 10:01"), lastRun: date("2026-12-19 10:00"), finished: true, schedule: s, calendar: cal))
    }

    func testCronMostRecentSlot() {
        let weekdays9 = parseSchedule("0 9 * * 1-5")!     // 2026-12-18 is a Friday
        XCTAssertEqual(mostRecentSlot(weekdays9, atOrBefore: date("2026-12-18 10:00"), calendar: cal), date("2026-12-18 09:00"))
        XCTAssertEqual(mostRecentSlot(weekdays9, atOrBefore: date("2026-12-20 10:00"), calendar: cal), date("2026-12-18 09:00"))
        let quarter = parseSchedule("*/15 * * * *")!
        XCTAssertEqual(mostRecentSlot(quarter, atOrBefore: date("2026-12-18 10:44"), calendar: cal), date("2026-12-18 10:30"))
        let first = parseSchedule("30 2 1 * *")!
        XCTAssertEqual(mostRecentSlot(first, atOrBefore: date("2026-12-18 10:44"), calendar: cal), date("2026-12-01 02:30"))
        let lists = parseSchedule("5,35 8,20 * * *")!
        XCTAssertEqual(mostRecentSlot(lists, atOrBefore: date("2026-12-18 08:20"), calendar: cal), date("2026-12-18 08:05"))
        XCTAssertEqual(mostRecentSlot(lists, atOrBefore: date("2026-12-18 07:00"), calendar: cal), date("2026-12-17 20:35"))
    }

    func testCronDue() {
        let s = parseSchedule("0 9 * * 1-5")!
        XCTAssertTrue(isDue(now: date("2026-12-18 09:00"), lastRun: date("2026-12-17 09:00"), finished: true, schedule: s, calendar: cal))
        XCTAssertFalse(isDue(now: date("2026-12-20 12:00"), lastRun: date("2026-12-18 09:00"), finished: true, schedule: s, calendar: cal))
    }
}
