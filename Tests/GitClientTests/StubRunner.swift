import Foundation
@testable import GitClient

/// Answers commands in turn, then with `answer`, and records each command it was asked to run.
final class StubRunner: CommandRunner, @unchecked Sendable {
    struct Call: Equatable {
        var executable: String
        var arguments: [String]
        var input = Data()
        var timeout: TimeInterval
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    var answer: @Sendable () throws -> CommandResult = { CommandResult(exitCode: 0) }
    /// Answers in turn, one per command, before `answer` answers the rest.
    var answers: [CommandResult] = []

    var calls: [Call] { lock.withLock { recorded } }
    /// A client of this stub, as if git were /usr/bin/git.
    var client: GitCommandLine { GitCommandLine(runner: self, locateGit: { "/usr/bin/git" }) }

    func run(_ executable: String, _ arguments: [String], input: Data, timeout: TimeInterval) async throws -> CommandResult {
        let queued = lock.withLock {
            recorded.append(Call(executable: executable, arguments: arguments, input: input, timeout: timeout))
            return answers.isEmpty ? nil : answers.removeFirst()
        }
        return try queued ?? answer()
    }
}

extension CommandRunner {
    /// Without input.
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> CommandResult {
        try await run(executable, arguments, input: Data(), timeout: timeout)
    }
}
