import Foundation
import Testing
@testable import GitClient

@Suite struct GitSettingsTests {
    @Test func theDefaultsAreTodaysLimits() {
        let defaults = Git.Settings.defaults
        #expect(defaults == Git.Settings())
        #expect(!defaults.usesTerminal)
        #expect([defaults.timeout, defaults.longTimeout] == [30, 600])
    }

    @Test func quickCommandsGetTheTimeoutAndSlowOnesTheLongTimeout() async throws {
        let runner = StubRunner()
        runner.answer = { CommandResult(exitCode: 0, stdout: Data("main\n".utf8)) }
        let client = GitCommandLine(runner: runner, locateGit: { "/usr/bin/git" }, settings: Git.Settings(timeout: 1, longTimeout: 2))
        let folder = URL(filePath: "/tmp/r")
        _ = try await client.status(at: folder)                // 1
        _ = try await client.branches(at: folder)              // names 1, commits 1
        _ = try await client.commits(at: folder)               // 1
        _ = try await client.run(["gc"], at: folder)           // 1
        try await client.stage(["a.txt"], at: folder)          // top folder 1, add 1
        _ = try await client.currentBranch(at: folder)         // 1
        try await client.checkout(branch: "main", at: folder)  // check-ref-format 1, switch 2
        try await client.commit(message: "m", at: folder)      // 2
        try await client.fetch(at: folder)                     // SSH setting 1, fetch 2
        try await client.pull(at: folder)                      // SSH setting 1, pull 2
        try await client.push(at: folder)                      // branch 1, upstream 1, SSH setting 1, push 2
        #expect(runner.calls.map(\.timeout) == [1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 1, 2, 1, 2, 1, 1, 1, 2])
    }

    @Test func theClientKeepsItsSettings() throws {
        let settings = Git.Settings(usesTerminal: true, longTimeout: 1200)
        #expect(try #require(Git.client(settings: settings) as? GitCommandLine).settings == settings)
        #expect(StubRunner().client.settings == .defaults)
    }

    @Test func aChosenGitCountsAsSoonAsItIsThere() async throws {
        let folder = try TestRepository.emptyFolder()
        let client = Git.client(settings: Git.Settings(executable: folder.url.appending(path: "git")))
        #expect(!client.isInstalled)
        await #expect(throws: Git.Error.gitMissing) { try await client.run(["version"], at: folder.url) }
        try folder.writeProgram("git", "#!/bin/sh\necho mine: $3\n")
        #expect(client.isInstalled)
        #expect(try await client.run(["version"], at: folder.url) == Data("mine: version\n".utf8))
    }

    @Test func aFolderIsNoGit() async throws {
        let folder = try TestRepository.emptyFolder()
        #expect(!Git.client(settings: Git.Settings(executable: folder.url)).isInstalled)
    }

    /// What git gets, as a program in its place prints it.
    private func environmentOfGit(_ settings: Git.Settings) async throws -> [String: String] {
        let folder = try TestRepository.emptyFolder()
        var settings = settings
        settings.executable = try folder.writeProgram("git", "#!/bin/sh\nexec /usr/bin/env -0\n")
        let printed = try await Git.client(settings: settings).run([], at: folder.url)
        let pairs = String(decoding: printed, as: UTF8.self).split(separator: "\0").map { $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false) }
        // These come from the shell that runs the program.
        return Dictionary(uniqueKeysWithValues: pairs.map { (String($0[0]), String($0[1])) }).filter { !["PWD", "SHLVL", "_"].contains($0.key) }
    }

    @Test func gitGetsTheEnvironmentOfTheAppUnlessTheSettingsHaveOne() async throws {
        let own = GitCommandLine.environment(usesTerminal: false)
        let apps = try await environmentOfGit(Git.Settings())
        #expect(apps["PATH"] == ProcessInfo.processInfo.environment["PATH"])
        #expect(own.allSatisfy { apps[$0] == $1 })
        #expect(try await environmentOfGit(Git.Settings(environment: ["MINE": "yes"])) == own.merging(["MINE": "yes"]) { $1 })
        #expect(try await environmentOfGit(Git.Settings(environment: [:])) == own)
    }

    @Test func thePackagesOwnValuesWin() async throws {
        let environment = ["LC_ALL": "de_DE.UTF-8", "GIT_OPTIONAL_LOCKS": "1", "GIT_TERMINAL_PROMPT": "1"]
        let withoutTerminal = ["LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0"]
        #expect(try await environmentOfGit(Git.Settings(environment: environment)) == withoutTerminal)
        // With the terminal, whether git may ask there is left to the app.
        let withTerminal = ["LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "1"]
        #expect(try await environmentOfGit(Git.Settings(usesTerminal: true, environment: environment)) == withTerminal)
    }

    @Test func aTimeUnderOneSecondInTheSettingsIsOneSecond() {
        var settings = Git.Settings(timeout: 0, longTimeout: .nan)
        #expect([settings.timeout, settings.longTimeout] == [1, 1])
        settings.timeout = 0.5
        settings.longTimeout = -1
        #expect([settings.timeout, settings.longTimeout] == [1, 1])
        settings.longTimeout = .infinity
        #expect(settings.longTimeout == .infinity)
    }
}
