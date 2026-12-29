import Foundation
import Testing
@testable import GitClient

@Suite struct RunTests {
    @Test func whatGitPrintsComesBack() async throws {
        let repository = try await TestRepository.make()
        #expect(try await repository.client.run(["show", "HEAD:README.md"], at: repository.url) == Data("first\n".utf8))
    }

    @Test func gitReadsTheInputByteForByte() async throws {
        let repository = try await TestRepository.make()
        // No text, and more than fits into a pipe.
        let input = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 * 31 / 7) })
        let printed = try await repository.client.run(["hash-object", "-w", "--stdin"], input: input, at: repository.url)
        let id = String(decoding: printed, as: UTF8.self).trimmingCharacters(in: .newlines)
        #expect(try await repository.client.run(["cat-file", "blob", id], at: repository.url) == input)
    }

    @Test func withoutInputThereIsNothingToRead() async throws {
        let repository = try await TestRepository.make()
        let printed = try await repository.client.run(["hash-object", "--stdin"], at: repository.url)
        // The hash of an empty file.
        #expect(printed == Data("e69de29bb2d1d6434b8b29ae775ad8c2e48c5391\n".utf8))
    }

    @Test func aFailureHasGitsWords() async throws {
        let repository = try await TestRepository.make()
        await #expect(throws: Git.Error.failed("Not a valid object name nope")) {
            try await repository.client.run(["cat-file", "-p", "nope"], at: repository.url)
        }
    }

    /// The text that was asked for says nothing about the failure. Here, `diff` ends with 1 because there is a change.
    @Test func aFailureIsNotReadFromWhatWasAskedFor() async throws {
        let repository = try await TestRepository.make()
        repository.write("README.md", "fatal: not a git repository\nnothing to commit\n")
        await #expect(throws: Git.Error.failed("git exited with code 1")) {
            try await repository.client.run(["diff", "--exit-code"], at: repository.url)
        }
    }

    @Test func aCallHasItsOwnTimeLimitOrTheOneOfTheSettings() async throws {
        let runner = StubRunner()
        let client = GitCommandLine(runner: runner, locateGit: { "/usr/bin/git" }, settings: Git.Settings(timeout: 5))
        let folder = URL(filePath: "/tmp/r")
        _ = try await client.run(["gc"], timeout: 900, at: folder)
        _ = try await client.run(["gc"], at: folder)
        _ = try await client.run(["mktree"], input: Data("x".utf8), at: folder)
        #expect(runner.calls == [
            .init(executable: "/usr/bin/git", arguments: ["-C", "/tmp/r", "gc"], timeout: 900),
            .init(executable: "/usr/bin/git", arguments: ["-C", "/tmp/r", "gc"], timeout: 5),
            .init(executable: "/usr/bin/git", arguments: ["-C", "/tmp/r", "mktree"], input: Data("x".utf8), timeout: 5),
        ])
    }

    @Test func aCallThatTakesTooLongIsStopped() async throws {
        let repository = try await TestRepository.make()
        let start = ContinuousClock.now
        await #expect(throws: Git.Error.timedOut) {
            try await repository.client.run(["-c", "alias.wait=!sleep 20", "wait"], timeout: 1, at: repository.url)
        }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    /// In a process of its own: input through a pipe ended it (SIGPIPE).
    @Test func gitMayLeaveItsInputUnread() async {
        await #expect(processExitsWith: .success) {
            signal(SIGPIPE, SIG_DFL)  // As in an app: `swift test` ignores it.
            let input = Data(count: 5_000_000)
            // Many times: now and then, a pipe goes well.
            for _ in 0..<20 {
                let printed = try await TestRepository.client.run(["version"], input: input, at: .temporaryDirectory)
                #expect(printed.starts(with: Data("git version ".utf8)))
            }
        }
    }

    /// So nothing stays in the temporary folder, also when the app ends in the middle of a call.
    @Test func theFileWithTheInputHasNoName() async throws {
        let folder = try TestRepository.emptyFolder()
        // In git's place: how many names the file of its input has.
        let git = try folder.writeProgram("git", "#!/bin/sh\nexec /usr/bin/stat -f %l\n")
        let client = Git.client(settings: Git.Settings(executable: git))
        #expect(try await client.run([], input: Data("x".utf8), at: folder.url) == Data("0\n".utf8))
    }
}

/// Each test in a process of its own: the other tests open files at the same time.
@Suite struct OpenFilesTests {
    @Test func callsLeaveNoFileOpen() async {
        await #expect(processExitsWith: .success) {
            try await expectNoFileLeftOpen {
                for number in 0..<100 {
                    let input = number.isMultiple(of: 2) ? Data() : Data("x".utf8)
                    _ = try await TestRepository.client.run(["hash-object", "--stdin"], input: input, at: .temporaryDirectory)
                }
            }
        }
    }

    @Test func aGitThatCantBeStartedLeavesNoFileOpen() async {
        await #expect(processExitsWith: .success) {
            let folder = try TestRepository.emptyFolder()
            let git = try folder.writeProgram("git", "This is no program.")
            let client = Git.client(settings: Git.Settings(executable: git))
            try await expectNoFileLeftOpen {
                for number in 0..<100 {
                    let input = number.isMultiple(of: 2) ? Data() : Data("x".utf8)
                    await #expect(throws: Git.Error.self) { try await client.run(["version"], input: input, at: folder.url) }
                }
            }
        }
    }

    /// swift-subprocess makes its pipes before it takes the input: without room for them, the input stayed open.
    @Test func aCallWithoutRoomForItsPipesLeavesNoFileOpen() async {
        await #expect(processExitsWith: .success) {
            var limit = rlimit(rlim_cur: 100, rlim_max: 100)
            try #require(setrlimit(RLIMIT_NOFILE, &limit) == 0)
            try await expectNoFileLeftOpen {
                var failed = 0
                for room in 0..<10 {
                    var others: [Int32] = []
                    while case let file = open("/dev/null", O_RDONLY), file >= 0 { others.append(file) }
                    for file in others.suffix(room) { close(file) }
                    do {
                        _ = try await TestRepository.client.run(["version"], input: Data("x".utf8), at: .temporaryDirectory)
                    } catch { failed += 1 }
                    for file in others.dropLast(room) { close(file) }
                }
                // Otherwise the test shows nothing.
                #expect(failed > 1 && failed < 10)
            }
        }
    }
}

/// Counts the open files before and after `calls`.
private func expectNoFileLeftOpen(after calls: () async throws -> Void) async throws {
    func openFiles() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count }
    // The first call opens what swift-subprocess keeps for all of them.
    _ = try await TestRepository.client.run(["version"], input: Data("x".utf8), at: .temporaryDirectory)
    let before = try openFiles()
    try await calls()
    #expect(try openFiles() == before)
}
