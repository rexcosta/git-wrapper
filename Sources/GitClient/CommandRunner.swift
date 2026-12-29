import Foundation

struct CommandResult: Sendable {
    var exitCode: Int32
    var stdout = Data()
    var stderr = ""
}

enum CommandError: Error, Equatable {
    case timedOut
}

/// Starts a command and waits for it: a process in the app, a stub in tests.
protocol CommandRunner: Sendable {
    func run(_ executable: String, _ arguments: [String], input: Data, timeout: TimeInterval) async throws -> CommandResult
}

extension TimeInterval {
    /// A time limit of at least 1 second. A shorter one, 0, a negative one or NaN becomes 1 second: it would end a
    /// command at once, never end it, or crash. `.infinity` stays: no limit.
    var asTimeLimit: TimeInterval { self >= 1 ? self : 1 }
}
