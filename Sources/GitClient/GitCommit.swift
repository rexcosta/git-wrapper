import Foundation

extension Git {
    /// A commit, without its changes.
    public struct Commit: Sendable, Hashable, Identifiable {
        /// The full hash.
        public let id: String
        /// The hashes of the commits before it. None: the first commit. Two or more: a merge.
        public let parents: [String]
        /// The first paragraph of the message, in one line.
        public let title: String
        /// The rest of the message, without empty lines at its end.
        public let body: String
        /// Who made the change.
        public let author: Person
        public let authored: Date
        /// Who made this commit of it, such as in a rebase.
        public let committer: Person
        public let committed: Date

        public init(
            id: String, parents: [String], title: String, body: String, author: Person, authored: Date, committer: Person,
            committed: Date
        ) {
            self.id = id
            self.parents = parents
            self.title = title
            self.body = body
            self.author = author
            self.authored = authored
            self.committer = committer
            self.committed = committed
        }
    }

    /// The author or the committer of a commit, as git has recorded them.
    public struct Person: Sendable, Hashable {
        public let name: String
        public let email: String

        public init(name: String, email: String) {
            self.name = name
            self.email = email
        }
    }
}

extension Git.Commit {
    /// The fields for `git log -z --format=…`. Each ends with NUL, which no message can have.
    static let format = "%H%x00%P%x00%s%x00%b%x00%an%x00%ae%x00%at%x00%cn%x00%ce%x00%ct"

    /// Reads what git prints with `format`.
    static func list(from output: Data) -> [Git.Commit] {
        let fields = output.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        return stride(from: 0, through: fields.count - 10, by: 10).map { Git.Commit(fields: Array(fields[$0..<$0 + 10])) }
    }

    private init(fields: [String]) {
        func date(_ seconds: String) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds) ?? 0) }
        var body = fields[3]
        while body.last?.isNewline == true { body.removeLast() }
        self.init(
            id: fields[0], parents: fields[1].split(separator: " ").map(String.init), title: fields[2], body: body,
            author: Git.Person(name: fields[4], email: fields[5]), authored: date(fields[6]),
            committer: Git.Person(name: fields[7], email: fields[8]), committed: date(fields[9])
        )
    }
}
