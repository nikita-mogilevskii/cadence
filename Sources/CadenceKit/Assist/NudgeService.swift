import Foundation

public enum NudgeSchedule {
    /// One automatic run per day. Token spend has to be predictable.
    public static let interval: TimeInterval = 86_400

    public static func shouldRefresh(lastGeneratedAt: Date?, now: Date) -> Bool {
        guard let lastGeneratedAt else { return true }
        let elapsed = now.timeIntervalSince(lastGeneratedAt)
        // A negative elapsed means a clock moved. Do not treat that as due, or
        // skew becomes a spend loop.
        return elapsed >= interval
    }
}

/// Generates the assistant nudge and names anything the agents missed.
public final class NudgeService {

    /// How long an agent gets to name its own task before we do it for them.
    public static let unnamedGrace: TimeInterval = 600
    private static let checkInterval: TimeInterval = 900

    private let file: BoardFile
    private let assistant: AssistantProvider?
    private let repo: RepoProbing
    private let queue = DispatchQueue(label: "com.nikita.cadence.nudge")
    private var timer: Timer?

    public init(file: BoardFile = BoardFile(),
                assistant: AssistantProvider? = FallbackAssistant.standard(),
                repo: RepoProbing = GitRepoProbe()) {
        self.file = file
        self.assistant = assistant
        self.repo = repo
    }

    deinit { timer?.invalidate() }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            self?.workInBackground()
        }
        workInBackground()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func workInBackground() {
        queue.async { [weak self] in
            guard let self else { return }
            _ = autoname()
            _ = refreshIfDue()
        }
    }

    /// Unnamed, still live, and past the grace period.
    public static func tasksNeedingNames(_ tasks: [BoardTask], now: Date) -> [BoardTask] {
        tasks.filter { task in
            task.name == nil
                && task.archivedAt == nil
                && now.timeIntervalSince(task.createdAt) >= unnamedGrace
        }
    }

    /// Names whatever the hook and the rule did not. Returns how many landed.
    @discardableResult
    public func autoname() -> Int {
        guard let assistant else { return 0 }
        let now = Date()
        let candidates = Self.tasksNeedingNames(file.read().tasks, now: now)
        var named = 0
        for task in candidates {
            let subjects = (try? repo.recentSubjects(branch: task.branch, limit: 5,
                                                     in: URL(fileURLWithPath: task.repoPath))) ?? []
            let prompt = NudgePrompt.namingPrompt(branch: task.branch,
                                                  repoLabel: task.repoLabel,
                                                  recentSubjects: subjects)
            guard let raw = try? assistant.respond(to: prompt),
                  let name = NudgePrompt.sanitizeName(raw) else { continue }
            // Re-check under the lock: an agent may have named it while the
            // model was thinking, and the agent's name is the better one.
            do {
                let after = try file.mutate { board in
                    guard let index = board.tasks.firstIndex(where: { $0.id == task.id }),
                          board.tasks[index].name == nil else { return }
                    board.tasks[index].name = name
                }
                // Count what actually landed, not what we asked for: the write
                // can fail, and the agent may have won the race.
                if after.tasks.first(where: { $0.id == task.id })?.name == name {
                    named += 1
                }
            } catch {
                continue
            }
        }
        return named
    }

    @discardableResult
    public func refreshIfDue() -> Bool {
        guard NudgeSchedule.shouldRefresh(lastGeneratedAt: file.read().nudge?.generatedAt,
                                          now: Date()) else { return false }
        return refreshNow()
    }

    /// Generates a nudge now. Returns false when nothing usable came back, in
    /// which case the previous nudge is left exactly as it was - a stale read
    /// beats a blank panel.
    @discardableResult
    public func refreshNow() -> Bool {
        guard let assistant else { return false }
        let board = file.read()
        let prompt = NudgePrompt.build(for: board, now: Date())
        guard let raw = try? assistant.respond(to: prompt),
              let text = NudgePrompt.sanitize(raw) else { return false }
        let provider = (assistant as? FallbackAssistant)?.lastProviderName ?? assistant.name
        do {
            try file.mutate { current in
                current.nudge = Nudge(text: text, generatedAt: Date(), provider: provider)
            }
        } catch {
            return false
        }
        return true
    }
}
