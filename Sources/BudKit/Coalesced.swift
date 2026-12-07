import Foundation

/// A piece of work that runs one at a time and never piles up: asked for while it runs, it runs
/// once more when the running one finishes, however many times it was asked. Whoever asks waits
/// until a run that started after the ask is done.
@MainActor
public final class Coalesced {
    private let work: @MainActor () async -> Void
    private var running: Task<Void, Never>?
    private var again = false
    /// How many times the work ran, for a test that counts.
    public private(set) var runs = 0

    public init(_ work: @escaping @MainActor () async -> Void) {
        self.work = work
    }

    public func run() async {
        if let running {
            again = true
            await running.value
            return
        }
        let task = Task { @MainActor [self] in
            repeat {
                again = false
                runs += 1
                await work()
            } while again
            running = nil
        }
        running = task
        await task.value
    }
}
