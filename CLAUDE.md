# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

Use Xcode's toolchain for every build and test. `xcode-select` points at the Command Line Tools, where SwiftPM can't find Swift Testing's `TestingMacros` plugin, so the test target doesn't compile there. That failure is not a code bug.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --build-tests                           # everything, tests included
swift test                                          # all tests
swift test --filter CommitsTests                    # one suite
swift test --filter 'CommitsTests/eachFieldIsRead'  # one test
```

## Architecture

A Swift package for macOS 14+, in Swift 6 language mode: every public type is `Sendable`, and every call uses typed throws. It has one product, target and module: `GitClient`. No target here can be named `GitWrapper` or `CommandRunning`: gh-wrapper has targets with these names, and SwiftPM refuses an app that uses both packages then.

- **`Git`** (`Git.swift`): the public API. `Git.client(settings:)` gives `any Git.Client`, the protocol with all the calls. The models are `Git.Status`, `Git.Branch`, `Git.Commit` and `Git.Person`, and each failure is a `Git.Error`.
- **`GitCommandLine`:** the client, internal. It runs `git -C <folder> …` through a `CommandRunner`, with `LC_ALL=C` and `GIT_OPTIONAL_LOCKS=0`.
- **`CommandRunner` and `ProcessRunner`:** start a command with swift-subprocess, which gives input, timeouts and cancellation. Tests put a stub in its place.
- **`GitLocator`:** finds git. It looks at the disk only.

### What the code relies on

- **Failures:** `GitCommandLine.error(for:)` recognizes them by git's English words on standard error. On standard output, it looks only at the last line, for "nothing to commit": for `run`, the rest can be any text.
- **Names and paths from outside:** paths go after `--` with `--literal-pathspecs`. `stage` runs in the repository's top folder: its paths are relative to it, as `status` gives them. `commits` puts a name between `--end-of-options` and `--`. `checkout` checks the name with `git check-ref-format` first, and `push` names `HEAD`, never the branch: a name that starts with "-" would be an option.
- **Commits** come from `git log` only, with fields separated by NUL, and with the options that keep a person's settings out (`--no-show-signature`, `--encoding=UTF-8`). `branches` asks `git for-each-ref` for the names and IDs, and `git log` for the commits: `for-each-ref` reads messages by other rules, so a branch's `latest` would differ from the same commit in `commits`.
- **A branch's full name** (`refs/heads/main`) is its `id`, and `commits(on: branch)` uses it: for git, plain `main` is the tag when there is one.
- **Input** goes through a file without a name, never through a pipe: when git ends before it has read everything, writing to a pipe ends the app (SIGPIPE). `ProcessRunner` closes the file itself, because swift-subprocess leaves it open when it can't make its pipes.
- **`/usr/bin/git`** is Apple's stand-in, and never runs: without the developer tools, it opens their install dialog. `GitLocator` gives the tools' own git instead.

### The terminal

`usesTerminal` is off by default in `Git.Settings` and `ProcessRunner`. Off: each command starts in a session of its own, without a terminal; `GIT_TERMINAL_PROMPT=0` and, for `pull`, `push` and `fetch`, SSH's `BatchMode=yes` are set; a program that needed to ask ("/dev/tty", "Device not configured") throws `needsTerminal`; and a cancel or a timeout signals the whole process group. On: git and SSH may ask in the app's terminal.

### To grow the API

- A method added to `Git.Client` gets a default in a protocol extension that throws `.notSupported("<method>")`, so apps' fakes keep compiling.
- Short forms (30 commits, no input) are extension methods with fewer parameters. One with the requirement's full signature would become its default implementation, and call itself.
- A new error case needs its `message`, and an arm in the hand-written `==` (it ignores `underlying`).
- A new limit, such as a timeout, is a field of `Git.Settings` with today's value as its default, not a `static let`. For a time limit, its `didSet` and the `init` apply `asTimeLimit`, so it is at least 1 second.

## Rules

- The package is for any app: it doesn't know or name one.
- The package never reads, stores or passes on a login: git and SSH keep them.
- Never build a command from a string or run it through a shell: arguments go to `git` one by one.
- No singletons: no `static let shared`, `live` or `default` instance of a client or runner. Callers build `Git.client()` and pass it in. Plain constants are fine.
- Keep `README.md` and the design spec in step with changes to public behavior.
- Doc comments, the README and the spec use short, plain sentences that say what a thing does and why. Write new ones the same way.

## Tests

Swift Testing (`@Suite`, `@Test`, `#expect`), not XCTest. No test needs the network or a certain git, and none reads the person's settings.

- **`TestRepository`:** real git in a temporary folder that goes with the object, with a bare repository as the remote. Its git gets a fixed environment and nothing else. `add` makes commits exactly as a test wants them, with `git fast-import`: `git commit` would tidy up the message.
- **`StubRunner`:** where only the arguments matter.
- **Exit tests** (`#expect(processExitsWith: .success)`): for what counts in the whole process, such as open files and signals.

## Docs

These docs are local: `.gitignore` keeps `docs/superpowers/` out of the repository.

- `docs/superpowers/specs/2026-12-29-git-wrapper-design.md`: the design, with what was decided and why. Read it before changing the public API.

## PRs

- Do not use `git push` for the `main` branch. Make each change in a branch, and send the branch as a PR.
- Before you make a PR, use the `pr-description` agent. Tell the agent which checks you did.
- Show the title and the body from the agent to the user before you make the PR.
- Do not merge a PR. The user merges the PRs.
