import Foundation
import Testing
@testable import CadenceKit

@Suite("SetupStatus")
struct SetupStatusTests {

    @Test func aFreshInstallHasNothingDone() {
        let status = SetupStatus.none
        #expect(status.isUsable == false)
        #expect(status.isComplete == false)
        #expect(status.nextStep == .cli)
    }

    @Test func theRequiredStepsAreTheCliAndTheHooks() {
        #expect(SetupStep.cli.isRequired)
        #expect(SetupStep.gitHooks.isRequired)
        #expect(SetupStep.agentRule.isRequired == false)
        #expect(SetupStep.assistant.isRequired == false)
    }

    @Test func requiredStepsAreOfferedBeforeOptionalOnes() {
        // Agent naming is done but the hooks are not: the hooks come first,
        // because nothing reaches the board without them.
        let status = SetupStatus(completed: [.cli, .agentRule])
        #expect(status.nextStep == .gitHooks)
    }

    @Test func theBoardIsUsableOnceTheRequiredStepsAreDone() {
        let status = SetupStatus(completed: [.cli, .gitHooks])
        #expect(status.isUsable)
        #expect(status.isComplete == false)
        // Still offers what is left, just no longer urgently.
        #expect(status.nextStep == .agentRule)
    }

    @Test func everythingDoneLeavesNothingToOffer() {
        let status = SetupStatus(completed: Set(SetupStep.allCases))
        #expect(status.isComplete)
        #expect(status.isUsable)
        #expect(status.nextStep == nil)
    }

    @Test func theSummaryReflectsTheStage() {
        #expect(SetupStatus.none.summary == "Two minutes to set up.")
        #expect(SetupStatus(completed: Set(SetupStep.allCases)).summary
                == "Cadence is set up.")
    }

    @Test func theSummaryCountsTheOptionalStepsThatRemain() {
        // Counted, not hardcoded: adding a step must not silently make the
        // headline lie.
        let optional = SetupStep.allCases.filter { !$0.isRequired }
        let required = Set(SetupStep.allCases.filter(\.isRequired))
        #expect(SetupStatus(completed: required).summary
                == "Ready. \(optional.count) optional steps left.")

        var allButOne = Set(SetupStep.allCases)
        allButOne.remove(optional[0])
        #expect(SetupStatus(completed: allButOne).summary == "Ready. 1 optional step left.")
    }

    @Test func everyStepExplainsWhatItBuys() {
        // The panel shows these; an unexplained checklist is a chore, not an
        // invitation.
        for step in SetupStep.allCases {
            #expect(step.detail.isEmpty == false)
            #expect(step.title.isEmpty == false)
            #expect(step.actionTitle.isEmpty == false)
        }
    }
}
