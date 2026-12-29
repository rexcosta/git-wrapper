extension Git {
    /// A branch of the repository, or one of a remote as the last fetch, pull or push saw it.
    public struct Branch: Sendable, Hashable, Identifiable {
        /// Its full name, such as "refs/heads/main": a local branch can have the name of a remote one.
        public let id: String
        /// "main", or "origin/main" for one of a remote.
        public let name: String
        /// Whether it is checked out in the folder that was asked.
        public let isCurrent: Bool
        /// The branch that it follows, such as "origin/main". It can be gone from the remote, and it can be a local one.
        public let upstream: String?
        public let latest: Commit

        public init(id: String, name: String, isCurrent: Bool, upstream: String?, latest: Commit) {
            self.id = id
            self.name = name
            self.isCurrent = isCurrent
            self.upstream = upstream
            self.latest = latest
        }
    }
}

extension Git.Branch {
    /// For `git for-each-ref`: a line for each branch, with its fields separated by NUL. No name can have either.
    ///
    /// `lstrip` only takes "refs/heads/" away, or "refs/remotes/". `short` makes "heads/main" of a name that a tag has
    /// too.
    static let format = "%(objectname)%00%(refname)%00%(refname:lstrip=2)%00%(HEAD)%00%(upstream:lstrip=2)%00%(symref)"

    /// Reads such a line. `commits` has the commits by their id, which is the first field.
    init?(line: Substring, commits: [String: Git.Commit]) {
        let fields = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 6, let latest = commits[fields[0]] else { return nil }
        // `origin/HEAD` is no branch: it only points to one. A local name can do that too, and be checked out.
        guard fields[5].isEmpty || fields[1].hasPrefix("refs/heads/") else { return nil }
        self.init(
            id: fields[1], name: fields[2], isCurrent: fields[3] == "*", upstream: fields[4].isEmpty ? nil : fields[4],
            latest: latest
        )
    }
}
