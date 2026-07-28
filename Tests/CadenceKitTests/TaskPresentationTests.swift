import Foundation
import Testing
@testable import CadenceKit

@Suite("TaskPresentation")
struct TaskPresentationTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func task(prState: PRState = .none,
              repoLabel: String = "cadence",
              ticket: String? = nil,
              archivedAt: Date? = nil) -> BoardTask {
        BoardTask(branch: "TRA-1-alpha", repoKey: "/repo/.git", repoLabel: repoLabel,
                  repoPath: "/repo", ticket: ticket, createdAt: t0, lastSeenAt: t0,
                  prState: prState, archivedAt: archivedAt)
    }

    // MARK: age

    @Test func ageUnderAMinuteReadsAsNow() {
        #expect(TaskPresentation.age(from: t0, to: after(30)) == "now")
    }

    @Test func ageInMinutes() {
        #expect(TaskPresentation.age(from: t0, to: after(60)) == "1m")
        #expect(TaskPresentation.age(from: t0, to: after(59 * 60)) == "59m")
    }

    @Test func ageInHours() {
        #expect(TaskPresentation.age(from: t0, to: after(3600)) == "1h")
        #expect(TaskPresentation.age(from: t0, to: after(23 * 3600)) == "23h")
    }

    @Test func ageInDays() {
        #expect(TaskPresentation.age(from: t0, to: after(86_400)) == "1d")
        #expect(TaskPresentation.age(from: t0, to: after(13 * 86_400)) == "13d")
    }

    @Test func ageInWeeks() {
        #expect(TaskPresentation.age(from: t0, to: after(14 * 86_400)) == "2w")
    }

    @Test func futureTimestampsClampToNow() {
        // Clock skew between the hook process and the app must not render "-3h".
        #expect(TaskPresentation.age(from: after(3600), to: t0) == "now")
    }

    // MARK: badge

    @Test func onlyDraftAndArchivedStatesCarryABadge() {
        #expect(TaskPresentation.badge(for: .none) == nil)
        #expect(TaskPresentation.badge(for: .draft(number: 1)) == "draft")
        #expect(TaskPresentation.badge(for: .ready(number: 1)) == "ready")
        #expect(TaskPresentation.badge(for: .merged(number: 1)) == "merged")
        #expect(TaskPresentation.badge(for: .closed(number: 1)) == "closed")
    }

    // MARK: subtitle

    @Test func subtitleIsRepoThenTicketThenAge() {
        let subtitle = TaskPresentation.subtitle(for: task(ticket: "TRA-1234"), now: after(7200))
        #expect(subtitle == "cadence · TRA-1234 · 2h")
    }

    @Test func subtitleOmitsAnAbsentTicket() {
        #expect(TaskPresentation.subtitle(for: task(), now: after(7200)) == "cadence · 2h")
    }

    // MARK: isLive

    @Test func liveMeansNotArchived() {
        #expect(TaskPresentation.isLive(task()))
        #expect(TaskPresentation.isLive(task(archivedAt: t0)) == false)
    }
}
