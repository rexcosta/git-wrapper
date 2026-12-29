import Foundation
import Testing
@testable import GitClient

@Suite struct CommitsTests {
    @Test func theNewestComesFirst() async throws {
        let repository = try await TestRepository.make()
        try await repository.add(RawCommit("second"), RawCommit("third"))
        #expect(try await repository.client.commits(at: repository.url).map(\.title) == ["third", "second", "first"])
    }

    @Test func aListHasThirtyUnlessTheCallerSaysMore() async throws {
        let repository = try await TestRepository.new()
        try await repository.add((1...35).map { RawCommit("\($0)") })
        let (client, folder) = (repository.client, repository.url)
        let main = try #require(try await client.branches(at: folder).first)
        #expect(try await client.commits(at: folder).map(\.title) == (6...35).reversed().map { "\($0)" })
        #expect(try await client.commits(on: "main", at: folder).count == 30)
        #expect(try await client.commits(on: main, at: folder).count == 30)
        #expect(try await client.commits(limit: 2, at: folder).map(\.title) == ["35", "34"])
        #expect(try await client.commits(on: main, limit: 31, at: folder).count == 31)
    }

    /// git reads a negative limit as none, and refuses one that is larger than 32 bits.
    @Test(arguments: [(0, 0), (-1, 0), (.min, 0), (1, 1), (Int(Int32.max), 3), (Int(Int32.max) + 1, 3), (.max, 3)])
    func anyLimitWorks(limit: Int, count: Int) async throws {
        let repository = try await TestRepository.new()
        try await repository.add(RawCommit("1"), RawCommit("2"), RawCommit("3"))
        #expect(try await repository.client.commits(limit: limit, at: repository.url).count == count)
    }

    @Test func eachFieldIsRead() async throws {
        let repository = try await TestRepository.make()
        var raw = RawCommit("Title\n\nBody\n")
        raw.author = "Ann O'Author Jr. <ann@example.com> 1700000000 +0530"
        raw.committer = "カール <carl+git@example.com> 1700086400 -0800"
        try await repository.add(raw)
        let ids = try await repository.git("rev-parse", "HEAD", "HEAD~").split(separator: "\n").map(String.init)
        #expect(try await repository.client.commits(limit: 1, at: repository.url) == [Git.Commit(
            id: ids[0], parents: [ids[1]], title: "Title", body: "Body",
            author: Git.Person(name: "Ann O'Author Jr.", email: "ann@example.com"), authored: Date(timeIntervalSince1970: 1_700_000_000),
            committer: Git.Person(name: "カール", email: "carl+git@example.com"), committed: Date(timeIntervalSince1970: 1_700_086_400)
        )])
    }

    @Test func aMergeHasMoreParentsAndTheFirstCommitHasNone() async throws {
        let repository = try await TestRepository.new()
        try await repository.add(RawCommit("first", at: 1_700_000_000))
        let first = try await repository.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        try await repository.git("branch", "topic")
        try await repository.add(RawCommit("on topic", at: 1_700_000_001), to: "topic")
        var merge = RawCommit("merge", at: 1_700_000_002)
        merge.merged = ["refs/heads/topic^0"]
        try await repository.add(merge)
        let topic = try await repository.git("rev-parse", "topic").trimmingCharacters(in: .newlines)
        let parents = try await repository.client.commits(at: repository.url).map(\.parents)
        #expect(parents == [[first, topic], [first], []])
    }

    @Test(arguments: [
        ("Title", "Title", ""),
        ("One title\nover two lines\n\nBody\n", "One title over two lines", "Body"),
        ("Title\n\nA paragraph\nof two lines.\n\n\n  - After two empty lines\n\n\n", "Title", "A paragraph\nof two lines.\n\n\n  - After two empty lines"),
        ("🎉 Größer\n\n👩‍👩‍👧 e\u{301}\n", "🎉 Größer", "👩‍👩‍👧 e\u{301}"),
        ("", "", ""),
        ("\n \n", "", ""),
        ("\n\nTitle after empty lines\n", "Title after empty lines", ""),
        ("Title\n  \nBody after a line of spaces\n", "Title", "Body after a line of spaces"),
        ("Title\r\n\r\nWindows\r\nlines\r\n", "Title", "Windows\r\nlines"),
        ("%H %x00\n\n-----BEGIN PGP SIGNATURE-----\nquoted\n-----END PGP SIGNATURE-----\nmore\n", "%H %x00", "-----BEGIN PGP SIGNATURE-----\nquoted\n-----END PGP SIGNATURE-----\nmore"),
    ])
    func anyMessageIsReadExactly(message: String, title: String, body: String) async throws {
        let repository = try await TestRepository.new()
        // Another commit after it shows where its body ends.
        try await repository.add(RawCommit("before"), RawCommit(message))
        let commits = try await repository.client.commits(at: repository.url)
        #expect(commits.map(\.title) == [title, "before"])
        #expect(commits.map(\.body) == [body, ""])
        // A branch has the same commit.
        #expect(try await repository.client.branches(at: repository.url).map(\.latest) == [commits.first])
    }

    @Test func aMessageInAnotherEncodingIsReadToo() async throws {
        let repository = try await TestRepository.new()
        var raw = RawCommit("")
        raw.message = try #require("Größe\n\nÄnderung\n".data(using: .isoLatin1))
        raw.encoding = "ISO-8859-1"
        try await repository.add(raw)
        try await repository.git("config", "i18n.logOutputEncoding", "ISO-8859-1")
        let commit = try #require(try await repository.client.commits(at: repository.url).first)
        #expect(commit.title == "Größe")
        #expect(commit.body == "Änderung")
        #expect(try await repository.client.branches(at: repository.url).map(\.latest) == [commit])
    }

    @Test func aRepositoryWithoutCommitsHasNone() async throws {
        let repository = try await TestRepository.new()
        #expect(try await repository.client.commits(at: repository.url).isEmpty)
        #expect(try await repository.client.commits(limit: 0, at: repository.url).isEmpty)
        // git doesn't know the branch before its first commit.
        await #expect(throws: Git.Error.failed("bad revision 'main'")) {
            try await repository.client.commits(on: "main", at: repository.url)
        }
    }

    @Test func aFolderThatIsNotARepositorySaysSo() async throws {
        let folder = try TestRepository.emptyFolder()
        await #expect(throws: Git.Error.notARepository) { try await folder.client.commits(at: folder.url) }
    }

    /// A name that starts with "-" is no option.
    @Test(arguments: ["nope", "-x", "--all", "--max-count=0", "", "x does not have any commits yet"])
    func anUnknownNameSaysSo(name: String) async throws {
        let repository = try await TestRepository.make()
        await #expect(throws: Git.Error.failed("bad revision '\(name)'")) {
            try await repository.client.commits(on: name, at: repository.url)
        }
    }

    @Test func aNameIsABranchATagOrACommit() async throws {
        let repository = try await TestRepository.make()
        try await repository.git("branch", "feature/x")
        try await repository.git("tag", "-a", "v1", "-m", "one")
        try await repository.add(RawCommit("second"))
        let first = try await repository.git("rev-parse", "HEAD~").trimmingCharacters(in: .newlines)
        for name in ["feature/x", "v1", first, String(first.prefix(10))] {
            #expect(try await repository.client.commits(on: name, at: repository.url).map(\.id) == [first])
        }
        // A file with that name is something else.
        repository.write("v1", "a file\n")
        #expect(try await repository.client.commits(on: "v1", at: repository.url).map(\.id) == [first])
    }

    /// For git, the plain name is the tag.
    @Test func aBranchIsMeantAlsoWhenATagHasItsName() async throws {
        let repository = try await TestRepository.make()
        try await repository.git("tag", "main")
        try await repository.add(RawCommit("second"))
        let main = try #require(try await repository.client.branches(at: repository.url).first)
        #expect(try await repository.client.commits(on: main, at: repository.url).map(\.title) == ["second", "first"])
        #expect(try await repository.client.commits(on: main, limit: 1, at: repository.url).map(\.title) == ["second"])
        #expect(try await repository.client.commits(on: "main", at: repository.url).map(\.title) == ["first"])
    }

    @Test func aFolderBelowTheTopGivesTheSame() async throws {
        let repository = try await TestRepository.make()
        try await repository.add(RawCommit("second"))
        let below = repository.folder("docs/deep")
        #expect(try await repository.client.commits(at: below).map(\.title) == ["second", "first"])
    }

    @Test func aRepositoryWithoutAFolderOfFilesHasCommitsAndBranches() async throws {
        let remote = try await TestRepository.bare()
        try await remote.add(RawCommit("first"))
        #expect(try await remote.client.commits(at: remote.url).map(\.title) == ["first"])
        #expect(try await remote.client.branches(at: remote.url).map(\.name) == ["main"])
        // The same for the folder inside a usual repository where git keeps everything.
        let repository = try await TestRepository.make()
        let history = repository.url.appending(path: ".git")
        #expect(try await repository.client.commits(at: history).map(\.title) == ["first"])
        #expect(try await repository.client.branches(at: history).map(\.name) == ["main"])
    }

    /// Each of these changes what `git log` or `git for-each-ref` prints.
    @Test func thePersonsSettingsDontChangeTheAnswer() async throws {
        let repository = try await TestRepository.make()
        let key = repository.url.appending(path: ".git/key").path(percentEncoded: false)
        _ = try await ProcessRunner().run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "test", "-f", key], timeout: 30)
        try await repository.git("config", "gpg.format", "ssh")
        try await repository.git("config", "user.signingKey", key)
        try await repository.git("commit", "--allow-empty", "-S", "-m", "signed\n\nbody")
        #expect(try await repository.git("cat-file", "-p", "HEAD").contains("BEGIN SSH SIGNATURE"))
        let commits = try await repository.client.commits(at: repository.url)
        let branches = try await repository.client.branches(at: repository.url)
        #expect(commits.map(\.title) == ["signed", "first"])

        for (name, value) in [
            ("log.showSignature", "true"), ("log.decorate", "full"), ("log.abbrevCommit", "true"), ("log.date", "relative"),
            ("log.follow", "true"), ("log.diffMerges", "separate"), ("format.pretty", "fuller"), ("color.ui", "always"),
            ("core.abbrev", "5"), ("i18n.logOutputEncoding", "UTF-16"), ("i18n.commitEncoding", "ISO-8859-1"),
            ("branch.sort", "-committerdate"), ("column.ui", "always"), ("core.warnAmbiguousRefs", "false"),
        ] {
            try await repository.git("config", name, value)
            #expect(try await repository.client.commits(at: repository.url) == commits, "with \(name)")
            #expect(try await repository.client.branches(at: repository.url) == branches, "with \(name)")
        }
    }
}
