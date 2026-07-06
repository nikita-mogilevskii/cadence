import Foundation
import Testing
@testable import CadenceKit

@Suite("CycleStore", .serialized)
struct CycleStoreTests {

    static let suiteName = "CadenceStoreTests"

    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func freshDefaults() -> UserDefaults {
        let d = UserDefaults(suiteName: Self.suiteName)!
        d.removePersistentDomain(forName: Self.suiteName)
        return d
    }

    func store(defaults: UserDefaults? = nil, now: Date? = nil) -> CycleStore {
        CycleStore(defaults: defaults ?? freshDefaults(),
                   calendar: cal,
                   now: now ?? date(2026, 7, 6))
    }

    @Test func freshStoreIsReady() {
        let s = store()
        #expect(s.config == .default)
        #expect(s.currentWeekIndex == nil)
        #expect(s.menuBarTitle == "Ready")
        #expect(s.isInitialised == false)
    }

    @Test func startCycleShowsPickedWeek() {
        let s = store(now: date(2026, 7, 8)) // Wednesday
        s.startCycle(currentWeekNumber: 3, rolloverWeekday: CycleConfig.monday)
        #expect(s.currentWeekIndex == 2)
        #expect(s.menuBarTitle == "Week 3")
        #expect(s.positionText == "3 of 6")
        #expect(s.config.cycleStart == date(2026, 6, 22))
    }

    @Test func startCycleRejectsOutOfRangeInput() {
        let s = store()
        s.startCycle(currentWeekNumber: 9, rolloverWeekday: CycleConfig.monday)
        #expect(s.isInitialised == false)
        s.startCycle(currentWeekNumber: 1, rolloverWeekday: 0)
        #expect(s.isInitialised == false)
    }

    @Test func addAndRemoveClampBetween6And8() {
        let s = store()
        #expect(s.canRemoveWeek == false)      // at 6
        s.removeLastWeek()
        #expect(s.config.weeks.count == 6)     // no-op below min
        s.addWeek()
        s.addWeek()
        #expect(s.config.weeks.count == 8)
        #expect(s.config.weeks[7].name == "Week 8")
        #expect(s.canAddWeek == false)         // at 8
        s.addWeek()
        #expect(s.config.weeks.count == 8)     // no-op above max
        s.removeLastWeek()
        #expect(s.config.weeks.count == 7)
    }

    @Test func renameWeekTrimsAndIgnoresEmpty() {
        let s = store()
        let id = s.config.weeks[2].id
        s.renameWeek(id: id, to: "  Toolup Week  ")
        #expect(s.config.weeks[2].name == "Toolup Week")
        s.renameWeek(id: id, to: "   ")
        #expect(s.config.weeks[2].name == "Toolup Week") // unchanged
    }

    @Test func renamedCurrentWeekShowsInTitle() {
        let s = store()
        s.startCycle(currentWeekNumber: 3, rolloverWeekday: CycleConfig.monday)
        s.renameWeek(id: s.config.weeks[2].id, to: "Toolup Week")
        #expect(s.menuBarTitle == "Toolup Week")
    }

    @Test func persistsAcrossInstances() {
        let defaults = freshDefaults()
        let a = store(defaults: defaults)
        a.startCycle(currentWeekNumber: 2, rolloverWeekday: CycleConfig.monday)
        a.renameWeek(id: a.config.weeks[0].id, to: "Kickoff")
        let b = store(defaults: defaults)
        #expect(b.config == a.config)
    }

    @Test func corruptPersistedDataFallsBackToDefault() {
        let defaults = freshDefaults()
        defaults.set(Data("not json".utf8), forKey: "cycleConfig.v1")
        let s = store(defaults: defaults)
        #expect(s.config == .default)
    }

    @Test func endedCycleReadsReady() {
        // initialise a cycle on Jul 6, then read it 42 days later (past 6 weeks)
        let defaults = freshDefaults()
        let early = CycleStore(defaults: defaults, calendar: cal, now: date(2026, 7, 6))
        early.startCycle(currentWeekNumber: 1, rolloverWeekday: CycleConfig.monday)
        let late = CycleStore(defaults: defaults, calendar: cal, now: date(2026, 8, 17))
        #expect(late.menuBarTitle == "Ready")
    }

    @Test func invalidButDecodableConfigFallsBackToDefault() {
        let defaults = freshDefaults()
        let invalid = CycleConfig(weeks: [], rolloverWeekday: 0)
        defaults.set(try! JSONEncoder().encode(invalid), forKey: "cycleConfig.v1")
        let s = store(defaults: defaults)
        #expect(s.config == .default)
    }

    @Test func corruptDataIsRewrittenOnInit() {
        let defaults = freshDefaults()
        defaults.set(Data("junk".utf8), forKey: "cycleConfig.v1")
        _ = store(defaults: defaults)
        let data = defaults.data(forKey: "cycleConfig.v1")
        let decoded = data.flatMap { try? JSONDecoder().decode(CycleConfig.self, from: $0) }
        #expect(decoded == .default)
    }
}
