import Foundation

/// Where git is on this Mac. It looks at the disk only, and starts nothing.
enum GitLocator {
    /// With `chosen`, that git is the only one that counts.
    static func find(chosen: URL?) -> String? {
        let environment = ProcessInfo.processInfo.environment
        let chosenTools = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")
        return find(
            chosen: chosen?.path(percentEncoded: false), path: environment["PATH"] ?? "",
            developerDirectories: developerDirectories(environment: environment, chosen: chosenTools), isProgram: isProgram
        )
    }

    /// An app started from the Finder doesn't get the shell's PATH, so the folders package managers use are searched
    /// too.
    ///
    /// /usr/bin/git is Apple's stand-in for the git of the developer tools. It never runs: without the tools it opens
    /// their install dialog, and with them it only takes longer than their own git, which takes its place here.
    static func find(
        chosen: String? = nil, path: String, developerDirectories: [String], isProgram: (String) -> Bool
    ) -> String? {
        let standIn = "/usr/bin/git"
        // The folder can be Xcode itself. One whose git is the stand-in ("/") has none of its own.
        let gitOfTheTools = developerDirectories
            .flatMap { ["\($0)/usr/bin/git", "\($0)/Contents/Developer/usr/bin/git"] }.map(plain)
            .first { $0 != standIn && isProgram($0) }
        let folders = path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]
        return (chosen.map { [$0] } ?? folders.map { "\($0)/git" }).map(plain)
            .compactMap { $0 == standIn ? gitOfTheTools : $0 }
            .first(where: isProgram)
    }

    /// Where the developer tools can be: in DEVELOPER_DIR, or in the folder that `xcode-select` chose. Without a choice,
    /// macOS looks for Xcode and then for the Command Line Tools.
    static func developerDirectories(environment: [String: String], chosen: String?) -> [String] {
        if let folder = environment["DEVELOPER_DIR"], !folder.isEmpty { return [folder] }
        return chosen.map { [$0] } ?? ["/Applications/Xcode.app", "/Library/Developer/CommandLineTools"]
    }

    /// The same path, written plainly: "/usr/bin//git", "/usr/bin/./git" and "/bin/../usr/bin/git" are "/usr/bin/git".
    private static func plain(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    /// Whether it can be run. A folder counts as executable too.
    private static func isProgram(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
}
