import Foundation
import Combine

/// Single source of truth: owns CycleConfig, persists it, and derives
/// everything the UI shows. Recomputes on day change + hourly backstop.
public final class CycleStore: ObservableObject {

    @Published public private(set) var config: CycleConfig {
        didSet { persist() }
    }
    @Published public private(set) var now: Date

    private let defaults: UserDefaults
    private let calendar: Calendar
    private static let storageKey = "cycleConfig.v1"
    private var dayChangeObserver: NSObjectProtocol?
    private var backstopTimer: Timer?

    public init(defaults: UserDefaults = .standard,
                calendar: Calendar = .current,
                now: Date = Date()) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(CycleConfig.self, from: data),
           (CycleConfig.minWeeks...CycleConfig.maxWeeks).contains(decoded.weeks.count),
           (1...7).contains(decoded.rolloverWeekday) {
            self.config = decoded
        } else {
            self.config = .default
        }
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        backstopTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        // didSet does not fire for assignments inside init — persist explicitly so
        // a corrupt or invalid stored blob is overwritten (self-heals on launch).
        persist()
    }

    deinit {
        if let dayChangeObserver {
            NotificationCenter.default.removeObserver(dayChangeObserver)
        }
        backstopTimer?.invalidate()
    }

    // MARK: - Derived state

    public var currentWeekIndex: Int? {
        CycleEngine.currentWeekIndex(config: config, today: now, calendar: calendar)
    }

    public var currentWeekName: String? {
        currentWeekIndex.map { config.weeks[$0].name }
    }

    public var menuBarTitle: String { currentWeekName ?? "Ready" }

    public var positionText: String {
        guard let index = currentWeekIndex else { return "" }
        return "\(index + 1) of \(config.weeks.count)"
    }

    public var isInitialised: Bool { config.cycleStart != nil }
    public var canAddWeek: Bool { config.weeks.count < CycleConfig.maxWeeks }
    public var canRemoveWeek: Bool { config.weeks.count > CycleConfig.minWeeks }

    // MARK: - Mutations

    public func addWeek() {
        guard canAddWeek else { return }
        config.weeks.append(Week(name: "Week \(config.weeks.count + 1)"))
    }

    public func removeLastWeek() {
        guard canRemoveWeek else { return }
        config.weeks.removeLast()
    }

    public func renameWeek(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = config.weeks.firstIndex(where: { $0.id == id }),
              config.weeks[index].name != trimmed else { return }
        config.weeks[index].name = trimmed
    }

    public func startCycle(currentWeekNumber: Int, rolloverWeekday: Int) {
        guard (1...config.weeks.count).contains(currentWeekNumber),
              (1...7).contains(rolloverWeekday) else { return }
        var updated = config
        updated.rolloverWeekday = rolloverWeekday
        updated.cycleStart = CycleEngine.cycleStart(currentWeek: currentWeekNumber,
                                                    rolloverWeekday: rolloverWeekday,
                                                    today: now,
                                                    calendar: calendar)
        config = updated
    }

    /// Re-reads the clock. Called on day change, hourly backstop, and panel open.
    public func refresh() { now = Date() }

    // MARK: - Persistence

    private func persist() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
