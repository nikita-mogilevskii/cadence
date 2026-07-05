import Foundation
import Testing
@testable import CadenceKit

@Suite("CycleConfig model")
struct CycleModelsTests {

    @Test func defaultConfigHasSixMondayWeeksAndNoStart() {
        let config = CycleConfig.default
        #expect(config.weeks.count == 6)
        #expect(config.weeks.map(\.name) == ["Week 1", "Week 2", "Week 3", "Week 4", "Week 5", "Week 6"])
        #expect(config.rolloverWeekday == CycleConfig.monday)
        #expect(config.cycleStart == nil)
    }

    @Test func clampConstants() {
        #expect(CycleConfig.minWeeks == 6)
        #expect(CycleConfig.maxWeeks == 8)
        #expect(CycleConfig.monday == 2)
    }

    @Test func codableRoundtrip() throws {
        var config = CycleConfig.default
        config.weeks[2].name = "Toolup Week"
        config.cycleStart = Date(timeIntervalSince1970: 1_780_000_000)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(CycleConfig.self, from: data)
        #expect(decoded == config)
    }
}
