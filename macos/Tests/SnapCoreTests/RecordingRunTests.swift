import Testing
@testable import SnapCore

@MainActor @Suite struct RecordingRunTests {
    let run = RecordingRun(patience: .milliseconds(150))
    final class Log { var ends: [String] = [] }
    let log = Log()
    init() { run.ended = { [log] in log.ends.append($0?.localizedDescription ?? "good") } }

    private func hang() async throws { try await Task.sleep(for: .seconds(60)) }
    private func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

    @Test func aStartThatNeverAnswersFails() async {
        await #expect(throws: SnapError.self) { try await run.start(hang) }
        run.began()
        await settle()
        #expect(log.ends.isEmpty)
    }

    @Test func anErrorDuringTheStartFailsItAtOnce() async {
        await #expect(throws: SnapError("broken")) { try await run.start { self.run.finished(SnapError("broken")); self.run.began() } }
        run.stop {}
        await settle()
        #expect(log.ends.isEmpty)
    }

    @Test func stoppingTwiceIsStoppingOnce() async throws {
        try await run.start { self.run.began() }
        run.stop {}
        run.stop { throw SnapError("already stopping") }
        try await Task.sleep(for: .milliseconds(30))
        #expect(log.ends.isEmpty)
        run.finished(nil)
        await settle()
        #expect(log.ends == ["good"])
    }

    @Test func aStopThatHangsStillEnds() async throws {
        try await run.start { self.run.began() }
        run.stop(hang)
        await settle()
        #expect(log.ends.count == 1 && log.ends != ["good"])
    }

    @Test func anErrorWhileRecordingEndsItOnce() async throws {
        try await run.start { self.run.began() }
        run.finished(SnapError("screen lost"))
        run.finished(nil)
        #expect(log.ends == ["screen lost"])
    }
}
