# devkit command reference

`devkit` runs the shared scripts of DMDevKit against the repository it is started in. In a repository with a nested
`Tools/Package.swift` that depends on DMDevKit, start it from inside that repository:

```sh
swift run --package-path Tools devkit --help
```

- The usage lines below leave out `swift run --package-path Tools`.
- `devkit --help` lists the commands and `devkit --version` prints the release.
- When no script ran, the status is 64 for a mistake of the caller and 70 for a failure of `devkit` itself; see "Exit
  statuses" in the [README](../README.md#exit-statuses). Every other status is the script's own.
- Settings come from `devkit.conf` at the repository root (schema version 1). A name that the schema of the pinned
  release does not have is status 2, and so is a line with a space or a tab beside the `=` of an assignment.
- Only `ci-changes` has a `--json` form. For the other commands it comes with phase 1 of the command line work, in a
  later release.

## Without Swift: run.sh

A job without Swift, such as a filter job on Linux, runs a command from a checkout of DMDevKit:

```text
<DMDevKit>/Sources/devkit/Resources/run.sh <command> [<argument>...]
```

It sets what `devkit` sets for the repository of the current folder and starts the script with `/bin/bash`, so the
arguments, the streams and the exit status are the script's own. Only a command whose script is Bash runs this way. It
needs Bash, git and what the command itself needs; `ci-changes` needs nothing else. Exit statuses: those of the script;
64 no command, an unknown one, one that needs `devkit`, or a folder outside a git repository; 70 the command cannot be
started.

## Commands

### prepare-simulator

Boots the simulator that a job builds and tests on, and prints its UDID.

```text
devkit prepare-simulator <device type name> <version> [iOS|watchOS]
```

- **Options.** The platform is `iOS` when it is left out. The newest available runtime of that platform and version, or
  of a patch release of it, is used. A device that the machine lacks is created from the device type.
- **Output.** Standard output is the UDID and nothing else; pass it to `xcodebuild` as `id=<udid>`. Progress goes to
  standard error.
- **Exit statuses.** 0 the simulator is booted; 1 no such runtime is listed within five minutes, the device type does not
  exist or the runtime does not support it, or a step on the device failed; 2 wrong usage.

```sh
swift run --package-path Tools devkit prepare-simulator "iPhone 17" 26.5
```

### check-api

Compares the public interface of the library with the committed baseline `Fixtures/API/public-interface.txt`.

```text
devkit check-api [--update | --since <ref> | --self-test]
```

- **Options.** `--update` rewrites the baseline from the current sources. `--since <ref>` lists the lines that the baseline
  lost, changed or gained since a git ref, without a compiler. `--self-test` runs the normalizer cases that DMDevKit
  carries.
- **Settings.** `MODULE` and `SOURCE_DIR`; `SWIFT_FLAGS`, `LIBRARY_EVOLUTION` (`no` unless it says `yes`),
  `DEPENDENCIES` and `PREPARE` as the library needs them. `--since` and `--self-test` read none.
- **Output.** The verdict on standard output; for a difference, the explanation and a unified diff on standard error.
  Work files are in `.build/devkit/check-api`.
- **Exit statuses.** 0 the same; 1 different; 2 the check could not run. With `--since`: 0 the same, 1 a line was removed
  or changed, 2 the comparison could not run, 3 lines were only added, 4 the ref holds no baseline.
- **Needs.** `xcrun` with the iOS simulator SDK for a comparison and `--update`.

```sh
swift run --package-path Tools devkit check-api --since 1.1.0
```

### export-coverage

Exports the line coverage of a library target from an Xcode result bundle to LCOV.

```text
devkit export-coverage <xcresult> <target> <output>
```

- **Options.** None. The files are those under `Sources/<target>` of the repository.
- **Output.** The LCOV file, and one line that names it and the number of files.
- **Exit statuses.** 0 written; 1 the export failed (no executable file, a bad count, or `xccov` failed) and nothing was
  written; 2 wrong usage, or not run through `devkit`.
- **Needs.** `python3` and `xcrun`.

```sh
swift run --package-path Tools devkit export-coverage tests.xcresult MyLibrary coverage.lcov
```

### count-tests

Checks that every test method of the named test files ran, and passed, in a result bundle.

```text
devkit count-tests [--label <text>] <xcresult> <glob>...
```

- **Options.** Each glob is a git pathspec among the tracked files. `--label` names the count in every message, such as
  the platform of the run.
- **Output.** One line with the number of tests; a disagreement is named on standard error. A test that is skipped fails
  the check.
- **Exit statuses.** 0 every test ran and passed; 1 the counts disagree, or there is no test method; 2 wrong usage, or
  the check could not be made.
- **Needs.** `git`, `python3` and `xcrun`.

```sh
swift run --package-path Tools devkit count-tests --label iOS tests.xcresult 'Tests/*.swift'
```

### check-release

Checks a release version against the changelog, the frozen podspec of a repository with a pod, and the interface since
the release before it. Run it before you push the tag.

```text
devkit check-release <version>
devkit check-release --notes <version>
devkit check-release --self-test
```

- **Options.** `--notes` prints the changelog section of the version and reads no `devkit.conf`. `--self-test` runs the
  decisions of the script in scratch repositories.
- **Settings.** `FROZEN_POD_VERSION` and `MODULE` (or `PODSPEC`) for a repository with a pod; `COCOAPODS="none"` for one
  without. The table in the [README](../README.md#commands) has every rule, `SECURITY.md` and link lines included.
- **Output.** The verdict, and each problem on standard error. Under GitHub Actions, added public lines are also a
  warning annotation.
- **Exit statuses.** 0 ready; 1 not ready; 2 wrong usage, or the comparison could not run.
- **Needs.** `git` and `python3`.

```sh
swift run --package-path Tools devkit check-release 1.2.0
```

