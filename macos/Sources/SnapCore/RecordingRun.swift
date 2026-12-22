import Foundation

/// The course of one recording, whatever macOS does: a start that never answers, an error before the start has
/// returned, a second stop, or a film that is never reported closed. `start` returns or throws once, and after a
/// good start `ended` is called once.
@MainActor final class RecordingRun {
    private enum State { case new, starting(CheckedContinuation<Void, Error>), running, stopping, over }
    private var state = State.new
    var ended: (Error?) -> Void = { _ in }
    private let patience: Duration
    init(patience: Duration = .seconds(20)) { self.patience = patience }

    func start(_ work: @escaping @MainActor () async throws -> Void) async throws {
        try await withCheckedThrowingContinuation { wait in
            state = .starting(wait)
            Task { do { try await work() } catch { finished(error) } }
            Task {
                try? await Task.sleep(for: patience)
                if case .starting = state { finished(SnapError("macOS did not start the recording. Try again.")) }
            }
        }
    }

    /// The film is being written.
    func began() {
        guard case .starting(let wait) = state else { return }
        state = .running
        wait.resume()
    }

    /// A second stop only waits with the first.
    func stop(_ work: @escaping @MainActor () async throws -> Void) {
        guard case .running = state else { return }
        state = .stopping
        Task { do { try await work() } catch { finished(error) } }
        Task {
            try? await Task.sleep(for: patience)
            finished(SnapError("macOS did not finish the film."))
        }
    }

    func finished(_ error: Error?) {
        let before = state
        switch before {
        case .new, .over: return
        case .starting(let wait):
            state = .over
            wait.resume(throwing: error ?? SnapError("The recording ended before it began."))
        case .running, .stopping:
            state = .over
            ended(error)
        }
    }
}
