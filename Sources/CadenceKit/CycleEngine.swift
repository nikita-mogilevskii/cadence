import Foundation

/// Pure date math for the cycle. No state, no side effects.
enum CycleEngine {

    /// Index into `config.weeks` for `today`, or nil when Ready
    /// (uninitialised, before start, or cycle ended).
    static func currentWeekIndex(config: CycleConfig, today: Date, calendar: Calendar) -> Int? {
        guard let start = config.cycleStart else { return nil }
        let from = calendar.startOfDay(for: start)
        let to = calendar.startOfDay(for: today)
        guard let days = calendar.dateComponents([.day], from: from, to: to).day,
              days >= 0 else { return nil }
        let index = days / 7
        return index < config.weeks.count ? index : nil
    }

    /// Midnight of the most recent `weekday` on or before `today` (inclusive).
    static func mostRecentRollover(onOrBefore today: Date, weekday: Int, calendar: Calendar) -> Date {
        let startOfToday = calendar.startOfDay(for: today)
        let todayWeekday = calendar.component(.weekday, from: startOfToday)
        let daysBack = (todayWeekday - weekday + 7) % 7
        return calendar.date(byAdding: .day, value: -daysBack, to: startOfToday)!
    }

    /// Back-computes Week 1's start from "we are currently in week `currentWeek` (1-based)".
    static func cycleStart(currentWeek: Int, rolloverWeekday: Int, today: Date, calendar: Calendar) -> Date {
        let recent = mostRecentRollover(onOrBefore: today, weekday: rolloverWeekday, calendar: calendar)
        return calendar.date(byAdding: .day, value: -(currentWeek - 1) * 7, to: recent)!
    }
}
