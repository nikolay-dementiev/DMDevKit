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
  release does not have is status 2, and so is a line that starts with a name and has a space or a tab before its `=`, or
  after it with a value behind.
- Only `ci-changes` has a `--json` form. For the other commands it comes with phase 1 of the command line work, in a
  later release.

## Without Swift: run.sh

A job without Swift, such as a filter job on Linux, runs a command from a checkout of DMDevKit:

```text
<DMDevKit>/Sources/devkit/Resources/run.sh <command> [<argument>...]
```

It sets what `devkit` sets for the repository of the current folder and starts the script with `/bin/bash`, so the
arguments, the streams and the exit status are the script's own. Only a command whose script is Bash runs this way. It
needs Bash, git, the usual tools of the system (such as `awk` and `env`) and what the command itself needs;
`ci-changes` also uses `grep` and `sed`, and its `--json` needs `iconv`. Exit statuses: those of the script; 64 no
command, an unknown one, one that needs `devkit`, or a folder outside a git repository; 70 the command cannot be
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

### check-wrappers

Proves that the scripts a library keeps at their old paths forward to `devkit` faithfully.

```text
devkit check-wrappers [<folder>]
```

- **Options.** The folder of the wrappers, `Scripts/` of the repository unless one is given.
- **Settings.** `WRAPPERS`, the file names of the wrappers, each a command name and `.sh`.
- **Output.** One line for each wrapper that holds and a last line with their number; each fault on standard error.
- **Exit statuses.** 0 all hold; 1 one does not; 2 wrong usage, a setting that is missing or wrong, or a wrapper missing
  from the folder.

```sh
swift run --package-path Tools devkit check-wrappers
```

### check-lint-tool

Proves, with a fake archive and no network, that the SwiftLint helper stays whole when two runs overlap and removes an
archive with a wrong checksum.

```text
devkit check-lint-tool
```

- **Options.** None.
- **Output.** One `ok` line for each behaviour and a last line.
- **Exit statuses.** 0 all hold; 1 one does not; 2 a program that the check needs is missing.

```sh
swift run --package-path Tools devkit check-lint-tool
```

### check-lint-contract

Proves that the lint rules of the repository fire where the fixtures expect them, and nowhere else.

```text
devkit check-lint-contract
```

- **Options.** None.
- **Settings.** `SOURCE_DIR` and `RULES`; `FIXTURE_DIR` is `Fixtures/Lint` unless it is set. A fixture line that must give
  a diagnostic ends with `// expect: <rule>`.
- **Output.** One line with the numbers of rules, expected lines and fixtures; each line that differs on standard error.
- **Exit statuses.** 0 every rule fires where expected and nowhere else; 1 a line differs; 2 the check could not be made.
  A tool that fails by itself, such as the fetch of SwiftLint, can end it with its own status.
- **Needs.** `python3`, and what `lint` needs.

```sh
swift run --package-path Tools devkit check-lint-contract
```

### lint

Lints the repository with the SwiftLint version that `.swiftlint.yml` pins. A warning fails the run.

```text
devkit lint [--analyze <xcodebuild log>]
```

- **Options.** `--analyze` also runs the analyzer rules on the compiler invocations in the log of a build whose
  DerivedData is still on disk.
- **Output.** One summary line; the violations on standard error.
- **Exit statuses.** 0 no violation; SwiftLint's own status when it reports one; 2 wrong usage, a version that is not in
  the checksum table of DMDevKit, an included folder that does not exist, or no file linted or analyzed. A download or an
  unpack that fails ends the run with its own status.
- **Needs.** `curl` (for the first fetch of a version), `unzip` and `shasum`.

```sh
swift run --package-path Tools devkit lint
```

### swiftlint-fetch

Fetches a SwiftLint version into `.build/tools` of the repository, checked against the checksum table of DMDevKit.

```text
devkit swiftlint-fetch <version>
```

- **Options.** None.
- **Output.** The path of the tool on standard output.
- **Exit statuses.** 0 the tool is there; 2 wrong usage, or a version without a checksum; a download or an unpack that
  fails ends the run with its own status.
- **Needs.** `curl` (for the first fetch of a version), `unzip` and `shasum`.

```sh
swift run --package-path Tools devkit swiftlint-fetch 0.65.1
```

### ci-changes

Tells a CI workflow which jobs a change needs: the `light` jobs read the sources and the documents, the `heavy` ones
build and test.

```text
devkit ci-changes [--json] <event> <base> <ref>
devkit ci-changes [--json] --classify <event> <ref> < <changed paths, one per line>
devkit ci-changes --check-workflow [<file>]
devkit ci-changes --self-test
```

- **Decision.** A pull request and a push to `refs/heads/main` are filtered by the paths that differ between `<base>`,
  the full name of a commit of the clone, and `HEAD`. Any other event, a list with no path, a base that cannot be used
  and a diff that fails run every job; a fallback is warned about on standard error.
- **Classes.** A path that git puts in quotes is code. So is a path under `Sources`, `Tests`, `Examples`, `Fixtures`,
  `Tools`, `Scripts` or `.github`, in any case of the letters, whatever its name. Elsewhere `.coderabbit.yaml` is inert;
  a Markdown file, `LICENSE` and a file under `Documentation`, `DocumentationAndBluePrints` or `.agents` is a document;
  anything else is code. Inert files alone skip both groups; documents, with or without inert files, skip `heavy`; any
  code runs both.
- **Options.** `--classify` decides for the paths on standard input; set `pipefail` when a command pipes them in, because
  a list that was cut short looks like a whole one. `--check-workflow` proves that every job of a workflow
  (`.github/workflows/ci.yml` unless a file is named) asks the answer. `--self-test` proves the decisions in repositories
  that it makes. `--json` must come first.
- **Settings**, all optional. `CI_DOCUMENT_PATHS` and `CI_INERT_PATHS` add `case` patterns, each in quotes; they never take
  a file out of a directory of code or lower a default document. `CI_LIGHT_JOBS` and `CI_HEAVY_JOBS` name the jobs of the
  two groups. A command of the file that fails ends the run with status 2, as far as `errexit` of the shell sees it. It
  does not see a failing substitution behind `export`, `readonly` or `local` (assign first, then export), nor a failing
  `[[ ]]` or `(( ))` in the bash of macOS (3.2), and a file that sets its own `EXIT` trap replaces the one that reports
  the failure. Keep the file to plain assignments.
- **Workflow shape.** Every job but `changes` is in exactly one group and carries the lines `needs: changes` and
  `if: ${{ !cancelled() && needs.changes.outputs.<group> != 'skip' }}`, with `<group>` as `light` or `heavy`. `changes`
  is in no group and hands on, under its `outputs:`, both answers of one step, whose id those outputs name. Lines are
  compared whole and at their indent; the line `outputs:` alone may end in blanks or a comment. A line under `jobs:`
  that could hide a job, at two spaces and no plain key or at column 0 and no top-level key, is a fault; `...`, which
  ends the document, ends the jobs.
- **Output.** `light=run|skip` and `heavy=run|skip`, as `$GITHUB_OUTPUT` takes them. A decision from a diff lists the
  paths it decided on, on standard error. The runner reads `##[` in a log as a command, so a listed path has a space
  after the `##`, and the object of `--json` writes the bracket as `\u005b`, which leaves the value as it was.
- **Exit statuses.** 0 decided, whatever the answer, the workflow holds, or every case passed; 1 the workflow has a fault
  or a case failed; 2 wrong usage, a `devkit.conf` that is refused or has a command that fails, a check or a self-test
  that cannot be made, text for `--json` that is not valid UTF-8, or not run through `devkit` or `run.sh`.

In a workflow job, with a checkout of the repository that holds the base commit, and `DMDEVKIT` set to the folder of the
checkout of DMDevKit:

```sh
"$DMDEVKIT/Sources/devkit/Resources/run.sh" ci-changes "$EVENT" "$BASE" "$REF" >> "$GITHUB_OUTPUT"
```

For paths of your own, without a repository history:

```sh
printf 'README.md\n' | swift run --package-path Tools devkit ci-changes --json --classify pull_request refs/pull/1/merge
```

In a repository whose `devkit.conf` names no job, it prints one line:

```json
{"schema":1,"command":"ci-changes","event":"pull_request","ref":"refs/pull/1/merge","reason":null,"paths":[{"path":"README.md","class":"document"}],"groups":{"light":"run","heavy":"skip"},"jobs":[]}
```

- `reason` is `null` when the paths decided. Else it says why every job runs: `event-not-filtered`, `base-unusable`,
  `diff-failed` or `no-paths`, with no path listed.
- `class` is `inert`, `document` or `code`. A path is the line that was decided on: git puts a name with a quote, a
  backslash or a control character in its own quotes.
- `jobs` has the jobs that `CI_LIGHT_JOBS` and `CI_HEAVY_JOBS` name, each with `name`, `group` and `decision`.
- This shape has `schema` 1. Phase 1 of the command line work wraps it in the envelope that every command will share.

### check-cli-docs

Checks that the command line section of `README.md` lists every command that the repository runs, each with a copy-paste
example.

```text
devkit check-cli-docs [--expect <name>...]
devkit check-cli-docs --self-test
```

- **Section.** It stands between the lines `<!-- cli:begin -->` and `<!-- cli:end -->`. Each command has one `<details>`
  element with a `sh` block of one line, or of two lines where the second is the first with `--json` added once, followed
  by a `json` block: one value whose `command` is the name of the command.
- **Expected commands.** Those that `WRAPPERS` lists in `devkit.conf`, plus the commands of the local command line tool
  that `CLI_CATALOG` names. `CLI_CATALOG` is the command that prints the catalog of that tool, a JSON object with
  `tool.name` and a list `commands`, not empty, of objects with a `name`.
- **Options.** `--expect` names the commands instead, for a repository that documents them itself; each then also needs a
  heading `### <name>` in `Documentation/CLI.md`, and no catalog command and no line of the README is run. `--self-test`
  proves the findings in repositories that it makes.
- **Examples.** Every `sh` block of the section and of the reference, those inside entries too, is read for commands that
  do not exist. A command inside a quoted text is not read, and in the first block of an entry a script path behind a
  command is its argument.
- **Comments.** The check reads `README.md` and the local reference as plain lines and does not parse Markdown. Outside
  code blocks a comment must end on its line: a `<!--` outside inline code that is not closed there is a finding,
  wherever it stands in a file that the check reads. A comment that ends on its line stays part of that line: a link
  inside it does not count, a `</details>` inside it still ends an entry, and a heading with a comment behind it is not
  that heading.
- **Limits.** Without a Markdown parser the check and GitHub can differ. A line that GitHub shows as indented code, or
  keeps inside HTML such as `<pre>`, is read like any other, headings and entries too. A code fence counts at any
  indent, and one behind the marker of a list or of a quote is not seen. Inline code is recognised inside HTML too, and
  from one cell of a table to another. Code that goes over lines is recognised where links are looked for, and not
  where open comments and marks are; there it is paired from one blank line to the next with code blocks left out, so it
  can reach past the start of a code block or of an HTML block. A comment before the section with a code fence inside can
  end in status 2 for the markers, without naming the line of the comment.
- **Marked examples.** In an entry of a local command, a line `<!-- cli:run -->` makes the check run the second line from
  the repository root, split into words without a shell, with a limit of 600 seconds, and compare what it prints with the
  `json` block, all but `tool.version`. The line must start with the words of `CLI_CATALOG` without `--help` and
  `--json`. A line that looks like the mark and is not exactly it inside an entry is a finding, and when one mark may not
  run, none runs; none runs either while a comment of `README.md` is left open. A line that cannot be started, does not
  end in time or is ended by a signal is a finding; its exit status is not judged otherwise.
- **Trust.** `devkit.conf` is shell code, and `CLI_CATALOG` and the marked lines are commands that run with the rights of
  the job. Run the check only on changes that you would run as code; in CI, give its job no secrets and a token that can
  only read.
- **Links.** A library links the reference of DMDevKit on its `main` branch, and `Documentation/CLI.md` when it has a
  tool of its own; a local command needs a heading `### <tool> <name>` there. With `--expect` the section links
  `Documentation/CLI.md`.
- **Output.** One line with the number of commands; each finding on standard error.
- **Exit statuses.** 0 all documented; 1 findings; 2 wrong usage, a `devkit.conf` that is refused or has a command that
  fails (with the limits named under `ci-changes`), no `README.md` or markers, no `WRAPPERS` without `--expect`, a catalog that cannot be read, no `python3` that
  runs, or not run through `devkit` or `run.sh`.
- **Needs.** `python3`.

```sh
swift run --package-path Tools devkit check-cli-docs
```
