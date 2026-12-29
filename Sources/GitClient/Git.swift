import Foundation

/// git, run on this Mac, for local repositories. It works with any remote.
public enum Git {
    /// A client that runs the git installed on this Mac, or the one that the settings name. They also say whether git
    /// shares the app's terminal, how long each command may take, and which environment it gets (see `Settings`).
    public static func client(settings: Settings = .defaults) -> any Git.Client {
        GitCommandLine.live(settings: settings)
    }
}

extension Git {
    // Inside `extension Git`, `Error` is `Git.Error`.
    /// What can be done in a local repository. Every method runs git in `directory`.
    public protocol Client: Sendable {
        /// Whether git is on this Mac. Looks at the disk only, and never opens the "install developer tools" dialog.
        var isInstalled: Bool { get }
        func status(at directory: URL) async throws(Error) -> Status
        /// nil when no branch is checked out (a detached HEAD, common in CI).
        func currentBranch(at directory: URL) async throws(Error) -> String?
        /// The local branches, sorted by name. None before the first commit.
        func branches(at directory: URL) async throws(Error) -> [Branch]
        /// The branches of the remotes as the last fetch, pull or push saw them, sorted by name.
        func remoteBranches(at directory: URL) async throws(Error) -> [Branch]
        /// The commits that lead to a branch, a tag or a commit, the newest first. `name` is its name or, for a commit,
        /// its id. An unknown one throws `failed`. nil is what is checked out: nothing yet in a repository without
        /// commits, so the list is empty. A `limit` of `Int.max` reads every commit, and 0 or less none.
        ///
        /// When a branch and a tag have the same name, git takes the tag. To be sure, pass the `Branch` instead.
        func commits(on name: String?, limit: Int, at directory: URL) async throws(Error) -> [Commit]
        /// Also makes a local branch from a matching remote one. Hooks run too: it may take up to the settings'
        /// `longTimeout`, 10 minutes by default.
        func checkout(branch: String, at directory: URL) async throws(Error)
        /// Paths are relative to the repository's top folder, as `status` gives them, whichever folder `directory` is.
        /// They're paths, not patterns: `["."]` stages everything in the repository.
        func stage(_ paths: [String], at directory: URL) async throws(Error)
        /// Commit hooks run too: it may take up to the settings' `longTimeout`, 10 minutes by default.
        func commit(message: String, at directory: URL) async throws(Error)
        /// Fast-forward only: throws `diverged` instead of merging or rebasing.
        func pull(at directory: URL) async throws(Error)
        /// A branch's first push, or the first push of a branch whose upstream has another name, publishes it on `origin`
        /// under its own name and sets that as its upstream.
        func push(at directory: URL) async throws(Error)
        func fetch(at directory: URL) async throws(Error)
        /// Runs any other git command, and gives what it printed. When git fails, it throws, as the other calls do.
        ///
        /// `input` is what the command can read, up to 2 GB. `timeout` is the limit of this call; nil is the settings'
        /// `timeout`. The arguments go to git one by one, as they are: put a name or a path from outside the app after
        /// `--end-of-options` or `--`, or one that starts with "-" is an option.
        func run(_ arguments: [String], input: Data, timeout: TimeInterval?, at directory: URL) async throws(Error) -> Data
    }
}

// The short forms: 30 commits, no input, and the settings' timeout. A requirement can't have default arguments, and an
// extension method with a requirement's full signature would become its default implementation, and call itself.
extension Git.Client {
    /// The 30 newest commits of what is checked out.
    public func commits(at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        try await commits(on: nil, limit: 30, at: directory)
    }

    /// The 30 newest commits of a branch, a tag or a commit.
    public func commits(on name: String?, at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        try await commits(on: name, limit: 30, at: directory)
    }

    /// The newest commits of what is checked out, up to `limit`.
    public func commits(limit: Int, at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        try await commits(on: nil, limit: limit, at: directory)
    }

    /// The 30 newest commits of this branch, also when a tag has its name.
    public func commits(on branch: Git.Branch, at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        try await commits(on: branch.id, limit: 30, at: directory)
    }

    /// The newest commits of this branch, up to `limit`, also when a tag has its name.
    public func commits(on branch: Git.Branch, limit: Int, at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        try await commits(on: branch.id, limit: limit, at: directory)
    }

    /// Runs any other git command, without input.
    public func run(_ arguments: [String], at directory: URL) async throws(Git.Error) -> Data {
        try await run(arguments, input: Data(), timeout: nil, at: directory)
    }

    /// Runs any other git command, which can read `input`.
    public func run(_ arguments: [String], input: Data, at directory: URL) async throws(Git.Error) -> Data {
        try await run(arguments, input: input, timeout: nil, at: directory)
    }

    /// Runs any other git command, without input and with a time limit of its own.
    public func run(_ arguments: [String], timeout: TimeInterval, at directory: URL) async throws(Git.Error) -> Data {
        try await run(arguments, input: Data(), timeout: timeout, at: directory)
    }
}
