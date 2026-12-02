# DMDevKit

DMDevKit is the shared development and CI tooling of DMAction, DMVariableBlurView and DMUnLoader.
It is not a library for apps. Each of those repositories uses it through a nested `Tools/Package.swift`, so their root manifests
and the dependencies of their consumers stay unchanged. The tooling is a command line tool, `devkit`, that runs the shared scripts
against the repository it is started in.

<p align="center">
  <img src="./Documentation/DMDevKit-main.svg?raw=true" alt="DMDevKit: shared development and CI tooling. Three panels: CLI with a terminal, Scripts with stacked documents, and Simulator with a phone and power button. Shared tools for the DM libraries, built as a Swift CLI for macOS." style="max-height: 400px; aspect-ratio: 1536/1024; object-fit: scale-down;">
</p>

## Commands

Run from inside a repository that has a nested `Tools/Package.swift` depending on DMDevKit:

```
swift run --package-path Tools devkit <command> [arguments]
swift run --package-path Tools devkit --help
```

A job without Swift, such as a filter job on Linux, starts a command whose script is Bash from a checkout of DMDevKit with
`Sources/devkit/Resources/run.sh <command>`; see [run.sh](Documentation/CLI.md#without-swift-runsh) in the reference.

`devkit <command> --help` prints the header of the script of a command, and `devkit --json <command> [arguments]` runs it and
prints one JSON document in place of its output: the command, its arguments, a status, the exit status, the text it printed, and
the result it describes. `devkit --help --json` prints the catalog of the commands. The
[reference](Documentation/CLI.md#json-output-and-help) has the shapes.

| Command | What it does |
|---|---|
| `prepare-simulator <device type name> <version> [iOS\|watchOS]` | Boots a simulator for the device type and OS version and prints its UDID on standard output; progress goes to standard error. |
| `lint [--analyze <xcodebuild log>]` | Lints the repository with the SwiftLint version pinned in `.swiftlint.yml`, which must be a version in the checksum table of DMDevKit (else status 2); a warning fails the run. `--analyze` also runs the analyzer rules on the compiler invocations of the log of a build whose DerivedData is still on disk. |
| `check-lint-contract` | Proves that the lint rules of the repository fire where the fixtures in `Fixtures/Lint` expect them and nowhere else. Needs `SOURCE_DIR` and `RULES` in `devkit.conf`; `FIXTURE_DIR` defaults to `Fixtures/Lint`. Needs `python3`. |
| `check-api [--update \| --since <ref> \| --self-test]` | Compares the public interface of the library with the committed baseline `Fixtures/API/public-interface.txt`; `--update` rewrites the baseline, `--since <ref>` lists the lines the baseline lost, changed or gained since a git ref without a compiler, `--self-test` runs the normalizer cases that DMDevKit carries. Needs `MODULE` and `SOURCE_DIR` in `devkit.conf` (and `SWIFT_FLAGS`, `LIBRARY_EVOLUTION`, `DEPENDENCIES`, `PREPARE` as the library needs them); `LIBRARY_EVOLUTION` is `no` unless it says `yes`. Compiles with the iOS simulator SDK through `xcrun`. Exit statuses: 0 the same, 1 different, 2 could not run; with `--since` also 3 (lines only added) and 4 (the ref holds no baseline). Work files are in `.build/devkit/check-api`. |
| `check-release [--notes] <version> \| --self-test` | Checks a release version before a tag is pushed: the newest heading of `CHANGELOG.md` is `## [<version>] - <date>` with a real date, the podspec of a repository with a pod names `FROZEN_POD_VERSION`, the heading below it names the highest release tag below the version that the commit reaches, and a release that removed or changed a line of the interface since that tag (`check-api --since`) or declares breaking changes in its notes raises the major version. Lines that were only added pass with a reminder to review them. `--notes <version>` prints the section of the changelog and reads no `devkit.conf`; `--self-test` runs the decisions of the script in scratch repositories. Needs `git`, `python3` and, for a repository with a pod, `FROZEN_POD_VERSION` and `MODULE` (or `PODSPEC`, relative to the repository root) in `devkit.conf`; a missing one, or a podspec that is not there, is status 2. A repository without a pod sets `COCOAPODS="none"` there instead: no podspec is read, every other check runs, and `FROZEN_POD_VERSION`, `PODSPEC`, a `*.podspec` or `*.podspec.json` in the repository root (a hidden one too), or another value of `COCOAPODS` is status 2. A `Scripts/check-api-digester.sh` of the repository, if there is one, is also asked about breaks. A `SECURITY.md` of the repository, if there is one, must have a row for the release in its table of supported versions (`\| 1.2.x \| yes \|`; `M.m.x`, `M.m.*`, `M.x` and `M.*` are read, in any letter case); no covering row or a covering `no` is not ready, and a file with no such table is status 2. A changelog that uses link lines (`[1.2.0]: <url>`) must have the line of the release and, if it has an `[Unreleased]` line, one that compares from the release (`.../compare/<version>...HEAD`); a changelog without link lines is not asked for any. Exit statuses: 0 ready, 1 not ready, 2 usage or a comparison that could not be made. |
| `export-coverage <xcresult> <target> <output>` | Exports the line coverage of the library target from an Xcode result bundle to LCOV (`xccov`), for the files under `Sources/<target>` of the repository. Run with `python3`. Exit 0 written, 1 the export failed (no executable file, a bad count, `xccov` failed; nothing is written), 2 not run through `devkit`. |
| `count-tests [--label <text>] <xcresult> <glob>...` | Checks that every test method of the files the globs name (git pathspecs, tracked files) ran and passed in the result bundle: `totalTestCount` and `passedTests` equal the number of methods, `failedTests` and `skippedTests` are 0, and the number is not 0. Needs `git`, `python3` and `xcrun`. Exit 0 agree, 1 the counts disagree, 2 the check could not be made (the search or `xcresulttool` failed, unreadable summary, wrong usage). A job whose tests may skip by design keeps its own reader. |
| `check-wrappers [<folder>]` | Proves that the scripts a library keeps at their old paths, which only forward to a `devkit` command, forward faithfully. The wrappers are the files that `WRAPPERS` lists in `devkit.conf` (names relative to the folder, which is `Scripts/` of the repository unless one is given; each the name of a command and `.sh`); no list is status 2, so a pass always means that named files were checked. Each wrapper runs in a scratch repository whose path holds a space, with a `swift` that records its call, and must: call `run --quiet --package-path Tools devkit <command> <arguments>` once from the repository root, whatever directory it was started in, with the arguments as given and none added; pass the status, standard output and standard error of `swift` through unchanged; end in `exec`; leave `DEVELOPER_DIR` as the caller had it, set or not set; pass standard input on byte for byte; and start with `#!/bin/bash`. Only `.sh` wrappers are checked. A `*.sh` file of the folder that `WRAPPERS` does not list fails the check when a line that is not a comment runs `devkit` (the word, then the name of one of its commands): list it, or stop it from running devkit. Exit statuses: 0 all hold, 1 one does not, 2 usage, a setting that is missing or wrong, or a wrapper missing from the folder. |
| `check-lint-tool` | Proves, with a fake archive and no network, that the SwiftLint helper stays whole when two runs overlap and removes an archive with a wrong checksum. |
| `swiftlint-fetch <version>` | Fetches a SwiftLint version into `.build/tools` of the repository, checked against the checksum table of DMDevKit, and prints the path of the tool. A version that is not in the table is status 2. |
| `ci-changes <event> <base> <ref>` (also `--classify`, `--check-workflow`, `--self-test`) | Tells a CI workflow whether a change needs the jobs that read the sources and documents (`light`) and the jobs that build and test (`heavy`), from the paths of a pull request or a push to `main`; anything it cannot decide runs every job. `--check-workflow` proves that every job of the workflow asks. Optional in `devkit.conf`: `CI_LIGHT_JOBS`, `CI_HEAVY_JOBS`, `CI_DOCUMENT_PATHS`, `CI_INERT_PATHS`. Needs no Swift: Bash, `git` and the usual tools of the system (the object of `--json` also needs `iconv`). Exit statuses: 0 decided or all hold, 1 a fault of the workflow or a failed case, 2 usage or a check that cannot be made. |
| `check-cli-docs [--expect <name>...] \| --self-test` | Checks that the command line section of `README.md` has an entry with an example for every command of `WRAPPERS` and of the local tool that `CLI_CATALOG` names, or for the names of `--expect`, and runs the examples marked `cli:run` to compare their JSON, so run it only on changes that you would run as code, in a job with no secrets. Needs `python3`. Exit statuses: 0 all documented, 1 findings, 2 usage or a check that cannot be made. |
| `check-warnings <xcodebuild log> [--expect-compiled <pathspec>]...` | Fails when a build log holds a warning that points into the files of the repository (not those under `.build/`), and proves that the build compiled: a log that never names the repository, or shows no Swift file of it compiled, is status 2. `--expect-compiled` also needs every tracked file that the pathspec names to show in a `SwiftCompile` line. Needs no Swift: Bash, `git` and the usual tools of the system. Exit statuses: 0 no warning, 1 a warning or a file that did not compile, 2 usage or a log that proves nothing. |

<!-- cli:begin -->
> [!TIP]
> One copy-paste example for each command. Usage, options, output and exit statuses are in the
> [command reference](Documentation/CLI.md), and `devkit --help` lists the commands. Every command also has a `--json`
> form that prints one JSON document, the envelope: its second line, and the document it prints under it.

<details>
<summary><code>devkit prepare-simulator</code>: boots a simulator and prints its UDID</summary>

```sh
swift run --package-path Tools devkit prepare-simulator "iPhone 17" 26.5
swift run --package-path Tools devkit --json prepare-simulator "iPhone 17" 26.5
```

```json
{"schema":1,"devkit":"0.8.0","command":"prepare-simulator","arguments":["iPhone 17","26.5"],"status":"ok","exit":0,"result":null,"text":"4F2A6B7C-0000-4D3E-8F9A-1B2C3D4E5F60\n","error":null}
```

</details>

<details>
<summary><code>devkit lint</code>: lints the repository with the pinned SwiftLint</summary>

```sh
swift run --package-path Tools devkit lint
swift run --package-path Tools devkit --json lint
```

```json
{"schema":1,"devkit":"0.8.0","command":"lint","arguments":[],"status":"ok","exit":0,"result":null,"text":"lint: no violations (SwiftLint 0.65.1) in 87 files.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-lint-contract</code>: proves that the lint rules of the repository fire</summary>

```sh
swift run --package-path Tools devkit check-lint-contract
swift run --package-path Tools devkit --json check-lint-contract
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-lint-contract","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-lint-contract: the 12 rules fire on 31 expected lines of 12 fixtures and on no other line.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-lint-tool</code>: proves that the SwiftLint helper stays whole</summary>

```sh
swift run --package-path Tools devkit check-lint-tool
swift run --package-path Tools devkit --json check-lint-tool
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-lint-tool","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-lint-tool: ok   the tool stays whole while another run unpacks\ncheck-lint-tool: ok   the new tool replaces the old one by a rename\ncheck-lint-tool: ok   two first-time runs at once both succeed\ncheck-lint-tool: ok   a wrong checksum is removed and never unpacked\ncheck-lint-tool: ok   a failed download and a failed unpack leave nothing behind\ncheck-lint-tool: the 4 behaviours of swiftlint-tool.sh hold.\n","error":null}
```

</details>

<details>
<summary><code>devkit swiftlint-fetch</code>: fetches one SwiftLint version</summary>

```sh
swift run --package-path Tools devkit swiftlint-fetch 0.65.1
swift run --package-path Tools devkit --json swiftlint-fetch 0.65.1
```

```json
{"schema":1,"devkit":"0.8.0","command":"swiftlint-fetch","arguments":["0.65.1"],"status":"ok","exit":0,"result":null,"text":"/work/repo/.build/tools/swiftlint-0.65.1/swiftlint\n","error":null}
```

</details>

<details>
<summary><code>devkit check-api</code>: compares the public interface with its baseline</summary>

```sh
swift run --package-path Tools devkit check-api
swift run --package-path Tools devkit --json check-api
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-api","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-api: the public interface matches the baseline.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-release</code>: checks a release version before the tag</summary>

```sh
swift run --package-path Tools devkit check-release 1.2.0
swift run --package-path Tools devkit --json check-release 1.2.0
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-release","arguments":["1.2.0"],"status":"ok","exit":0,"result":null,"text":"check-release: the changelog agrees on 1.2.0, released 2026-12-02.\n","error":null}
```

</details>

<details>
<summary><code>devkit export-coverage</code>: exports line coverage to LCOV</summary>

```sh
swift run --package-path Tools devkit export-coverage tests.xcresult MyLibrary coverage.lcov
swift run --package-path Tools devkit --json export-coverage tests.xcresult MyLibrary coverage.lcov
```

```json
{"schema":1,"devkit":"0.8.0","command":"export-coverage","arguments":["tests.xcresult","MyLibrary","coverage.lcov"],"status":"ok","exit":0,"result":null,"text":"export-coverage: wrote coverage.lcov (14 files)\n","error":null}
```

</details>

<details>
<summary><code>devkit count-tests</code>: checks that every test ran and passed</summary>

```sh
swift run --package-path Tools devkit count-tests --label iOS tests.xcresult 'Tests/*.swift'
swift run --package-path Tools devkit --json count-tests --label iOS tests.xcresult 'Tests/*.swift'
```

```json
{"schema":1,"devkit":"0.8.0","command":"count-tests","arguments":["--label","iOS","tests.xcresult","Tests/*.swift"],"status":"ok","exit":0,"result":null,"text":"iOS: all 128 tests ran and passed.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-wrappers</code>: proves that the wrapper scripts forward faithfully</summary>

```sh
swift run --package-path Tools devkit check-wrappers
swift run --package-path Tools devkit --json check-wrappers
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-wrappers","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-wrappers: ok   check-api.sh forwards its arguments, directory, status and streams\ncheck-wrappers: the 1 script forwards to devkit as it should.\n","error":null}
```

</details>

<details>
<summary><code>devkit ci-changes</code>: tells a workflow which job groups a change needs</summary>

```sh
printf 'README.md\n' | swift run --package-path Tools devkit ci-changes --classify pull_request refs/pull/1/merge
printf 'README.md\n' | swift run --package-path Tools devkit --json ci-changes --classify pull_request refs/pull/1/merge
```

The second line prints one JSON document, the envelope; the object that `--json` of `ci-changes` used to print is its `result`:

```json
{"schema":1,"devkit":"0.8.0","command":"ci-changes","arguments":["--classify","pull_request","refs/pull/1/merge"],"status":"ok","exit":0,"result":{"schema":1,"command":"ci-changes","event":"pull_request","ref":"refs/pull/1/merge","reason":null,"paths":[{"path":"README.md","class":"document"}],"groups":{"light":"run","heavy":"skip"},"jobs":[]},"text":"light=run\nheavy=skip\n","error":null}
```

</details>

<details>
<summary><code>devkit check-cli-docs</code>: checks this section in a repository</summary>

```sh
swift run --package-path Tools devkit check-cli-docs
swift run --package-path Tools devkit --json check-cli-docs
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-cli-docs","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-cli-docs: all 13 commands are documented.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-warnings</code>: fails on a warning of the repository in a build log</summary>

```sh
swift run --package-path Tools devkit check-warnings build.log
swift run --package-path Tools devkit --json check-warnings build.log
```

```json
{"schema":1,"devkit":"0.8.0","command":"check-warnings","arguments":["build.log"],"status":"ok","exit":0,"result":{"warnings":[],"compiled":42,"missing":[]},"text":"check-warnings: no warning from this repository's files in build.log.\n","error":null}
```

</details>
<!-- cli:end -->

The SwiftLint commands need `curl` (only for the first fetch of a version), `unzip` and `shasum`. Every script clears the shell functions it inherits before it runs, and `devkit` does not pass `BASH_ENV`, `ENV`, `SHELLOPTS`, `BASHOPTS`, `PS4` or an exported function (`BASH_FUNC_*`) to a script at all, so these cannot make bash run the caller's code or replace `shasum`, `unzip`, `git` or another tool before the script starts. The caller is trusted otherwise: `PATH`, the other variables (`GIT_*` among them), and the repository and its `devkit.conf`, are the caller's to choose.

A command reads the settings of the repository from `devkit.conf` at the repository root (schema version 1) and gets the
paths it needs from `DEVKIT_REPO_ROOT`, `DEVKIT_RESOURCES`, `DEVKIT_CONF` and `DEVKIT_WORK`. A name the schema does not
have is status 2, so a repository adds a new setting such as `COCOAPODS` (since 0.6.0) or `CLI_CATALOG` (since 0.7.0) in the
change that moves its pin to a release that knows it. A line that starts with a name and has a blank before `=` or `+=`, or a blank after it with a word behind, is status 2 too.

## Exit statuses

| Status | Meaning |
|---|---|
| 0 | The script succeeded, or `--help` or `--version` ran. |
| the script's own | Any status the script exits with. The libraries' scripts use 1 for findings and 2 for usage and configuration errors, so `devkit` leaves both to them. |
| 128 + n | A signal ended the script, or `devkit` forwarded the signal n (SIGINT is 130, SIGTERM is 143). |
| 64 | A mistake of the caller, and no script ran: no command, an unknown command, or a working directory in which git cannot find the repository (the message quotes the first line git wrote, such as a refusal over the ownership of the folder). |
| 70 | `devkit` itself failed, and no script ran: the folder with the scripts is missing, git or the interpreter cannot start, or any other error of `devkit`. |

## Status

Release 0.8.0 has the commands `prepare-simulator`, `lint`, `check-lint-contract`, `check-lint-tool`, `swiftlint-fetch`, `check-api`, `check-release`,
`export-coverage`, `count-tests`, `check-wrappers`, `ci-changes`, `check-cli-docs` and `check-warnings`. Except for `coverage-gate.sh`, they cover every script that the three
libraries still keep as a copy. It runs on
Swift 6.4 (0.1.0 did not: it could not find its scripts there; since 0.2.0 it does, and since 0.3.0 `check-api` reads the module selectors that Swift 6.4 prints).
`coverage-gate.sh` is not a command: the three libraries keep three different versions of it. The CI installs `shellcheck` and `actionlint` from
Homebrew at whatever version Homebrew has;
the version is printed in the log and is not pinned.

DMDevKit lints itself with its own `lint` command and the rules in `.swiftlint.yml` (the rules the three libraries share, without their layer rules). The CI job `lint` runs `devkit lint` and `devkit lint --analyze` on the log of `swift build --build-tests -v`; both must report no violation. The CI job `linux` runs `ci-changes --self-test` through `run.sh` on `ubuntu-24.04`, without
Swift, Python or `jq`.
