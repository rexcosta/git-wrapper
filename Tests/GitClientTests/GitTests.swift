import Foundation
import Testing
@testable import GitClient

@Suite struct LiveClientTests {
    @Test func aMacWithoutGitHasNone() async {
        let runner = StubRunner()
        let client = GitCommandLine(runner: runner, locateGit: { nil })
        #expect(!client.isInstalled)
        await #expect(throws: Git.Error.gitMissing) { try await client.status(at: URL(filePath: "/tmp")) }
        #expect(runner.calls.isEmpty)
    }

    @Test func theLiveClientFindsThisMacsGit() {
        #expect(Git.client().isInstalled)
    }

    @Test func theLiveClientDoesNotUseTheTerminalUnlessAsked() throws {
        #expect(try #require(Git.client() as? GitCommandLine).settings.usesTerminal == false)
    }

    @Test(arguments: [false, true])
    func theLiveClientGivesItsChoiceToEachCommand(usesTerminal: Bool) async throws {
        let client = try #require(Git.client(settings: Git.Settings(usesTerminal: usesTerminal)) as? GitCommandLine)
        let runner = try #require(client.runner as? ProcessRunner)
        #expect(client.settings.usesTerminal == usesTerminal)
        #expect(runner.usesTerminal == usesTerminal)
        // What the commands get: git's questions are off without the terminal, and left as the app has them with it.
        let printed = try await runner.run("/usr/bin/env", [], timeout: 10)
        let prompts = String(decoding: printed.stdout, as: UTF8.self).split(separator: "\n").first { $0.hasPrefix("GIT_TERMINAL_PROMPT=") }
        let apps = ProcessInfo.processInfo.environment["GIT_TERMINAL_PROMPT"].map { "GIT_TERMINAL_PROMPT=\($0)" }
        #expect(prompts.map(String.init) == (usesTerminal ? apps : "GIT_TERMINAL_PROMPT=0"))
    }

    @Test func gitAsksNoQuestionsOnlyWithoutTheTerminal() {
        #expect(GitCommandLine.environment(usesTerminal: false) == ["GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0"])
        #expect(GitCommandLine.environment(usesTerminal: true) == ["LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0"])
    }
}

@Suite struct GitErrorTests {
    @Test func eachErrorHasWordsForPeople() {
        #expect(Git.Error.gitMissing.message == "git is not installed")
        #expect(Git.Error.notARepository.message == "This folder is not a git repository")
        #expect(Git.Error.nothingToCommit.message == "There is nothing to commit")
        #expect(Git.Error.authenticationFailed.message == "The remote refused the login")
        #expect(Git.Error.needsTerminal.message == "git needed a terminal to ask a question")
        #expect(Git.Error.rejected.message == "The remote refused the push")
        #expect(Git.Error.diverged.message == "This branch and its remote have both changed, so pull can't fast-forward")
        #expect(Git.Error.timedOut.message == "git took too long")
        #expect(Git.Error.notSupported("rebase(at:)").message == "rebase(at:) is not supported")
        #expect(Git.Error.cancelled.message == "Cancelled")
        #expect(Git.Error.failed("bad object").message == "bad object")
    }

    @Test func errorsCompareByCaseAndMessageButNotByTheErrorUnderneath() {
        struct Underneath: Swift.Error {}
        #expect(Git.Error.failed("x", underlying: Underneath()) == .failed("x"))
        #expect(Git.Error.failed("x") != .failed("y"))
        #expect(Git.Error.rejected != .diverged)
        #expect(Git.Error.needsTerminal == .needsTerminal)
        #expect(Git.Error.needsTerminal != .authenticationFailed)
        #expect(Git.Error.notSupported("a") == .notSupported("a"))
    }
}
