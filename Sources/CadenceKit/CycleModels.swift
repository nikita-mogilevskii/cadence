import Foundation

public struct Week: Codable, Identifiable, Equatable {
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public struct CycleConfig: Codable, Equatable {
    public var weeks: [Week]
    public var rolloverWeekday: Int   // Calendar weekday number: 1 = Sunday ... 7 = Saturday
    public var cycleStart: Date?      // midnight of Week 1's rollover day; nil = uninitialised

    public static let minWeeks = 6
    public static let maxWeeks = 8
    public static let monday = 2

    public init(weeks: [Week],
                rolloverWeekday: Int = CycleConfig.monday,
                cycleStart: Date? = nil) {
        self.weeks = weeks
        self.rolloverWeekday = rolloverWeekday
        self.cycleStart = cycleStart
    }

    public static let `default`: CycleConfig = {
        CycleConfig(weeks: (1...minWeeks).map { Week(name: "Week \($0)") })
    }()
}
