import Foundation

public struct DayTime: Equatable {
    public var hour: Int
    public var minute: Int
    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }
}

/// A 5-field cron expression, expanded to the values each field allows.
public struct CronSpec: Equatable {
    public var minutes: Set<Int>
    public var hours: Set<Int>
    public var days: Set<Int>
    public var months: Set<Int>
    /// 0 = Sunday ... 6 = Saturday.
    public var weekdays: Set<Int>
    /// Whether day-of-month / day-of-week were "*": when both are restricted, either may match (cron's rule).
    public var anyDay: Bool
    public var anyWeekday: Bool
}

public enum Schedule: Equatable {
    case daily([DayTime])
    case every(minutes: Int)
    case cron(CronSpec)
}

public let minimumEveryMinutes = 5
public let maximumEveryMinutes = 7 * 24 * 60

/// "daily HH:MM [HH:MM ...]", "every N(m|h)" (5 minutes to 7 days), or a 5-field cron expression.
public func parseSchedule(_ text: String) -> Schedule? {
    let w = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    guard let first = w.first else { return nil }
    switch first {
    case "daily":
        guard w.count >= 2 else { return nil }
        var times: [DayTime] = []
        for x in w[1...] {
            let hm = x.split(separator: ":", omittingEmptySubsequences: false)
            guard hm.count == 2, hm[0].count == 2, hm[1].count == 2, let h = Int(hm[0]), let m = Int(hm[1]),
                  (0...23).contains(h), (0...59).contains(m) else { return nil }
            times.append(DayTime(hour: h, minute: m))
        }
        return .daily(times)
    case "every":
        guard w.count == 2, let unit = w[1].last, unit == "m" || unit == "h" else { return nil }
        let digits = w[1].dropLast()
        // At most 6 digits: a huge number is rejected, not an overflow.
        guard !digits.isEmpty, digits.count <= 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(digits) else { return nil }
        let minutes = unit == "h" ? n * 60 : n
        guard (minimumEveryMinutes...maximumEveryMinutes).contains(minutes) else { return nil }
        return .every(minutes: minutes)
    default:
        return parseCron(w).map(Schedule.cron)
    }
}

private func parseCronField(_ s: String, _ range: ClosedRange<Int>) -> Set<Int>? {
    var out = Set<Int>()
    for part in s.split(separator: ",", omittingEmptySubsequences: false) {
        let stepSplit = part.split(separator: "/", omittingEmptySubsequences: false)
        guard stepSplit.count <= 2, let base = stepSplit.first, !base.isEmpty else { return nil }
        var step = 1
        if stepSplit.count == 2 {
            guard let s = Int(stepSplit[1]), s > 0 else { return nil }
            step = s
        }
        var lo: Int, hi: Int
        if base == "*" {
            (lo, hi) = (range.lowerBound, range.upperBound)
        } else {
            let ends = base.split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count <= 2, let a = Int(ends[0]) else { return nil }
            lo = a
            hi = a
            if ends.count == 2 {
                guard let b = Int(ends[1]) else { return nil }
                hi = b
            } else if stepSplit.count == 2 {
                hi = range.upperBound   // "5/15" means from 5, every 15
            }
        }
        guard range.contains(lo), range.contains(hi), lo <= hi else { return nil }
        for v in stride(from: lo, through: hi, by: step) { out.insert(v) }
    }
    return out.isEmpty ? nil : out
}

private func parseCron(_ w: [String]) -> CronSpec? {
    guard w.count == 5,
          let minutes = parseCronField(w[0], 0...59), let hours = parseCronField(w[1], 0...23),
          let days = parseCronField(w[2], 1...31), let months = parseCronField(w[3], 1...12),
          let weekdays = parseCronField(w[4], 0...7) else { return nil }
    return CronSpec(minutes: minutes, hours: hours, days: days, months: months,
                    weekdays: Set(weekdays.map { $0 % 7 }), anyDay: w[2] == "*", anyWeekday: w[4] == "*")
}

/// "daily at 03:17", "every 6 hours", "every hour", "every 30 minutes", "cron 0 3 * * *"; the text itself if invalid.
public func describeSchedule(_ text: String) -> String {
    switch parseSchedule(text) {
    case .daily(let times):
        return "daily at " + times.map { String(format: "%02d:%02d", $0.hour, $0.minute) }.joined(separator: ", ")
    case .every(let m):
        if m == 60 { return "every hour" }
        if m % 60 == 0 { return "every \(m / 60) hours" }
        return "every \(m) minutes"
    case .cron:
        return "cron " + text.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    case nil:
        return text
    }
}

/// The latest scheduled moment that is not after `now` (daily and cron; nil for `every`, or none in 5 years).
public func mostRecentSlot(_ schedule: Schedule, atOrBefore now: Date, calendar: Calendar) -> Date? {
    switch schedule {
    case .every:
        return nil
    case .daily(let times):
        return times.map { t -> Date in
            let today = calendar.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: now)!
            if today <= now { return today }
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
            return calendar.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: yesterday)!
        }.max()
    case .cron(let c):
        let hours = c.hours.sorted(by: >), minutes = c.minutes.sorted(by: >)
        for back in 0..<(366 * 5) {
            guard let day = calendar.date(byAdding: .day, value: -back, to: now) else { return nil }
            let parts = calendar.dateComponents([.month, .day, .weekday], from: day)
            guard c.months.contains(parts.month!) else { continue }
            let dom = c.days.contains(parts.day!), dow = c.weekdays.contains(parts.weekday! - 1)
            let dayMatches = (c.anyDay || c.anyWeekday) ? (dom && dow) : (dom || dow)
            guard dayMatches else { continue }
            for h in hours {
                for m in minutes {
                    if let slot = calendar.date(bySettingHour: h, minute: m, second: 0, of: day), slot <= now { return slot }
                }
            }
        }
        return nil
    }
}

/// Whether a job should start now. Never run: yes. A run that started but never finished (crash, power loss),
/// or a last run in the future (the clock was wrong): yes. Daily and cron: the last run started before the
/// latest scheduled moment, so a moment missed while asleep is caught up once. Every N: N minutes have passed.
public func isDue(now: Date, lastRun: Date?, finished: Bool, schedule: Schedule, calendar: Calendar) -> Bool {
    guard let last = lastRun else { return true }
    if !finished || last > now { return true }
    switch schedule {
    case .every(let m):
        return now.timeIntervalSince(last) >= TimeInterval(m * 60)
    case .daily, .cron:
        guard let slot = mostRecentSlot(schedule, atOrBefore: now, calendar: calendar) else { return false }
        return last < slot
    }
}
