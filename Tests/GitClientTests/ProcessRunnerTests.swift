import Foundation
import Testing
@testable import GitClient

@Suite struct ProcessRunnerTests {
    private func sh(_ script: String, timeout: TimeInterval = 10) async throws -> CommandResult {
        try await ProcessRunner().run("/bin/sh", ["-c", script], timeout: timeout)
    }

    @Test func outputErrorsAndExitCodeComeBackApart() async throws {
        let result = try await sh("echo out; echo err >&2; exit 3")
        #expect(result.exitCode == 3)
        #expect(String(decoding: result.stdout, as: UTF8.self) == "out\n")
        #expect(result.stderr == "err\n")
    }

    @Test func outputLargerThanAPipeDoesNotHang() async throws {
        let result = try await sh("head -c 1000000 /dev/zero; head -c 1000000 /dev/zero >&2")
        #expect(result.stdout.count == 1_000_000)
        #expect(result.stderr.utf8.count == 1_000_000)
    }

    @Test func aSlowCommandIsStopped() async {
        let start = ContinuousClock.now
        await #expect(throws: CommandError.timedOut) { try await sh("exec sleep 20", timeout: 1) }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test(arguments: [0, -5, .nan, 0.2] as [TimeInterval])
    func aTimeLimitUnderOneSecondIsOneSecond(timeout: TimeInterval) async {
        let start = ContinuousClock.now
        await #expect(throws: CommandError.timedOut) { try await sh("exec sleep 3", timeout: timeout) }
        #expect(ContinuousClock.now - start >= .milliseconds(950))
    }

    /// Apart from the others: before the rule, it stopped the whole test run.
    @Test func minusInfinityIsOneSecondToo() async {
        let start = ContinuousClock.now
        await #expect(throws: CommandError.timedOut) { try await sh("exec sleep 3", timeout: -.infinity) }
        #expect(ContinuousClock.now - start >= .milliseconds(950))
    }

    @Test func anInfiniteTimeoutLetsTheCommandFinish() async throws {
        let result = try await sh("echo done", timeout: .infinity)
        #expect(String(decoding: result.stdout, as: UTF8.self) == "done\n")
    }

    @Test func cancellingTheTaskStopsTheCommand() async {
        let start = ContinuousClock.now
        let task = Task { try await sh("exec sleep 20", timeout: 30) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// An attempt to start this command would end with another error.
    @Test func aTaskThatIsAlreadyCancelledStartsNothing() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ProcessRunner().run("/no/such/command", [], timeout: .infinity)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func aCommandThatLeavesAChildRunningStillReturns() async throws {
        let start = ContinuousClock.now
        let result = try await sh("sleep 10 & echo done")
        #expect(String(decoding: result.stdout, as: UTF8.self) == "done\n")
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// The session of the command, asked while it runs: the command writes down its process ID, then waits a second.
    private func sessionOfACommand(run by: ProcessRunner) async throws -> (pid: pid_t, session: pid_t) {
        let note = ProcessIDNote()
        async let command = by.run("/bin/sh", ["-c", "echo $$ > \"$1\"; exec sleep 1", "sh", note.path], timeout: 10)
        let pid = try await note.processID()
        let session = getsid(pid)
        _ = try await command
        return (pid, session)
    }

    @Test func aCommandStartsInASessionOfItsOwnWithoutTheAppsTerminal() async throws {
        let command = try await sessionOfACommand(run: ProcessRunner())
        #expect(command.session == command.pid)
        #expect(command.session != getsid(0))
    }

    @Test func aCommandCanShareTheAppsTerminal() async throws {
        let command = try await sessionOfACommand(run: ProcessRunner(usesTerminal: true))
        #expect(command.session == getsid(0))
    }

    @Test(arguments: [false, true])
    func theRunnerSaysWhetherItUsesTheTerminal(usesTerminal: Bool) {
        #expect(ProcessRunner(usesTerminal: usesTerminal).usesTerminal == usesTerminal)
        #expect(ProcessRunner().usesTerminal == false)
    }

    /// Runs a command that starts `sleep 30` and waits for it, until the timeout stops it. Gives the ID of the sleep.
    private func stopACommandThatStartedAProgram(run by: ProcessRunner) async throws -> pid_t {
        let note = ProcessIDNote()
        await #expect(throws: CommandError.timedOut) {
            try await by.run("/bin/sh", ["-c", "sleep 30 </dev/null >/dev/null 2>&1 & echo $! > \"$1\"; wait", "sh", note.path], timeout: 1)
        }
        return try await note.processID()
    }

    /// Whether the process ends within 3 seconds.
    private func ends(_ pid: pid_t) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if kill(pid, 0) != 0 { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @Test func aStoppedCommandIsStoppedWithTheProgramsItStarted() async throws {
        let sleep = try await stopACommandThatStartedAProgram(run: ProcessRunner())
        defer { kill(sleep, SIGKILL) }
        #expect(await ends(sleep))
    }

    @Test func aStoppedCommandThatSharesTheTerminalLeavesTheAppsProcessGroupAlone() async throws {
        let sleep = try await stopACommandThatStartedAProgram(run: ProcessRunner(usesTerminal: true))
        defer { kill(sleep, SIGKILL) }
        // The group is the app's own: only the command is stopped, and Ctrl-C in the terminal reaches the rest. Had
        // the group been signaled, this test would have been stopped too.
        #expect(kill(sleep, 0) == 0)
    }

    @Test func aMissingCommandIsNamedInTheError() async {
        let error = await #expect(throws: (any Error).self) { try await ProcessRunner().run("/no/such/command", [], timeout: 1) }
        #expect(error?.localizedDescription.contains("/no/such/command") == true)
    }
}

/// A file in which a command writes down a process ID, so that a test can read it while the command still runs. It is
/// deleted with this object.
private final class ProcessIDNote: Sendable {
    let path = NSTemporaryDirectory() + "git-wrapper-\(UUID().uuidString)"

    deinit { try? FileManager.default.removeItem(atPath: path) }

    /// Waits up to 5 seconds for it.
    func processID() async throws -> pid_t {
        let deadline = ContinuousClock.now + .seconds(5)
        var text = ""
        // The command writes the line end last.
        while !text.hasSuffix("\n"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
            text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        }
        return try #require(pid_t(text.trimmingCharacters(in: .newlines)))
    }
}
