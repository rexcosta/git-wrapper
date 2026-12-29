# git-wrapper

A Swift package that runs `git` for Mac apps. `Git.client()` has typed calls for local repositories: the status, the branches and the commits, and checkout, stage, commit, pull, push and fetch. `run` takes any other git command. It works with any remote, and logins stay with git and SSH: the package never sees them.

## Requirements

- macOS 14 or later
- Swift 6.2 or later
- git, from the developer tools (`xcode-select --install`) or `brew install git`

## What it does

Each call runs git in the folder you pass.

- **Status:** the branch, its upstream, how far ahead and behind it is, each change (staged and unstaged, renames with their original path, conflicts) and the untracked files. Paths with spaces or newlines are read exactly. Status paths are relative to the repository's top folder, whichever folder you pass, and `stage` takes paths the same way, so what `status` lists can go straight to `stage`. Reading the status takes no lock, so it never gets in the way of your own git commands.
- **Branches:** `branches` gives the local ones, and `remoteBranches` those of the remotes, as the last fetch, pull or push saw them. Each has its name, the branch it follows, its latest commit, and whether it is checked out. `origin/HEAD` isn't listed, because it only points to another branch. `currentBranch` gives a name alone.
- **Commits:** `commits` gives the newest 30 of what is checked out. Pass `on:` for a `Git.Branch`, or for the name of a branch, a tag or a commit, and `limit:` for more: `Int.max` reads every one. A commit has its ID, its parents, the title and the body of its message, and who wrote it, who committed it, and when. In a repository without commits, the list is empty. A name that git doesn't know throws. Your git settings, such as `log.showSignature`, don't change the answer.
- **Pull** fast-forwards only: when the branch and its remote have both changed, it throws `.diverged` instead of merging. A branch's **first push** publishes it on `origin` under its own name and sets that as its upstream; so does the first push of a branch whose upstream has another name, such as one started from `origin/main`.
- **Any other command:** `run` gives what git printed, as `Data`. A command can get input, and a time limit of its own. The input goes through a file without a name and not through a pipe: writing to a pipe can end your app when git ends before it has read everything.
- **No prompts:** git's terminal prompts are off, and SSH runs in batch mode, keeping your `core.sshCommand`. A login git can't use without asking throws `.authenticationFailed`. With `usesTerminal` on in the settings, both may ask instead (see "The terminal"). `run` doesn't change how SSH asks: without a terminal, its questions fail.
- **Names stay names:** `stage` takes paths after `--`, and never as patterns or pathspec magic: `photo[1].jpg` is that file only. `checkout` checks a branch name with `git check-ref-format` first, `commits` takes a name after `--end-of-options`, and `push` names `HEAD`, never the branch. The arguments of `run` go to git as they are.
- **Time:** by default, 30 seconds for local commands (`timeout`), and 10 minutes (`longTimeout`) for `pull`, `push` and `fetch`, and for `commit` and `checkout`, whose hooks may run tests or download large files. See "Settings".
- **Errors:** every call throws a `Git.Error`, as a typed throw, so `catch` gets a `Git.Error`. Its `message` has words an app can show: git is missing, not a repository, nothing to commit, the remote refused the login or the push, a question needed a terminal, the branches diverged, or git's own words.
- **Finding git:** an app started from the Finder doesn't get the shell's `PATH`, so the package also looks in the folders that Homebrew, MacPorts and others use. Apple's `/usr/bin/git` only stands in for the git of the developer tools. The package runs that git itself, and never the stand-in: without the tools, it would open their install dialog. `isInstalled` says whether there is a git.

### The terminal

By default, `Git.client()` starts git without your app's terminal, so nothing waits for a person. A program that has to ask something anyway, such as a hook that reads the terminal, fails at once, and the call throws `.needsTerminal`. A call that is cancelled or times out also stops what git started, such as ssh.

A command-line tool can turn on `usesTerminal` in the settings to share its terminal instead. git and SSH may then ask there for a passphrase, a login or a hook's answer, and the call waits for the answer, up to its time limit. Ctrl-C in that terminal stops them too; a cancelled call stops only git itself.

One question is out of the package's reach: the passphrase for a signed commit, which gpg-agent asks for on its own. With pinentry-mac it is a dialog; a terminal pinentry can still ask in a terminal.

### Settings

`Git.client(settings:)` takes the choices and limits of the client. Start from `.defaults` and change only what you need:

```swift
var settings = Git.Settings.defaults
settings.usesTerminal = true   // for a command-line tool (see "The terminal")
settings.longTimeout = 20 * 60
let git = Git.client(settings: settings)
```

- **`usesTerminal`:** off.
- **`timeout`:** 30 seconds, for local commands. `run` also takes a `timeout:` for one call.
- **`longTimeout`:** 10 minutes, for `pull`, `push`, `fetch`, `commit` and `checkout`.
- **`executable`:** nil, for the git that is found on this Mac. With another one, such as a git inside your app, only that one counts.
- **`environment`:** nil, for your app's own environment. Otherwise it is all that git gets, besides three values that the package sets itself: `LC_ALL`, `GIT_OPTIONAL_LOCKS` and, without the terminal, `GIT_TERMINAL_PROMPT`.
- Times are in seconds. A time under 1 second, or NaN, becomes 1 second, and `.infinity` means no limit.

For repositories that belong to your app and not to a person, an environment of your own keeps the person's settings out:

```swift
let git = Git.client(settings: Git.Settings(environment: [
    "PATH": "/usr/bin:/bin",
    "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_AUTHOR_NAME": "My App", "GIT_AUTHOR_EMAIL": "app@example.com",
    "GIT_COMMITTER_NAME": "My App", "GIT_COMMITTER_EMAIL": "app@example.com",
]))
```

## Example

```swift
import Foundation
import GitClient

let git = Git.client()
let folder = URL(filePath: "/path/to/repository")
do {
    for branch in try await git.branches(at: folder) {
        print(branch.isCurrent ? "*" : " ", branch.name, branch.latest.title)
    }
    for commit in try await git.commits(limit: 10, at: folder) {
        print(commit.id.prefix(8), commit.authored.formatted(), commit.author.name, commit.title)
    }

    let status = try await git.status(at: folder)
    if !status.isClean {
        try await git.stage(["."], at: folder)
        try await git.commit(message: "Save my work", at: folder)
        try await git.push(at: folder)
    }
} catch {
    // `error` is a Git.Error.
    print(error.message)
}
```

For anything the typed calls don't cover, use `run`:

```swift
let readme = try await git.run(["show", "HEAD:README.md"], at: folder)
print(String(decoding: readme, as: UTF8.self))

// With input: git keeps the text in the repository, and gives its ID.
let id = try await git.run(["hash-object", "-w", "--stdin"], input: Data("hello\n".utf8), at: folder)
```

## Testing your own code

Pass your code an `any Git.Client`, and in its tests pass a fake that conforms to that protocol. The models have public initializers, so a fake can make them:

```swift
struct FakeGit: Git.Client {
    var commits: [Git.Commit]

    func commits(on name: String?, limit: Int, at directory: URL) async throws(Git.Error) -> [Git.Commit] {
        commits
    }

    // …and the protocol's other methods.
}
```

A method added to the protocol later will come with a default that throws `Git.Error.notSupported`, so your fakes keep compiling.

## Use it in a project

Add the package to your `Package.swift`:

```swift
dependencies: [.package(url: "https://github.com/rexcosta/git-wrapper", from: "1.0.0")],
targets: [
    .target(name: "YourTarget", dependencies: [.product(name: "GitClient", package: "git-wrapper")]),
]
```

`from: "1.0.0"` takes the newest `1.x` version. To follow `main` instead, use `branch: "main"`.

An app can use `GHWrapper` from the package gh-wrapper too, for GitHub. But it shouldn't import that package's `GitWrapper` next to `GitClient`: both have a type `Git`.

## Tests

```sh
swift test
```

If `swift test` says it requires Xcode, put `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in front of it. The tests run real git in temporary folders. They don't need the network, and they don't read your git settings.
