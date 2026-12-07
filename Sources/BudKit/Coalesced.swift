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
    /// How many asks are waiting on the run in progress now, folded into the one run after it.
    public private(set) var waiting = 0

    public init(_ work: @escaping @MainActor () async -> Void) {
        self.work = work
    }

    public func run() async {
        if let running {
            again = true
            waiting += 1
            await running.value
            waiting -= 1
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
