import Foundation
import Testing
@testable import GitClient

@Suite struct BranchesTests {
    /// A clone of a repository with the branches main and topic.
    private func clone() async throws -> TestRepository {
        let remote = try await TestRepository.make()
        try await remote.git("branch", "topic")
        try await remote.add(RawCommit("on topic"), to: "topic")
        return try await TestRepository.clone(of: remote)
    }

    @Test func eachFieldIsRead() async throws {
        let repository = try await clone()
        try await repository.git("branch", "--no-track", "feature/x")
        try await repository.add(RawCommit("on x"), to: "feature/x")
        try await repository.git("branch", "--no-track", "Zeta")
        let main = try #require(try await repository.client.commits(on: "main", at: repository.url).first)
        let x = try #require(try await repository.client.commits(on: "feature/x", at: repository.url).first)
        #expect(x.title == "on x")
        // Two of them have the same commit.
        #expect(try await repository.client.branches(at: repository.url) == [
            Git.Branch(id: "refs/heads/Zeta", name: "Zeta", isCurrent: false, upstream: nil, latest: main),
            Git.Branch(id: "refs/heads/feature/x", name: "feature/x", isCurrent: false, upstream: nil, latest: x),
            Git.Branch(id: "refs/heads/main", name: "main", isCurrent: true, upstream: "origin/main", latest: main),
        ])
    }

    /// `origin/HEAD`, which a clone has, only points to another one.
    @Test func theBranchesOfARemoteComeWithoutItsHead() async throws {
        let repository = try await clone()
        #expect(try await repository.git("branch", "--remotes").contains("origin/HEAD"))
        let main = try #require(try await repository.client.commits(on: "origin/main", at: repository.url).first)
        let topic = try #require(try await repository.client.commits(on: "origin/topic", at: repository.url).first)
        #expect(try await repository.client.remoteBranches(at: repository.url) == [
            Git.Branch(id: "refs/remotes/origin/main", name: "origin/main", isCurrent: false, upstream: nil, latest: main),
            Git.Branch(id: "refs/remotes/origin/topic", name: "origin/topic", isCurrent: false, upstream: nil, latest: topic),
        ])
        #expect(topic.title == "on topic")
    }

    @Test func aRemoteBranchCanBeAskedForItsCommits() async throws {
        let repository = try await clone()
        let topic = try #require(try await repository.client.remoteBranches(at: repository.url).last)
        #expect(try await repository.client.commits(on: topic, at: repository.url).map(\.title) == ["on topic", "first"])
    }

    /// git's own short names are then "heads/main" and "remotes/origin/main".
    @Test func aNameStaysPlainWhenATagOrAnotherBranchHasIt() async throws {
        let repository = try await clone()
        try await repository.git("branch", "--no-track", "origin/main")
        try await repository.git("tag", "main")
        let branches = try await repository.client.branches(at: repository.url)
        #expect(branches.map(\.name) == ["main", "origin/main"])
        #expect(branches.map(\.upstream) == ["origin/main", nil])
        let all = try await branches + repository.client.remoteBranches(at: repository.url)
        #expect(Set(all.map(\.id)).count == 4)
    }

    @Test func aBranchCanFollowALocalOneOrOneThatIsGone() async throws {
        let repository = try await clone()
        try await repository.git("branch", "--track", "local", "main")
        try await repository.git("branch", "--track", "gone", "origin/topic")
        try await repository.git("branch", "--remotes", "--delete", "origin/topic")
        let branches = try await repository.client.branches(at: repository.url)
        #expect(branches.map(\.name) == ["gone", "local", "main"])
        #expect(branches.map(\.upstream) == ["origin/topic", "main", "origin/main"])
    }

    /// Such as "master" in a repository that has moved to "main".
    @Test func aLocalNameThatPointsToAnotherBranchIsListed() async throws {
        let repository = try await TestRepository.make()
        try await repository.git("symbolic-ref", "refs/heads/master", "refs/heads/main")
        #expect(try await repository.client.branches(at: repository.url).map(\.name) == ["main", "master"])
    }

    @Test func noneIsCurrentWhenNoBranchIsCheckedOut() async throws {
        let repository = try await TestRepository.make()
        try await repository.git("-c", "advice.detachedHead=false", "checkout", "--detach")
        #expect(try await repository.client.branches(at: repository.url).map(\.isCurrent) == [false])
    }

    @Test func eachFolderOfARepositoryHasItsOwnCurrentBranch() async throws {
        let repository = try await TestRepository.make()
        let other = try TestRepository.emptyFolder()
        try await repository.git("worktree", "add", "-b", "topic", other.url.path(percentEncoded: false))
        #expect(try await repository.client.branches(at: repository.url).filter(\.isCurrent).map(\.name) == ["main"])
        #expect(try await other.client.branches(at: other.url).filter(\.isCurrent).map(\.name) == ["topic"])
    }

    @Test func aRepositoryWithoutCommitsHasNone() async throws {
        let repository = try await TestRepository.new()
        #expect(try await repository.client.branches(at: repository.url).isEmpty)
        #expect(try await repository.client.remoteBranches(at: repository.url).isEmpty)
    }

    @Test func aFolderThatIsNotARepositorySaysSo() async throws {
        let folder = try TestRepository.emptyFolder()
        await #expect(throws: Git.Error.notARepository) { try await folder.client.branches(at: folder.url) }
        await #expect(throws: Git.Error.notARepository) { try await folder.client.remoteBranches(at: folder.url) }
    }
}
