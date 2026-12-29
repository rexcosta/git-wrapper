import Foundation
import Testing
@testable import GitClient

/// No test needs a certain git on this Mac: each says what is there.
@Suite struct GitLocatorTests {
    private let tools = "/Library/Developer/CommandLineTools"
    private var gitOfTheTools: String { "\(tools)/usr/bin/git" }

    @Test func thePathWins() {
        let installed: Set = ["/custom/bin/git", "/opt/homebrew/bin/git", "/usr/bin/git", gitOfTheTools]
        #expect(GitLocator.find(path: "/custom/bin:/usr/bin", developerDirectories: [tools], isProgram: installed.contains) == "/custom/bin/git")
    }

    /// Running the stand-in without the developer tools opens their install dialog.
    @Test func theGitOfTheDeveloperToolsTakesThePlaceOfApplesStandIn() {
        #expect(GitLocator.find(path: "/usr/bin:/bin", developerDirectories: [tools], isProgram: ["/usr/bin/git"].contains) == nil)
        for path in ["/usr/bin:/bin", "/bin", ""] {
            #expect(GitLocator.find(path: path, developerDirectories: [tools], isProgram: ["/usr/bin/git", gitOfTheTools].contains) == gitOfTheTools)
        }
    }

    @Test func itAlsoTakesItsPlaceInTheOrderOfThePath() {
        let installed: Set = ["/usr/bin/git", gitOfTheTools, "/opt/homebrew/bin/git"]
        #expect(GitLocator.find(path: "/usr/bin:/opt/homebrew/bin", developerDirectories: [tools], isProgram: installed.contains) == gitOfTheTools)
        #expect(GitLocator.find(path: "/bin", developerDirectories: [tools], isProgram: installed.contains) == "/opt/homebrew/bin/git")
    }

    @Test func homebrewsGitServesAMacWithoutTheDeveloperTools() {
        let installed: Set = ["/usr/bin/git", "/opt/homebrew/bin/git"]
        #expect(GitLocator.find(path: "/usr/bin:/bin", developerDirectories: [tools], isProgram: installed.contains) == "/opt/homebrew/bin/git")
    }

    @Test(arguments: ["/usr/bin/", "/usr//bin", "/usr/bin/.", "/bin/../usr/bin", "/usr/../usr/bin/"])
    func applesStandInSpelledAnotherWayIsStillTheStandIn(path: String) {
        let installed: Set = ["/usr/bin/git", "/usr/bin//git", "/usr//bin/git", "/usr/bin/./git", "/bin/../usr/bin/git"]
        #expect(GitLocator.find(path: path, developerDirectories: [tools], isProgram: installed.contains) == nil)
    }

    @Test(arguments: ["", "/"])
    func aDeveloperFolderWhoseGitIsTheStandInDoesntCount(folder: String) {
        let installed: Set = ["/usr/bin/git", "//usr/bin/git"]
        #expect(GitLocator.find(path: "/usr/bin", developerDirectories: [folder], isProgram: installed.contains) == nil)
    }

    /// `man xcode-select` allows both in DEVELOPER_DIR.
    @Test(arguments: ["/Applications/Xcode.app", "/Applications/Xcode.app/Contents/Developer"])
    func theDeveloperFolderCanBeXcodeItself(folder: String) {
        let git = "/Applications/Xcode.app/Contents/Developer/usr/bin/git"
        #expect(GitLocator.find(path: "/usr/bin", developerDirectories: [folder], isProgram: [git].contains) == git)
    }

    @Test func theDeveloperFolderIsTheOneOfTheEnvironmentOrTheChosenOne() {
        #expect(GitLocator.developerDirectories(environment: ["DEVELOPER_DIR": "/Dev"], chosen: "/Other") == ["/Dev"])
        #expect(GitLocator.developerDirectories(environment: ["DEVELOPER_DIR": ""], chosen: "/Other") == ["/Other"])
        #expect(GitLocator.developerDirectories(environment: [:], chosen: "/Other") == ["/Other"])
    }

    /// As for Apple's stand-in itself, which looks there when nobody ever ran `xcode-select`.
    @Test func withoutAChoiceXcodeAndTheCommandLineToolsCount() {
        let folders = GitLocator.developerDirectories(environment: ["DEVELOPER_DIR": ""], chosen: nil)
        for git in [gitOfTheTools, "/Applications/Xcode.app/Contents/Developer/usr/bin/git"] {
            #expect(GitLocator.find(path: "/usr/bin", developerDirectories: folders, isProgram: ["/usr/bin/git", git].contains) == git)
        }
    }

    // MARK: A git that the settings name

    @Test func aChosenGitIsTheOnlyOneThatCounts() {
        let installed: Set = ["/mine/git", "/custom/bin/git", "/usr/bin/git", gitOfTheTools]
        #expect(GitLocator.find(chosen: "/mine/git", path: "/custom/bin", developerDirectories: [tools], isProgram: installed.contains) == "/mine/git")
        #expect(GitLocator.find(chosen: "/gone/git", path: "/custom/bin", developerDirectories: [tools], isProgram: installed.contains) == nil)
    }

    @Test func applesStandInDoesntRunWhenItIsChosenEither() {
        #expect(GitLocator.find(chosen: "/usr/bin/git", path: "", developerDirectories: [tools], isProgram: ["/usr/bin/git"].contains) == nil)
        #expect(GitLocator.find(chosen: "/usr/bin/git", path: "", developerDirectories: [tools], isProgram: ["/usr/bin/git", gitOfTheTools].contains) == gitOfTheTools)
    }
}
