# Changelog

All notable changes to DMDevKit are written here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.4.0] - 2026-12-25

### Added

- `devkit check-installation`: fails on a dependency, plugin, downloaded binary, unsafe flag or environment read that
  `devkit.conf` does not approve, and on a README installation manifest that does not resolve and build from a tagged copy of the
  sources or resolves a package nobody approved; `--self-test [<case name>]` runs its decisions without a compiler. To adopt it, a
  library moves its pin and in the same pull request adds `INSTALL_URL` and `INSTALL_DEPENDENCIES` to `devkit.conf` (`MODULE` is
  there already) and a wrapper `Scripts/check-installation.sh` listed in `WRAPPERS`; what only its own manifest script checks
  stays in a script of its own.
- `devkit check-snippets`: builds every Swift code block of the tracked Markdown files and of the doc comments under `Sources/`,
  and fails on an error or a warning, and on a Swift fence that is not written as ```` ```swift ````. To adopt it, a library moves its
  pin, adds a wrapper listed in `WRAPPERS` and `SNIPPET_SWIFT_MODES` if it wants a second language mode, and first repairs the
  blocks that no check compiled until now.
- `devkit coverage-gate <result bundle>`: fails when the line coverage of the library target is under the floor of `devkit.conf`.
  Status 1 is under the floor and nothing else; a report that cannot be read is status 2. To adopt it, a library moves its pin and
  in the same pull request adds `COVERAGE_TARGET`, `COVERAGE_FLOOR` (90 to 100) and its exclusions (`COVERAGE_EXCLUDE_FILES`,
  `COVERAGE_EXCLUDE_TYPES`) to `devkit.conf`, and turns its `Scripts/coverage-gate.sh` into a wrapper listed in `WRAPPERS`.
- `devkit ci-changes --skip-proved <workflow> <event> <base> <ref>`: a push to `main` skips a group of jobs that the pull request
  it merges has already proved: the merge commit has the tree of the head of the pull request, no commit of `main` that the head
  lacks would change that tree, and the newest finished run of the workflow for that head, made in the repository and not in a
  fork, has every job of the group succeeded and names `main` as its base. Any doubt runs the group, and the log and the step
  summary say why; `--json` gets a `proof` key with the option. To adopt it, the job `changes` needs `contents: read`,
  `actions: read`, `GH_TOKEN`, a checkout with `fetch-depth: 0` and the step `- name: "Base branch: ${{ github.base_ref }}"`
  with `run: "true"`, and every job that calls the workflow gives it the two rights.

### Changed

- `devkit ci-changes --check-workflow` also checks the concurrency of the workflow: one key at the top whose group gives a run
  that is no pull request a group of its own. For a workflow that runs `--skip-proved` it also checks what the job `changes` needs,
  and that every job of the same folder that calls the workflow gives it `contents: read` and `actions: read`. A workflow without
  such concurrency now fails the check, so a library adds it when it moves its pin.
- `check-release --self-test`, `ci-changes --self-test`, `check-cli-docs --self-test` and `check-api --self-test` take an
  optional case name: `devkit check-release --self-test "<case name>"` runs that one case, with the line and the status it has
  in the full run. A name that no case has, or that two cases have, is status 2 and is named; two cases with one name are refused
  in every run, also a full one. Without a name the self-test is what it was.
- `devkit.conf` has seven new names, for the three new commands. A devkit older than 1.4.0 refuses a file that sets one of them.
- The CI workflow of DMDevKit gives only pull requests a concurrency group by ref; every other run has a group of its own, so a run
  on `main` is never cancelled by a newer one.

### Fixed

- `check-lint-contract` refuses a fixture name with a letter outside ASCII under every locale.

## [1.3.0] - 2026-12-23

Commands and a reusable workflow for the plumbing that the release and CI workflows of the libraries repeat. Nothing that exists
changes for a caller: the synchronous form of `prepare-simulator` and every other command behave as before.

### Added

- `devkit check-tag --on-main <tag> --commit <rev>`: checks that the commit of a release tag is a state that `main` has been at (the
  first-parent line of `origin/main`), and names the two ways it is not: a commit inside a merged branch, which main was never at, and
  a commit that main does not contain. `--commit` has no default. `devkit check-tag --unmoved <tag> --commit <rev>` checks on the
  remote that the tag still names the commit that was tested. A shallow clone, an unreadable remote, a missing ref, a value of `--remote` or `--main` that starts with a dash and a temporary
  file that cannot be made are status 2, never a finding.
- `.github/workflows/tag-on-main.yml`, a reusable workflow that runs `check-tag --on-main` on a Linux machine, as a job of its own
  before the macOS jobs of a release workflow. It needs `contents: read` only, runs the script of the commit that holds the
  workflow and reads nothing of the repository of the caller but its history. It guards against a tag set on the wrong commit by
  mistake; GitHub takes the release workflow of a tag push from the tagged commit, so it does not guard against someone who changes
  that workflow on a branch and tags it. `expect: refuse` turns it into a trial that is green only when the commit is refused.
- `devkit ci-changes --check-pins <file>`: every call of `ci-retry.yml` or `tag-on-main.yml` of DMDevKit in the file is pinned to a
  commit of 40 lowercase hexadecimal characters.
- `devkit check-release --latest [<file>]` and `--releases [<file>]`: the newest release heading, and every release heading newest
  first, read with one strict rule. A heading with nothing after its bracket (`## [Unreleased]`) is passed over; any other heading
  that opens with `## [` must read `## [x.y.z] - YYYY-MM-DD`, or it is named and the command ends 1; a file that cannot be read ends 2. Neither reads `devkit.conf`.
- `devkit prepare-simulator --start <folder> <device> <version> [platform]` and `--wait <folder> [--timeout <seconds>]`: the
  preparation of the simulator in a process that outlives the step, and the wait for its udid in a later step of the same job.
  `--wait` ends 2 for a start that failed, a folder with no start, a process that is gone without a status and a timeout. A second
  `--start` into a folder whose first start still runs ends 2. `--start` runs through `devkit`, not as the bare script.

## [1.2.0] - 2026-12-22

A command and a reusable workflow that start the failed jobs of a CI run again when GitHub gave some of them no macOS machine. Nothing that exists changes for a caller.

### Added

- `devkit ci-retry`: decides from the answers of the GitHub REST API (files, fetched by the workflow) whether a failed run is
  started again. It retries only a run of the named workflow that failed because every red job was cancelled before its first
  step with the annotation of a lost machine, at most `--max-reruns` times (default 3), and leaves alone a real failure, a
  cancelled run, a job cancelled for an unknown reason, a run with a newer one on the same branch (`pull_request`, `push`) and
  an answer that is incomplete (exit 2, never a retry). `--summary` writes the table for the job summary; `--json` carries a
  `result` (see "Results of the commands" in `Documentation/CLI.md`).
- `.github/workflows/ci-retry.yml`, a reusable workflow that fetches the answers, runs `devkit ci-retry` of its own commit and,
  unless `dry-run` is on (the default), calls `rerun-failed-jobs`. It needs exactly `actions: write` and `checks: read`.
- `devkit ci-changes --check-retry-caller <file>`: proves that a workflow that calls `ci-retry.yml` holds only what the call needs,
  as a list of what is allowed in which every other line is a fault: the two rights `actions: write` and `checks: read`, the
  triggers `workflow_run` and `pull_request` (with a paths filter), and jobs that only call `ci-retry.yml` pinned to 40
  hexadecimal characters with its inputs, in block form. A live call (`dry-run: false`) runs on `workflow_run` only and names no run.
- `.github/workflows/ci-retry-caller.yml`: the caller of DMDevKit itself, a dry run pinned to a commit of the branch that added
  the workflow. The job `linux` of `ci.yml` proves it with `ci-changes --check-retry-caller`.

## [1.1.0] - 2026-12-22

A new command that starts the example app of a repository and takes its screenshot. Nothing that exists changes for a caller.

### Added

- `devkit launch-example`: builds the example from `EXAMPLE_PROJECT` and `EXAMPLE_SCHEME` of `devkit.conf` (or takes `--app`),
  installs it fresh on a booted simulator, launches it with the arguments after `--`, checks that it runs and, with
  `--screenshot`, waits until the screen stands still before it takes the picture. The status bar and the appearance that the run
  set are put back on every path, a signal included. `--json` carries a `result` (see "Results of the commands" in
  `Documentation/CLI.md`).
- `devkit.conf` accepts `EXAMPLE_PROJECT` and `EXAMPLE_SCHEME`; the version of the file stays 1.

### Fixed

- `check-wrappers` no longer reads the status in a trailing comment (`exit 2 # previously exit 70`) as the status of the wrapper.
- `check-api --since <base> --summary` reads its delta from a file of its own, so two runs in one repository never share it.
- `check-release` and `ci-changes` pass ShellCheck 0.12.0.

## [1.0.0] - 2026-12-04

The first stable release. The exit statuses, the JSON envelope and the results of the commands are a contract now, and the
contract is a library product that other tools can link.

### For library authors

- Exit statuses: `0` success, `1` a finding of a check, `2` a failure (usage, configuration, environment or an internal
  error; `error.kind` in the envelope tells them apart), and `128 + n` when a signal ended the script. No script ends with any
  other status: a status outside this set is turned into `2` with the kind `internal`.
- `devkit check-api --since <base>` ends `0` when the interface only grew (the result says `delta: added`) and when the base
  holds no baseline (`baseline: missing`); `1` only when something was removed or changed. A CI step that tested for status 3
  or 4 tests the result instead.
- `devkit check-api --since <base> --summary` prints the Markdown that the inline step of a library prints into the summary
  of the pull request, so the inline step can be replaced by one call.
- A script that failed for the environment (a missing tool, an unreadable configuration, a download that failed) ends `2`
  where it ended `64`, `70` or `1`. The `exit 70` of the wrappers is `exit 2`.
- `--json` of `lint`, `count-tests`, `check-api`, `prepare-simulator` and `check-release` carries a `result` object with a
  documented shape for each command (see "Results of the commands" in `Documentation/CLI.md`).
- The envelope has `"schema": 2` and a `tool` object (`name`, `version`) after `schema`; the order of the keys is fixed and
  tested. `devkit --version --json` and `devkit --help --json` use the same schema.
- `prepare-simulator` ends 2 (kind `environment`) where it ended 1: no runtime after the wait, no such device type, a runtime
  that does not support it, a failed step. A CI step that tested for status 1 of the script tests for 2. The wait for the
  runtime can be shortened with `PREPARE_SIMULATOR_WAIT_SECONDS`.
- `CatalogEntry.interpreter` is optional. A command that is not a script (a Swift command of a feature CLI) has no
  interpreter, and the catalog leaves the key out of its entry instead of writing `null`. Every command of `devkit` has it.
- The package has a library product `DevKitContract` (the envelope, the status and error kinds, the encoder, the exit
  contract and the catalog types). The dispatcher, the launcher and the lookup of the scripts are internal.

### Added

- `devkit --version --json`.
- `count-tests` counts expected failures and prints them apart from the failures.
- A test reads the generated reference with a CommonMark parser (swift-markdown, pinned at 0.7.1, whose manifest needs Swift 5.7, a dependency of the test
  target only; a package that links `DevKitContract` does not fetch it).
- A test of an external package that links `DevKitContract` through a path dependency.
- A test that finds every `exit N` of the scripts and fails on a status outside the contract, with a short allowlist of
  statuses of fixtures and fakes.

### Changed

- Breaking: the status of devkit's own errors is `2` where it was `64` (usage) and `70` (cannot run); the envelope's
  `error.kind` keeps the difference.
- Breaking: the envelope is schema 2 (a `tool` object); `DevKitStatus` is replaced by `ExitContract` in `DevKitContract`.
- Breaking: `check-api` no longer ends `3` (added) or `4` (no baseline); see above.
- `lint` ends `1` for a violation and `2` for every failure of SwiftLint; the measured statuses of SwiftLint 0.65.1 are in
  the header of the script.
- The reference generated by `devkit --help --markdown` keeps its structure: a line made of marks only does not become a list
  item inside a list, and a code span does not cross a line that opens a block.

## [0.9.0] - 2026-12-02

The ninth release. The command reference is generated from the script headers instead of being written a second time, and
`check-api` compiles at the iOS version that the package declares.

### Added

- `devkit --help --markdown` prints the per-command part of the reference, between the marker lines
  `<!-- devkit:commands:begin -->` and `<!-- devkit:commands:end -->`: for each command in the order of the table a `###`
  heading and the header of its script as Markdown (placeholders, emphasis marks and brackets in prose are escaped, indented
  runs are fenced). The option is valid only as `--help --markdown` with no command and without `--json`; anywhere else it is
  status 64.
- A test in `swift test` regenerates the part and fails when a header was edited without regenerating, when a command of the
  table has no entry, or when the part was edited by hand. The reference says how to regenerate it.

### Changed

- The per-command part of `Documentation/CLI.md` is generated. Every script header now carries what the entry of the reference
  said besides it (settings, output, needs) and one example. The `sh` examples of the entries are now the example lines of
  the headers, in a `text` block.
- The README links the command reference in place of its table of commands and its exit statuses; the exit statuses of
  `devkit` are now in the reference.
- `check-api` compiles the library for the iOS simulator at the iOS version that the `platforms` of its `Package.swift`
  declare (read with `swift package dump-package`), where it compiled at 17.0 for every package. A package with no
  `Package.swift` or no iOS platform keeps 17.0; a manifest that cannot be read is status 2. A library that declares iOS 18
  and uses an iOS 18 symbol in its public interface without `@available` now passes where it failed.

## [0.8.0] - 2026-12-02

The eighth release. Every command has a form that a program can read: one JSON document for each call, a catalog of the
commands, and the header of each script as its help. A new check reads a build log.

### Added

- The options `--json` and `--help` of `devkit`, before the command and at the start of its arguments (`--` ends them and is
  dropped). `devkit <command> --help` prints the header of the script of the command, and `devkit --help --json` prints the
  catalog (`schema` 1: the commands with their summary, interpreter and help, and the exit statuses of `devkit`).
- `devkit --json <command> [arguments]` runs the command with its standard output captured and prints one envelope (`schema` 1) with
  the keys `schema`, `devkit`, `command`, `arguments`, `status`, `exit`, `result`, `text` and `error`. `status` follows the exit:
  `ok`, `failure` or `usage`; `check-api` 3 and 4 are `ok`. The colors are off (`NO_COLOR=1`). The exit of the process is the
  exit of the script, and a failure of `devkit` itself is an envelope too.
- `DEVKIT_RESULT`: under `--json` a script writes its result object to the file that this variable names. The library
  `lib/devkit-result.sh` (`devkit_result_write`, `devkit_result_error`) builds it with `--int`, `--string`, `--strings`,
  `--rows` and `--raw`, and does nothing without the variable. A script that exits 2 can name the fault with the reserved key
  `devkit_error`, which the envelope lifts into `error`. `ci-changes` and `check-warnings` use it.
- The command `check-warnings <xcodebuild log> [--expect-compiled <pathspec>]...`: fails when a build log holds a warning in a
  file of the repository (not under `.build/`), and proves that the build compiled, so that a second run on a built tree is not
  taken for a clean one. It finds the checkout by the path as given, the real path and the system link form.
- A test that every command prints a header naming itself and its exit statuses, and refuses a mistake in its arguments with
  one document and exit 2.

### Changed

- `devkit ci-changes --json` is now the option of `devkit`: it prints the envelope. The object that the script printed before is
  the `result` of the envelope, and the script still prints it with `--json` as its own first argument (`devkit ci-changes -- --json`)
  or through `run.sh`.
- The headers of `export-coverage`, `lint` and `prepare-simulator` name the command and its exit statuses.

## [0.7.0] - 2026-12-01

The seventh release. The filter that decides which CI jobs a change needs has one home here, and a new check keeps the command
line section of each README complete.

### Added

- The command `ci-changes`: from the paths of a pull request or of a push to `main` it prints `light=run|skip` and `heavy=run|skip`,
  for the jobs that read the sources and documents and for the jobs that build and test. Everything it cannot decide runs every job,
  and a command of `devkit.conf` that fails ends it with status 2, within the limits that `Documentation/CLI.md` names.
  `--classify` decides for paths on standard input, `--check-workflow` proves that every job of a workflow asks, `--json` prints one
  object (`schema` 1), and `--self-test` proves the decisions in repositories that it makes. Optional settings of `devkit.conf`:
  `CI_LIGHT_JOBS`, `CI_HEAVY_JOBS`, `CI_DOCUMENT_PATHS` and `CI_INERT_PATHS`.
- `Sources/devkit/Resources/run.sh <command>`: runs a command whose script is Bash from a checkout of DMDevKit, for a job without
  Swift. The CI proves `ci-changes` this way on `ubuntu-24.04`.
- The command `check-cli-docs`: the section of `README.md` between `<!-- cli:begin -->` and `<!-- cli:end -->` has one entry with a
  copy-paste example for every command of `WRAPPERS` and of a local command line tool that the new setting `CLI_CATALOG` names, or
  for the names given with `--expect`. An example of a local command marked `<!-- cli:run -->` is run, and what it prints must equal
  the JSON beside it. `--self-test` proves the findings in repositories that it makes. The check reads the files as plain lines:
  outside code blocks a comment in `README.md` or in a local reference that the check reads must end on its line.
- `Documentation/CLI.md`, the reference of every command, and one example for each command in the README.

### Changed

- `devkit.conf`: a line that starts with a name and has a space or a tab before the `=` of its assignment, or after it with a
  word behind (`MODULE = "x"`), is status 2 and is named. Before, the shell ran it as a command, and the load failed or went on
  without the setting, depending on the version of bash and on where the line stood.

Earlier releases refuse the new setting names in every command that reads `devkit.conf`, so add them in the change that moves the
pin to this release.

## [0.6.0] - 2026-11-27

The sixth release. A repository without a pod can run the release check.

### Added

- The setting `COCOAPODS="none"` of `devkit.conf`: `check-release` runs in a repository without a pod. No podspec is read and no
  frozen version is checked; every other check runs as before, and the final line names no pod. `FROZEN_POD_VERSION`, `PODSPEC`, a
  `*.podspec` or `*.podspec.json` in the repository root (a hidden one too), or another value of `COCOAPODS` beside it is status 2.

Without the setting nothing changes: a missing `FROZEN_POD_VERSION` or podspec is still status 2; the message about a missing
`FROZEN_POD_VERSION` now names the setting. Earlier releases refuse the unknown name in every command that reads `devkit.conf`, so
add the line in the change that moves the pin to this release.

## [0.5.0] - 2026-10-31

The fifth release. It closes the gaps that the move of the three libraries to 0.4.0 found: the release check reads the records a release has to
update, the wrapper check finds a script it was not told about, and two messages say what happened.

### Changed

These make three checks stricter, so a library that pins this version has to fix what they find the next time it runs them: a row of
`SECURITY.md` for the release, link lines in its changelog if it uses them, and every script that runs devkit in `WRAPPERS`.

- `check-release` reads `SECURITY.md` when the repository has one. Its table of supported versions needs a row for the major and the
  minor of the release (`| 1.2.x | yes |`; `M.m.x`, `M.m.*`, `M.x` and `M.*` in any letter case), else the release is not ready; a
  covering row that says `no` is not ready either, and a file with no table of that shape is status 2. A repository without a
  `SECURITY.md` is not asked. Rows of older lines that still say `yes` are not a problem.
- `check-release` reads the link lines of the changelog when it has any (`[1.2.0]: <url>`). The line of the release has to be there, and
  an `[Unreleased]` line, if there is one, has to compare from the release (`.../compare/<version>...HEAD`); a `## [Unreleased]`
  heading with no such line is a problem too. A changelog without link lines is not asked for any. Both checks run when a library
  runs `check-release` on its tag, not on its pull requests.
- `check-wrappers` fails on a `*.sh` file of the folder that `WRAPPERS` does not list and that runs devkit: a line that is not a
  comment with the word `devkit` and the name of one of its commands. The message names the file. A line that only spells those
  words, in an `echo` for instance, is taken for a run: list the script, or reword the line.
- When git cannot find the repository, `devkit` quotes the first line git wrote (the "dubious ownership" refusal, for instance)
  where it used to say only that the folder is not inside a git repository. The status is still 64.

### Fixed

- `check-api` leaves string literals alone when it reads module selectors. A default argument that changes from `"a::b"` to `"a.b"` is
  now seen as a change. Interpolations, literals inside them, raw literals and escaped quotes are read; a literal that does not end on
  its line stays as it is to the end of that line.

## [0.4.0] - 2026-10-30

The fourth release. It has the check of the wrapper scripts, so that the three libraries can drop their copies of `check-wrappers.sh`.

### Added

- The command `check-wrappers [<folder>]`, taken from the three libraries, where one script is kept as three byte-equal copies. It checks the files that the new `devkit.conf` setting `WRAPPERS` lists (an array of file names; not set is status 2). Beyond the five properties of the copies it closes the gaps they had: the checks run in a scratch repository whose path holds a space (a wrapper that does not quote the root, or its own path, fails), `DEVELOPER_DIR` must reach `swift` as the caller had it, set or not set, standard input must arrive byte for byte, and the first line of a wrapper must be `#!/bin/bash`.
- The setting `WRAPPERS` of `devkit.conf` (an array, schema version 1). A `devkit` older than this one refuses a `devkit.conf` that sets it, so a library adds it together with the pin of the release that has this command.

## [0.3.0] - 2026-10-28

The third release. It has every command that the three libraries still keep as a copy, so that they can move their remaining scripts to it, and it
runs on Swift 6.4.

### Added

- The command `check-release` (`<version>`, `--notes <version>`, `--self-test`), taken from DMVariableBlurView. It reads `FROZEN_POD_VERSION` and `MODULE` or `PODSPEC` from `devkit.conf` (`--notes` reads none), and compares the interface with the previous release through `check-api --since`.
- The commands `export-coverage` (taken from the libraries, where the three copies are the same; the source root is the repository `devkit` gives) and `count-tests` (one reader of the test count for the inline steps of the three libraries' workflows, with the wide pattern for test methods). The check of the exporter is part of the tests of DMDevKit.

### Changed

- DMDevKit lints its own sources and tests (`.swiftlint.yml`, CI job `lint`, with the analyzer rules). Long lines were wrapped and the wrapped declarations aligned; `GitRepositoryLocator` now refuses git output that is not UTF-8 (`notInRepository`) instead of decoding it with replacement characters.
- `devkit` no longer passes `BASH_ENV`, `ENV`, `SHELLOPTS`, `BASHOPTS`, `PS4` or an exported function (`BASH_FUNC_*`) of its own environment to a script. An exported `compgen` could defeat the line with which a script clears the functions it inherits.

### Fixed

- `check-api` reads the module selectors that the interface printer of Swift 6.4 writes (`Swift::UInt`, `Type.Module::member`) as the dotted spelling of the baselines, so an unchanged interface is no longer reported as changed on Swift 6.4. The baselines stay as they are.
- `devkit lint --analyze` without the path of a log prints `usage: devkit lint --analyze <xcodebuild log>` and exits with status 2, as the usage errors of the other commands do; it used to end with status 1 and a message of bash.

## [0.2.0] - 2026-10-27

The second release. It is made so that the DMAction pilot can pin a version that runs on Swift 6.4.

### Added

- The command `check-api` (compare, `--update`, `--since <ref>`, `--self-test`), taken from DMVariableBlurView with its normalizer cases. It reads `MODULE`, `SOURCE_DIR`, `SWIFT_FLAGS`, `LIBRARY_EVOLUTION`, `DEPENDENCIES` and `PREPARE` from `devkit.conf` and writes its work files to `.build/devkit/check-api`.

### Fixed

- `devkit` finds its scripts when the build was made by the Swift Build system, the default of Swift 6.4, which puts them in `DMDevKit_devkit.bundle/Contents/Resources/Resources`. Before, it exited with status 70 and "the resource folder ... is missing".

## [0.1.0] - 2026-10-19

The first release. It is made for the pilot in DMAction, which pins this exact version; the scripts that the libraries still keep
as copies come in later releases.

### Added

- The `devkit` command line tool: `devkit <command> [arguments]` runs a script from a fixed table, passes arguments,
  exit codes, standard output and standard error through unchanged, and forwards SIGINT and SIGTERM to the script.
- The path model: scripts get `DEVKIT_REPO_ROOT`, `DEVKIT_RESOURCES`, `DEVKIT_CONF` and `DEVKIT_WORK` as explicit paths.
- `devkit.conf`, schema version 1, and the loader that scripts source.
- Exit statuses of `devkit` itself: 64 for a mistake of the caller and 70 for a failure of `devkit`, so that 1 and 2 stay the scripts' own (see the README).
- The commands `lint`, `check-lint-contract`, `check-lint-tool` and `swiftlint-fetch`, with the SwiftLint helper and a table of the checksum of each SwiftLint version DMDevKit knows (0.65.1). The scripts take the repository, the helper and the settings from the paths `devkit` gives, never from their own location.
- The command `prepare-simulator`.
- CI on the newest Xcode and on the Swift 6.0 floor, with shellcheck and actionlint. Both lint tools are installed from
  Homebrew and are not pinned to a version; the log prints the version that ran.
