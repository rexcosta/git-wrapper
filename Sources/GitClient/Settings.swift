import Foundation

extension Git {
    /// What a package user can change in the git client, for `Git.client(settings:)`. Start from `defaults` and change
    /// only what you need. Times are in seconds: a time under 1 second, or NaN, becomes 1 second, and `.infinity` means
    /// no limit.
    public struct Settings: Sendable, Equatable {
        /// Whether git and what it starts (SSH, hooks) share the app's terminal. Off: git's and SSH's questions are off,
        /// nothing waits for a person, and a question that has to be asked throws `needsTerminal`. On, for a
        /// command-line tool: git and SSH may ask in the app's terminal (a passphrase, a login, a hook's question), and
        /// a call waits for the answer up to its time limit. Off by default.
        public var usesTerminal: Bool
        /// For commands that stay on this Mac, such as `status` and `stage`: 30 seconds by default.
        public var timeout: TimeInterval { didSet { timeout = timeout.asTimeLimit } }
        /// For `pull`, `push` and `fetch`, which talk to a remote, and for `commit` and `checkout`, whose hooks may run
        /// tests or download large files: 10 minutes by default.
        public var longTimeout: TimeInterval { didSet { longTimeout = longTimeout.asTimeLimit } }
        /// A certain git, such as one inside the app. Only that one counts then: while it isn't there, `isInstalled` is
        /// false and each call throws `gitMissing`. nil by default: the git that is found on this Mac.
        public var executable: URL?
        /// All that git gets as its environment, besides a few values of the package, which win: it reads git's English
        /// words. Without `HOME`, git doesn't read the person's own settings, and without `SSH_AUTH_SOCK`, SSH doesn't
        /// use their agent. nil by default: the app's own environment.
        public var environment: [String: String]?

        public init(
            usesTerminal: Bool = false, timeout: TimeInterval = 30, longTimeout: TimeInterval = 600, executable: URL? = nil,
            environment: [String: String]? = nil
        ) {
            self.usesTerminal = usesTerminal
            self.timeout = timeout.asTimeLimit
            self.longTimeout = longTimeout.asTimeLimit
            self.executable = executable
            self.environment = environment
        }

        /// No terminal, the limits each field names, and the git and the environment of this Mac.
        public static let defaults = Settings()
    }
}
