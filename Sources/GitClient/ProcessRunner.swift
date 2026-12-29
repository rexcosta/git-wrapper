import Foundation
import Subprocess
import System

/// Runs a command with swift-subprocess. A time limit under 1 second, or NaN, is 1 second, and `.infinity` means no
/// limit.
struct ProcessRunner: CommandRunner {
    /// About 30 years: longer timeouts never end.
    private static let longestTimeout: TimeInterval = 1e9

    private let environment: Environment
    /// Whether commands share the app's terminal.
    let usesTerminal: Bool

    /// Commands get `environment`, or the app's own when it is nil. The values of `added` come on top, and win.
    ///
    /// With `usesTerminal` off, each command starts in a session of its own, without the app's terminal: a program
    /// that would ask the person something there fails at once instead of waiting, and a command that is cancelled or
    /// times out is stopped with the programs it started. With it on, commands share the app's terminal, if it has
    /// one: a program can ask there, and Ctrl-C in it stops the commands too; a cancelled command is stopped alone.
    init(environment: [String: String]? = nil, adding added: [String: String] = [:], usesTerminal: Bool = false) {
        // Only the signature of `Key.init?(rawValue:)` can fail: any name makes a key.
        func keyed(_ values: [String: String]) -> [Environment.Key: String] {
            Dictionary(uniqueKeysWithValues: values.map { (Environment.Key(rawValue: $0)!, $1) })
        }
        let base = environment.map { Environment.custom(keyed($0)) } ?? .inherit
        self.environment = base.updating(keyed(added))
        self.usesTerminal = usesTerminal
    }

    func run(_ executable: String, _ arguments: [String], input: Data, timeout: TimeInterval) async throws -> CommandResult {
        let timeout = timeout.asTimeLimit
        return try await withThrowingTaskGroup(of: CommandResult?.self) { group in
            group.addTask { try await launch(executable, arguments, input: input) }
            // `Task.sleep` crashes on a timeout too long to count, such as `.infinity`: that one never ends.
            if timeout < Self.longestTimeout {
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    return nil  // The time is up.
                }
            }
            // The first to finish wins, and the other is cancelled: a cancelled command is stopped.
            defer { group.cancelAll() }

            guard let result = try await group.next() ?? nil else { throw CommandError.timedOut }
            return result
        }
    }

    private func launch(_ executable: String, _ arguments: [String], input: Data) async throws -> CommandResult {
        // A task cancelled before the command starts runs nothing.
        try Task.checkCancellation()
        guard !input.isEmpty else { return try await launch(executable, arguments, reading: .none) }

        // Never through a pipe: when a command ends before it has read everything, writing to a pipe ends the app too
        // (SIGPIPE). The file has no name, so it is gone once it is closed, also when the app crashes.
        var name = Array((NSTemporaryDirectory() + "git-wrapper-XXXXXX").utf8CString)
        let file = FileDescriptor(rawValue: mkostemp(&name, O_CLOEXEC))
        guard file.rawValue >= 0 else { throw Errno(rawValue: errno) }
        unlink(name)
        // Closed here and not by swift-subprocess: when it can't make its pipes, it leaves the file open.
        defer { try? file.close() }
        try file.writeAll(input)
        try file.seek(offset: 0, from: .start)
        return try await launch(executable, arguments, reading: .fileDescriptor(file, closeAfterSpawningProcess: false))
    }

    private func launch(_ executable: String, _ arguments: [String], reading input: some InputProtocol) async throws -> CommandResult {
        var options = PlatformOptions()
        // A session of its own has no terminal: opening /dev/tty fails ("Device not configured").
        options.createSession = !usesTerminal
        // A cancelled command gets SIGTERM, and SIGKILL if it still runs 2 seconds later. In a session of its own, it
        // leads its own process group, so the programs it started (ssh, a hook) get them too. With the terminal, the
        // group is the app's own: only the command gets them, and Ctrl-C in the terminal reaches the rest.
        options.teardownSequence = [.gracefulShutDown(toProcessGroup: !usesTerminal, allowedDurationToNextStep: .seconds(2))]

        do {
            let result = try await Subprocess.run(
                .path(FilePath(executable)), arguments: Arguments(arguments), environment: environment,
                platformOptions: options, input: input, output: .sequence, error: .sequence
            ) { execution in
                // Both pipes are read at once: a full pipe nobody reads would block the process.
                async let errors = execution.standardError.collect()
                let output = try await execution.standardOutput.collect()
                return try await (output, errors)
            }
            // A cancelled command is stopped, but what it printed until then still comes back.
            try Task.checkCancellation()

            let (output, errors) = result.closureResult
            return CommandResult(
                exitCode: result.terminationStatus.code, stdout: output, stderr: String(decoding: errors, as: UTF8.self)
            )
        } catch let error as SubprocessError {
            throw SubprocessFailure(error: error)
        }
    }
}

/// Says in words what went wrong: for a `SubprocessError`, Foundation shows only its type and a number.
private struct SubprocessFailure: LocalizedError {
    var error: SubprocessError
    var errorDescription: String? { error.description }
}

extension TerminationStatus {
    /// The exit code or, for a command stopped by a signal, the signal: what Foundation's `Process` gave.
    fileprivate var code: Int32 {
        switch self {
        case .exited(let code), .signaled(let code): code
        }
    }
}

extension SubprocessOutputSequence {
    /// Reads until the other side closes.
    fileprivate func collect() async throws -> Data {
        var data = Data()
        for try await buffer in self {
            buffer.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return data
    }
}
