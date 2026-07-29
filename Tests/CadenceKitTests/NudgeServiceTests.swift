import Foundation
import Testing
@testable import CadenceKit

@Suite("NudgeSchedule")
struct NudgeScheduleTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test func aBoardThatHasNeverRunIsDue() {
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: nil, now: t0))
    }

    @Test func withinADayIsNotDue() {
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: t0, now: after(3600)) == false)
    }

    @Test func pastADayIsDue() {
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: t0, now: after(86_401)))
    }

    @Test func aFutureTimestampIsNotDue() {
        // Clock skew must not turn into a token spend loop.
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: after(3600), now: t0) == false)
    }
}

@Suite("NudgeService.naming")
struct NudgeServiceNamingTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func task(name: String?, createdAt: Date, archivedAt: Date? = nil) -> BoardTask {
        BoardTask(name: name, branch: "TRA-1-alpha", repoKey: "/repo/.git",
                  repoLabel: "repo", repoPath: "/repo", createdAt: createdAt,
                  lastSeenAt: createdAt, archivedAt: archivedAt)
    }

    @Test func aFreshUnnamedTaskIsLeftForTheAgent() {
        // The hook and the rule get first refusal; the backstop only covers
        // what they missed.
        let tasks = [task(name: nil, createdAt: t0)]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(60)).isEmpty)
    }

    @Test func anUnnamedTaskPastTheGraceIsPickedUp() {
        let tasks = [task(name: nil, createdAt: t0)]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(11 * 60)).count == 1)
    }

    @Test func namedTasksAreNeverTouched() {
        let tasks = [task(name: "Widget Dashboard", createdAt: t0)]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(86_400)).isEmpty)
    }

    @Test func archivedTasksAreNotWorthNaming() {
        let tasks = [task(name: nil, createdAt: t0, archivedAt: after(60))]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(11 * 60)).isEmpty)
    }
}
