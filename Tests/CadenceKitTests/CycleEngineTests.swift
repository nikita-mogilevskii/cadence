import Foundation
import Testing
@testable import CadenceKit

@Suite("CycleEngine")
struct CycleEngineTests {

    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func config(weekCount: Int = 6, start: Date?) -> CycleConfig {
        CycleConfig(weeks: (1...weekCount).map { Week(name: "Week \($0)") },
                    rolloverWeekday: CycleConfig.monday,
                    cycleStart: start)
    }

    // MARK: currentWeekIndex

    @Test func nilStartMeansReady() {
        #expect(CycleEngine.currentWeekIndex(config: config(start: nil),
                                             today: date(2026, 7, 6), calendar: cal) == nil)
    }

    @Test func startDayIsWeekZero() {
        let start = date(2026, 7, 6)
        #expect(CycleEngine.currentWeekIndex(config: config(start: start),
                                             today: start, calendar: cal) == 0)
    }

    @Test func daySixStillWeekZero_daySevenIsWeekOne() {
        let start = date(2026, 7, 6)
        #expect(CycleEngine.currentWeekIndex(config: config(start: start),
                                             today: date(2026, 7, 12), calendar: cal) == 0)
        #expect(CycleEngine.currentWeekIndex(config: config(start: start),
                                             today: date(2026, 7, 13), calendar: cal) == 1)
    }

    @Test func lastDayOfSixWeekCycle_thenReady() {
        let start = date(2026, 7, 6)
        // day 41 = last day of week 6 (index 5); day 42 = cycle over
        #expect(CycleEngine.currentWeekIndex(config: config(start: start),
                                             today: date(2026, 8, 16), calendar: cal) == 5)
        #expect(CycleEngine.currentWeekIndex(config: config(start: start),
                                             today: date(2026, 8, 17), calendar: cal) == nil)
    }

    @Test func todayBeforeStartIsReady() {
        let start = date(2026, 7, 6)
        #expect(CycleEngine.currentWeekIndex(config: config(start: start),
                                             today: date(2026, 7, 5), calendar: cal) == nil)
    }

    @Test func addingSeventhWeekRevivesEndedCycle() {
        let start = date(2026, 7, 6)
        let ended = date(2026, 8, 17) // day 42 — beyond 6 weeks
        #expect(CycleEngine.currentWeekIndex(config: config(weekCount: 6, start: start),
                                             today: ended, calendar: cal) == nil)
        #expect(CycleEngine.currentWeekIndex(config: config(weekCount: 7, start: start),
                                             today: ended, calendar: cal) == 6)
    }

    // MARK: mostRecentRollover

    @Test func rolloverIsInclusiveOfToday() {
        // 2026-07-06 is a Monday; asking for Monday returns the same day
        #expect(CycleEngine.mostRecentRollover(onOrBefore: date(2026, 7, 6),
                                               weekday: CycleConfig.monday,
                                               calendar: cal) == date(2026, 7, 6))
    }

    @Test func rolloverLooksBackWithinWeek() {
        // Wed 2026-07-08 -> most recent Monday is 2026-07-06
        #expect(CycleEngine.mostRecentRollover(onOrBefore: date(2026, 7, 8),
                                               weekday: CycleConfig.monday,
                                               calendar: cal) == date(2026, 7, 6))
    }

    @Test func rolloverWrapsToPreviousWeek() {
        // Sun 2026-07-05 is earlier in the week than Monday: the most recent
        // Monday is 6 days back -> Mon 2026-06-29 (exercises the +7 wraparound)
        #expect(CycleEngine.mostRecentRollover(onOrBefore: date(2026, 7, 5),
                                               weekday: CycleConfig.monday,
                                               calendar: cal) == date(2026, 6, 29))
    }

    // MARK: cycleStart back-computation

    @Test func backComputesStartFromCurrentWeek() {
        // On Wed 2026-07-08, "we are in week 3", Monday rollover
        // -> this week's Monday = Jul 6, minus 2 weeks -> Mon Jun 22
        let start = CycleEngine.cycleStart(currentWeek: 3,
                                           rolloverWeekday: CycleConfig.monday,
                                           today: date(2026, 7, 8), calendar: cal)
        #expect(start == date(2026, 6, 22))
    }

    @Test func backComputeWeekOneOnRolloverDayIsToday() {
        let start = CycleEngine.cycleStart(currentWeek: 1,
                                           rolloverWeekday: CycleConfig.monday,
                                           today: date(2026, 7, 6), calendar: cal)
        #expect(start == date(2026, 7, 6))
    }
}
