import Foundation
@testable import GitClient

/// A repository in a temporary folder, deleted with this object. Its git gets nothing of the person's settings.
final class TestRepository: Sendable {
    /// All that git gets in tests. Without a home, it finds no settings, and a `GIT_DIR` of the person stays out.
    static let environment = [
        "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(),
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
        "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
    ]

    /// The client under test, with the test environment.
    static let client = Git.client(settings: Git.Settings(environment: environment))

    let url: URL
    var client: any Git.Client { Self.client }

    private init(url: URL) { self.url = url }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// A new repository on main, without commits.
    static func new() async throws -> TestRepository {
        let repository = try emptyFolder()
        try await repository.git("init", "-b", "main")
        return repository
    }

    /// A new repository on main, with README.md committed as "first".
    static func make() async throws -> TestRepository {
        let repository = try await new()
        repository.write("README.md", "first\n")
        try await repository.git("add", "README.md")
        try await repository.git("commit", "-m", "first")
        return repository
    }

    /// A bare repository, to be a remote.
    static func bare() async throws -> TestRepository {
        let repository = try emptyFolder()
        try await repository.git("init", "--bare", "-b", "main")
        return repository
    }

    /// A clone of `remote`, whose `origin` is `remote`.
    static func clone(of remote: TestRepository) async throws -> TestRepository {
        let repository = try emptyFolder()
        try await repository.git("clone", remote.url.path(percentEncoded: false), ".")
        return repository
    }

    /// Real git in this folder. Throws when git fails.
    @discardableResult
    func git(_ arguments: String..., input: Data = Data()) async throws -> String {
        guard let git = GitLocator.find(chosen: nil) else { throw GitFailure(arguments: arguments, stderr: "no git on this Mac") }
        let runner = ProcessRunner(environment: Self.environment, adding: GitCommandLine.environment(usesTerminal: false))
        let result = try await runner.run(git, ["-C", url.path(percentEncoded: false)] + arguments, input: input, timeout: 60)
        guard result.exitCode == 0 else { throw GitFailure(arguments: arguments, stderr: result.stderr) }
        return String(decoding: result.stdout, as: UTF8.self)
    }

    /// Adds commits to a branch exactly as they are. `git commit` would tidy up the message.
    func add(_ commits: RawCommit..., to branch: String = "main") async throws { try await add(commits, to: branch) }

    func add(_ commits: [RawCommit], to branch: String = "main") async throws {
        var stream = Data()
        for (index, commit) in commits.enumerated() {
            stream += Data("commit refs/heads/\(branch)\nauthor \(commit.author)\ncommitter \(commit.committer)\n".utf8)
            if let encoding = commit.encoding { stream += Data("encoding \(encoding)\n".utf8) }
            stream += Data("data \(commit.message.count)\n".utf8) + commit.message + Data("\n".utf8)
            if index == 0, try await !git("branch", "--list", branch).isEmpty { stream += Data("from refs/heads/\(branch)^0\n".utf8) }
            for parent in commit.merged { stream += Data("merge \(parent)\n".utf8) }
        }
        try await git("fast-import", "--quiet", input: stream)
    }

    func write(_ name: String, _ text: String) {
        try! Data(text.utf8).write(to: url.appending(path: name))
    }

    /// Writes a script that can be run, such as a hook or a git that isn't git.
    @discardableResult
    func writeProgram(_ name: String, _ text: String) throws -> URL {
        write(name, text)
        let program = url.appending(path: name)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path(percentEncoded: false))
        return program
    }

    /// A new folder in the repository, to call the client from below its top folder.
    func folder(_ name: String) -> URL {
        let folder = url.appending(path: name, directoryHint: .isDirectory)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func emptyFolder() throws -> TestRepository {
        let url = URL(filePath: NSTemporaryDirectory()).appending(path: "git-wrapper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return TestRepository(url: url)
    }
}

/// A commit as `git fast-import` takes it.
struct RawCommit {
    var message: Data
    /// With the seconds since 1970, and the time zone.
    var author = "Ann <ann@example.com> 1700000000 +0100"
    var committer: String
    /// The encoding of the message and of the names. nil: UTF-8.
    var encoding: String?
    /// Other parents than the commit before it.
    var merged: [String] = []

    init(_ message: String, at seconds: Int = 1_700_000_000) {
        self.message = Data(message.utf8)
        committer = "Carl <carl@example.com> \(seconds) +0000"
    }
}

/// A git command of a test's setup that failed.
struct GitFailure: Error, CustomStringConvertible {
    var arguments: [String]
    var stderr: String
    var description: String { "git \(arguments.joined(separator: " ")) failed: \(stderr)" }
}
