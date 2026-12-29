import Foundation

/// Runs the git on this Mac.
struct GitCommandLine: Git.Client {
    /// git speaks English so that its failures can be recognized, and takes no lock it can do without: reading the
    /// status then never gets in the way of the person's own git commands. Without the terminal, it asks no questions.
    static func environment(usesTerminal: Bool) -> [String: String] {
        var environment = ["LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0"]
        if !usesTerminal { environment["GIT_TERMINAL_PROMPT"] = "0" }
        return environment
    }

    /// The git on this Mac, or the one that the settings name.
    static func live(settings: Git.Settings) -> GitCommandLine {
        let runner = ProcessRunner(
            environment: settings.environment, adding: environment(usesTerminal: settings.usesTerminal),
            usesTerminal: settings.usesTerminal
        )
        return GitCommandLine(runner: runner, locateGit: { GitLocator.find(chosen: settings.executable) }, settings: settings)
    }

    let runner: any CommandRunner
    private let locateGit: @Sendable () -> String?
    /// Whether git and SSH may ask the person questions in the app's terminal, and how long each command may take.
    let settings: Git.Settings

    init(runner: any CommandRunner, locateGit: @escaping @Sendable () -> String?, settings: Git.Settings = .defaults) {
        self.runner = runner
        self.locateGit = locateGit
        self.settings = settings
    }

    var isInstalled: Bool { locateGit() != nil }

    func status(at directory: URL) async throws(Git.Error) -> Git.Status {
        try await Git.Status(porcelain: run(["status", "--porcelain=v2", "--branch", "-z"], at: directory))
    }

    func currentBranch(at directory: URL) async throws(Git.Error) -> String? {
        let name = try await String(decoding: run(["branch", "--show-current"], at: directory), as: UTF8.self)
            .trimmingCharacters(in: .newlines)
        return name.isEmpty ? nil : name
    }

    func branches(at directory: URL) async throws(Git.Error) -> [Git.Branch] {
        try await branches(in: "refs/heads/", at: directory)
    }

    func remoteBranches(at directory: URL) async throws(Git.Error) -> [Git.Branch] {
        try await branches(in: "refs/remotes/", at: directory)
    }

    private func branches(in folder: String, at directory: URL) async throws(Git.Error) -> [Git.Branch] {
        let output = try await run(["for-each-ref", "--format=\(Git.Branch.format)", folder], at: directory)
        let lines = String(decoding: output, as: UTF8.self).split(separator: "\n")
        // Without an id to read, `git log` would show what is checked out.
        guard !lines.isEmpty else { return [] }
        // The commits come from `git log`, as in `commits`. `for-each-ref` has them too, but gives a message in the
        // encoding it was written in, and takes it apart by other rules.
        let ids = lines.map { $0.prefix { $0 != "\0" } + "\n" }.joined()
        let commits = try await log(["--no-walk=unsorted", "--stdin"], input: Data(ids.utf8), at: directory)
        let byID = Dictionary(commits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return lines.compactMap { Git.Branch(line: $0, commits: byID) }
    }

    func commits(on name: String?, limit: Int, at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        // For git, a negative limit is no limit, and one of more than 32 bits is an error.
        var arguments = limit < Int32.max ? ["--max-count=\(max(limit, 0))"] : []
        // Here, a name that starts with "-" is no option, and with "--" after it, it is no file either.
        if let name { arguments += ["--end-of-options", name] }
        do {
            return try await log(arguments + ["--"], at: directory)
        } catch .failed(let words, _) where words.hasSuffix("does not have any commits yet") {
            return []
        }
    }

    /// Reads commits, whatever the person's settings are: with `log.showSignature`, git would print more lines, and
    /// with `i18n.logOutputEncoding`, other text than UTF-8.
    private func log(_ arguments: [String], input: Data = Data(), at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        let options = ["-z", "--no-show-signature", "--encoding=UTF-8", "--format=\(Git.Commit.format)"]
        return try await Git.Commit.list(from: run(["log"] + options + arguments, input: input, at: directory))
    }

    func checkout(branch: String, at directory: URL) async throws(Git.Error) {
        // Checked first: a name that starts with "-" would be read as an option, and git refuses it here.
        _ = try await run(["check-ref-format", "--branch", branch], at: directory)
        // Hooks and large-file downloads run inside it.
        _ = try await run(["switch", branch], timeout: settings.longTimeout, at: directory)
    }

    func stage(_ paths: [String], at directory: URL) async throws(Git.Error) {
        guard !paths.isEmpty else { return }
        // Paths are from the top folder, as status gives them, so git runs there: with literal pathspecs, ":(top)x"
        // would be a file name too. After "--", a path can't be read as an option; with literal pathspecs, it isn't a
        // pattern ("photo[1].jpg", "*.txt") or pathspec magic (":!x") either.
        _ = try await run(["--literal-pathspecs", "add", "--"] + paths, at: topFolder(of: directory))
    }

    /// The top folder of the repository that holds `directory`.
    private func topFolder(of directory: URL) async throws(Git.Error) -> URL {
        var path = try await String(decoding: run(["rev-parse", "--show-toplevel"], at: directory), as: UTF8.self)
        // Only the newline that ends git's line: a folder's name may end with whitespace.
        if path.hasSuffix("\n") { path.removeLast() }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    func commit(message: String, at directory: URL) async throws(Git.Error) {
        // Commit hooks run inside it, and they may run tests.
        _ = try await run(["commit", "-m", message], timeout: settings.longTimeout, at: directory)
    }

    func pull(at directory: URL) async throws(Git.Error) {
        // Fast-forward only: no merge commit, and no rebase that could stop on a conflict.
        _ = try await run(batchSSH(at: directory) + ["pull", "--ff-only"], timeout: settings.longTimeout, at: directory)
    }

    func push(at directory: URL) async throws(Git.Error) {
        var arguments = ["push"]
        if let branch = try await currentBranch(at: directory) {
            // The upstream's full name on its remote: "refs/heads/feature/x" for origin/feature/x. Empty without one, and
            // when it is gone from the remote: what a plain push does then depends on the person's `push.default`.
            let name = "refs/heads/\(branch)"
            let format = "%(if:equals=[gone])%(upstream:track)%(then)%(else)%(upstream:remoteref)%(end)"
            let output = try await run(["for-each-ref", "--format=\(format)", name], at: directory)
            let upstream = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines)
            // A branch's first push, or the first push of a branch whose upstream has another name (one started from
            // origin/main), publishes it on origin under its own name. HEAD, not the name: git would read a name that
            // starts with "-" as an option.
            if upstream != name { arguments += ["--set-upstream", "origin", "HEAD"] }
        }
        _ = try await run(batchSSH(at: directory) + arguments, timeout: settings.longTimeout, at: directory)
    }

    func fetch(at directory: URL) async throws(Git.Error) {
        _ = try await run(batchSSH(at: directory) + ["fetch"], timeout: settings.longTimeout, at: directory)
    }

    /// `-c core.sshCommand=<command> -o BatchMode=yes`: SSH fails instead of asking for a passphrase or about a host key.
    /// The person's own `core.sshCommand` is kept; exit 1 from `git config --get` means they have none. With the
    /// terminal, nothing: SSH may ask there.
    private func batchSSH(at directory: URL) async throws(Git.Error) -> [String] {
        guard !settings.usesTerminal else { return [] }
        let setting = try await attempt(["config", "--get", "core.sshCommand"], at: directory)
        let command = setting.exitCode == 0 ? String(decoding: setting.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return ["-c", "core.sshCommand=\(command.isEmpty ? "ssh" : command) -o BatchMode=yes"]
    }

    func run(_ arguments: [String], input: Data, timeout: TimeInterval?, at directory: URL) async throws(Git.Error) -> Data {
        let result = try await attempt(arguments, input: input, timeout: timeout, at: directory)
        guard result.exitCode == 0 else { throw Self.error(for: result) }
        return result.stdout
    }

    /// Runs `git -C <directory>` with these arguments, whatever its exit code. Without a `timeout`, it uses the
    /// settings' `timeout`.
    private func attempt(
        _ arguments: [String], input: Data = Data(), timeout: TimeInterval? = nil, at directory: URL
    ) async throws(Git.Error) -> CommandResult {
        let executable = try executable()
        do {
            let arguments = ["-C", directory.path(percentEncoded: false)] + arguments
            return try await runner.run(executable, arguments, input: input, timeout: timeout ?? settings.timeout)
        } catch CommandError.timedOut {
            throw .timedOut
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .failed(error.localizedDescription, underlying: error)
        }
    }

    /// What a failed git command means, from its English output (LC_ALL=C).
    static func error(for result: CommandResult) -> Git.Error {
        func says(_ phrases: String...) -> Bool { phrases.contains { result.stderr.contains($0) } }
        if says("not a git repository") { return .notARepository }
        // `git commit` says this on standard output, in its last line. Nothing else counts there: for `run`, it can be
        // any text, such as a diff.
        let last = String(decoding: result.stdout.suffix(200), as: UTF8.self).split(separator: "\n").last ?? ""
        if ["nothing to commit", "nothing added to commit", "no changes added to commit"].contains(where: { last.hasPrefix($0) }) {
            return .nothingToCommit
        }
        // A program that wanted to ask the person something found no terminal: a hook that reads /dev/tty, or git's
        // own question when its prompts are on. "Device not configured" is how macOS says there is none.
        if says("/dev/tty", "Device not configured") { return .needsTerminal }
        if says("Authentication failed", "could not read Username", "could not read Password", "Permission denied (publickey", "Host key verification failed") {
            return .authenticationFailed
        }
        if says("Not possible to fast-forward") { return .diverged }
        // "failed to push some refs" follows any failed push, a hook that failed on this Mac included.
        if says("[rejected]", "[remote rejected]") { return .rejected }
        let lines = result.stderr.split(separator: "\n").map(String.init)
        if let line = lines.first(where: { $0.hasPrefix("fatal: ") || $0.hasPrefix("error: ") }) { return .failed(String(line.dropFirst(7))) }
        if let line = lines.first(where: { !$0.allSatisfy(\.isWhitespace) }) { return .failed(line) }
        return .failed("git exited with code \(result.exitCode)")
    }

    /// The path of git, or `gitMissing`.
    private func executable() throws(Git.Error) -> String {
        guard let git = locateGit() else { throw .gitMissing }
        return git
    }
}
