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

Every command, with its options, settings, output, exit statuses, needs and an example, is in the
[command reference](Documentation/CLI.md#commands). The reference is generated from the headers of the scripts,
and `devkit --help` lists the commands.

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
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"prepare-simulator","arguments":["iPhone 17","26.5"],"status":"ok","exit":0,"result":{"udid":"4F2A6B7C-0000-4D3E-8F9A-1B2C3D4E5F60"},"text":"4F2A6B7C-0000-4D3E-8F9A-1B2C3D4E5F60\n","error":null}
```

A job that has other work to do while the simulator boots starts it in its first step with `devkit prepare-simulator --start <folder> "iPhone 17" 26.5` and asks for the udid in the step that builds with `udid="$(devkit prepare-simulator --wait <folder> --timeout 600)"`. `--start` returns at once and leaves a process that does the same work, with its state in the folder (`started`, `pid`, then `udid`, `log` and, last, `status`). `--wait` shows the log on standard error, prints the udid, and ends 2 when the start failed, when no start was made in the folder, when the process is gone without a status, or when there is no status after `--timeout` seconds (default 600). Whether a runner keeps a process that a step leaves behind until a later step of the same job is a property of the runner; prove it on the runner of the job before relying on it.

</details>

<details>
<summary><code>devkit launch-example</code>: starts the example app on a booted simulator and can save a settled screenshot</summary>

```sh
swift run --package-path Tools devkit launch-example --udid "$udid" --screenshot /tmp/example.png -- --auto-hide 600
swift run --package-path Tools devkit --json launch-example --udid "$udid" --screenshot /tmp/example.png -- --auto-hide 600
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.1.0"},"command":"launch-example","arguments":["--udid","4F2A6B7C-0000-4D3E-8F9A-1B2C3D4E5F60","--screenshot","/tmp/example.png","--","--auto-hide","600"],"status":"ok","exit":0,"result":{"udid":"4F2A6B7C-0000-4D3E-8F9A-1B2C3D4E5F60","app":"/work/.build/devkit/launch-example/derived/Build/Products/Debug-iphonesimulator/Example.app","bundleId":"com.example.app","built":true,"pid":4335,"screenshot":"/tmp/example.png","settledAfterMs":1250,"terminated":false},"text":"launched com.example.app (pid 4335) on 4F2A6B7C-0000-4D3E-8F9A-1B2C3D4E5F60\n/tmp/example.png\n","error":null}
```

</details>

<details>
<summary><code>devkit ci-retry</code>: decides whether a CI run that lost macOS jobs is started again</summary>

```sh
swift run --package-path Tools devkit ci-retry --event pull_request --workflow-name CI --payload-attempt 1 --max-reruns 3 --run run.json --jobs jobs.json --annotations annotations --newer newer.json --summary summary.md
```

The command reads files: the run, the jobs of the attempt that the event names, and the annotations of each job that is not green, as `gh api` prints them. It writes nothing to GitHub. It prints `decision=retry` or `decision=hands-off` and a `reason=` slug (`lost-machine`, `real-failure`, `unknown-cancel`, `attempt-limit`, `newer-run`, and so on, listed in the [reference](Documentation/CLI.md)). The reusable workflow `.github/workflows/ci-retry.yml` fetches the files and calls `rerun-failed-jobs` only when the decision is `retry` and `dry-run` is off; see "Retrying a run that lost macOS jobs" below.

</details>

<details>
<summary><code>devkit lint</code>: lints the repository with the pinned SwiftLint</summary>

```sh
swift run --package-path Tools devkit lint
swift run --package-path Tools devkit --json lint
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"lint","arguments":[],"status":"ok","exit":0,"result":{"files":88,"violations":[]},"text":"lint: no violations (SwiftLint 0.65.1) in 88 files.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-lint-contract</code>: proves that the lint rules of the repository fire</summary>

```sh
swift run --package-path Tools devkit check-lint-contract
swift run --package-path Tools devkit --json check-lint-contract
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-lint-contract","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-lint-contract: the 12 rules fire on 31 expected lines of 12 fixtures and on no other line.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-lint-tool</code>: proves that the SwiftLint helper stays whole</summary>

```sh
swift run --package-path Tools devkit check-lint-tool
swift run --package-path Tools devkit --json check-lint-tool
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-lint-tool","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-lint-tool: ok   the tool stays whole while another run unpacks\ncheck-lint-tool: ok   the new tool replaces the old one by a rename\ncheck-lint-tool: ok   two first-time runs at once both succeed\ncheck-lint-tool: ok   a wrong checksum is removed and never unpacked\ncheck-lint-tool: ok   a failed download and a failed unpack leave nothing behind\ncheck-lint-tool: the 4 behaviours of swiftlint-tool.sh hold.\n","error":null}
```

</details>

<details>
<summary><code>devkit swiftlint-fetch</code>: fetches one SwiftLint version</summary>

```sh
swift run --package-path Tools devkit swiftlint-fetch 0.65.1
swift run --package-path Tools devkit --json swiftlint-fetch 0.65.1
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"swiftlint-fetch","arguments":["0.65.1"],"status":"ok","exit":0,"result":null,"text":"/work/repo/.build/tools/swiftlint-0.65.1/swiftlint\n","error":null}
```

</details>

<details>
<summary><code>devkit check-api</code>: compares the public interface with its baseline</summary>

```sh
swift run --package-path Tools devkit check-api
swift run --package-path Tools devkit --json check-api
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-api","arguments":[],"status":"ok","exit":0,"result":{"delta":"none"},"text":"check-api: the public interface matches the baseline.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-release</code>: checks a release version before the tag</summary>

```sh
swift run --package-path Tools devkit check-release 1.2.0
swift run --package-path Tools devkit --json check-release 1.2.0
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-release","arguments":["1.2.0"],"status":"ok","exit":0,"result":{"version":"1.2.0","released":"2026-12-02","pod":"1.2.0"},"text":"check-release: the changelog agrees on 1.2.0, released 2026-12-02.\n","error":null}
```

`check-release --latest [<file>]` prints the newest release heading of the changelog as `version date`, and `check-release --releases [<file>]` prints every release heading, newest first, one line each. Both read the changelog alone (no `devkit.conf`, no git) with one strict rule: a heading with nothing after its bracket, such as `## [Unreleased]`, is passed over, and any other heading that opens with `## [` must read `## [x.y.z] - YYYY-MM-DD`, or it is named and the command ends with status 1, so that an older release never stands in for a newest one that is written wrongly. With `--json` the result is `{"version", "date"}` or `{"releases": [{"version", "date"}, ...]}`.

</details>

<details>
<summary><code>devkit check-tag</code>: checks that a release tag sits on a commit main has been at, and was not moved</summary>

```sh
swift run --package-path Tools devkit check-tag --on-main 1.1.0 --commit "$GITHUB_SHA"
swift run --package-path Tools devkit --json check-tag --on-main 1.1.0 --commit "$GITHUB_SHA"
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.3.0"},"command":"check-tag","arguments":["--on-main","1.1.0","--commit","750f2353d02dd43d1926e2efad27774d21e289d4"],"status":"ok","exit":0,"result":{"check": "on-main", "tag": "1.1.0", "commit": "750f2353d02dd43d1926e2efad27774d21e289d4", "main": "origin/main"},"text":"","error":null}
```

`--commit` has no default: the commit under test is the one the caller names. `--on-main` asks whether main itself was at that commit, which it reads from the first-parent line of main, so a commit inside a merged branch is refused. `--unmoved` asks the remote whether the tag still names the commit under test; for an annotated tag the peeled line, the commit the tag object points to, is the one that counts. Without either option both checks run, the first one first. Neither reads `devkit.conf`.

</details>

<details>
<summary><code>devkit export-coverage</code>: exports line coverage to LCOV</summary>

```sh
swift run --package-path Tools devkit export-coverage tests.xcresult MyLibrary coverage.lcov
swift run --package-path Tools devkit --json export-coverage tests.xcresult MyLibrary coverage.lcov
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"export-coverage","arguments":["tests.xcresult","MyLibrary","coverage.lcov"],"status":"ok","exit":0,"result":null,"text":"export-coverage: wrote coverage.lcov (14 files)\n","error":null}
```

</details>

<details>
<summary><code>devkit count-tests</code>: checks that every test ran and passed</summary>

```sh
swift run --package-path Tools devkit count-tests --label iOS tests.xcresult 'Tests/*.swift'
swift run --package-path Tools devkit --json count-tests --label iOS tests.xcresult 'Tests/*.swift'
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"count-tests","arguments":["--label","iOS","tests.xcresult","Tests/*.swift"],"status":"ok","exit":0,"result":{"label":"iOS","expected":128,"total":128,"passed":128,"failed":0,"skipped":0,"expectedFailures":0},"text":"iOS: all 128 tests ran and passed.\n","error":null}
```

</details>

<details>
<summary><code>devkit coverage-gate</code>: fails when the line coverage is under its floor</summary>

```sh
swift run --package-path Tools devkit coverage-gate tests.xcresult
```

The target, the floor and the exclusions come from `devkit.conf` (`COVERAGE_TARGET`, `COVERAGE_FLOOR`,
`COVERAGE_EXCLUDE_FILES`, `COVERAGE_EXCLUDE_TYPES`). The bundle needs tests run with `-enableCodeCoverage YES`.

</details>

<details>
<summary><code>devkit check-snippets</code>: builds every Swift code block of the documentation</summary>

```sh
swift run --package-path Tools devkit check-snippets
```

Reads the tracked Markdown files and the `///` comments under `Sources/`. A block is fenced ```` ```swift ```` on a line of its own.
`devkit.conf` names the product with `MODULE` and, if it wants both, the language modes with `SNIPPET_SWIFT_MODES=(5 6)`.

</details>

<details>
<summary><code>devkit check-installation</code>: proves what a consumer of the package gets</summary>

```sh
swift run --package-path Tools devkit check-installation
```

Reads every manifest file, holds the README's installation manifest against the changelog and the package, and builds it
against a tagged copy of the sources. `devkit.conf` names `MODULE`, `INSTALL_URL` and the approved `INSTALL_DEPENDENCIES`. `--self-test` checks
its decisions without a compiler.

</details>

<details>
<summary><code>devkit check-wrappers</code>: proves that the wrapper scripts forward faithfully</summary>

```sh
swift run --package-path Tools devkit check-wrappers
swift run --package-path Tools devkit --json check-wrappers
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-wrappers","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-wrappers: ok   check-api.sh forwards its arguments, directory, status and streams\ncheck-wrappers: the 1 script forwards to devkit as it should.\n","error":null}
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
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"ci-changes","arguments":["--classify","pull_request","refs/pull/1/merge"],"status":"ok","exit":0,"result":{"schema":1,"command":"ci-changes","event":"pull_request","ref":"refs/pull/1/merge","reason":null,"paths":[{"path":"README.md","class":"document"}],"groups":{"light":"run","heavy":"skip"},"jobs":[]},"text":"light=run\nheavy=skip\n","error":null}
```

</details>

<details>
<summary><code>devkit check-cli-docs</code>: checks this section in a repository</summary>

```sh
swift run --package-path Tools devkit check-cli-docs
swift run --package-path Tools devkit --json check-cli-docs
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-cli-docs","arguments":[],"status":"ok","exit":0,"result":null,"text":"check-cli-docs: all 13 commands are documented.\n","error":null}
```

</details>

<details>
<summary><code>devkit check-warnings</code>: fails on a warning of the repository in a build log</summary>

```sh
swift run --package-path Tools devkit check-warnings build.log
swift run --package-path Tools devkit --json check-warnings build.log
```

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-warnings","arguments":["build.log"],"status":"ok","exit":0,"result":{"warnings":[],"compiled":42,"missing":[]},"text":"check-warnings: no warning from this repository's files in build.log.\n","error":null}
```

</details>
<!-- cli:end -->

The SwiftLint commands need `curl` (only for the first fetch of a version), `unzip` and `shasum`. Every script clears the shell functions it inherits before it runs, and `devkit` does not pass `BASH_ENV`, `ENV`, `SHELLOPTS`, `BASHOPTS`, `PS4` or an exported function (`BASH_FUNC_*`) to a script at all, so these cannot make bash run the caller's code or replace `shasum`, `unzip`, `git` or another tool before the script starts. The caller is trusted otherwise: `PATH`, the other variables (`GIT_*` among them), and the repository and its `devkit.conf`, are the caller's to choose.

A command reads the settings of the repository from `devkit.conf` at the repository root (schema version 1) and gets the
paths it needs from `DEVKIT_REPO_ROOT`, `DEVKIT_RESOURCES`, `DEVKIT_CONF` and `DEVKIT_WORK`. A name the schema does not
have is status 2, so a repository adds a new setting such as `COCOAPODS` (since 0.6.0) or `CLI_CATALOG` (since 0.7.0) in the
change that moves its pin to a release that knows it. A line that starts with a name and has a blank before `=` or `+=`, or a blank after it with a word behind, is status 2 too.

## Retrying a run that lost macOS jobs

When GitHub gives a macOS job no machine, the job ends cancelled before its first step and the run is red for no fault of the code. A caller workflow in the repository of the CI it watches starts the failed jobs again, at most three times, and leaves every real failure alone. The commit after `@` is the one of DMDevKit that holds the workflow and the command:

```yaml
name: CI retry
on:
  workflow_run:
    workflows: [CI]
    types: [completed]
permissions:
  actions: write
  checks: read
jobs:
  retry:
    if: github.event_name == 'workflow_run' && github.event.workflow_run.conclusion == 'failure'
    uses: nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@<40 hexadecimal characters>
    with:
      dry-run: true
```

Start with `dry-run: true`: the job summary shows the decision and the table of the jobs and nothing is started. Switch to `false` when the decisions are right. `devkit ci-changes --check-retry-caller <file>` proves the caller: a list of what is allowed, and every other line is a fault. The caller has exactly those two rights, jobs that only call the workflow pinned to a commit, and nothing else (no steps, no shell, no secrets). A call with `dry-run: false` runs on the event `workflow_run` only and names no `run-id`. The workflow file of the caller must be on the default branch before `workflow_run` runs it. `devkit ci-changes --check-pins <file>` proves for any workflow file that every call of `ci-retry.yml` or `tag-on-main.yml` of DMDevKit is pinned to a commit of 40 lowercase hexadecimal characters.

## Exit statuses

The statuses of `devkit` itself, and that a script's own status is passed through, are in the
[reference](Documentation/CLI.md#exit-statuses); the exit statuses of each command are in its entry.

## Status

Release 1.3.0 has the commands `prepare-simulator`, `launch-example`, `ci-retry`, `check-tag`, `lint`, `check-lint-contract`, `check-lint-tool`, `swiftlint-fetch`, `check-api`, `check-release`,
`export-coverage`, `count-tests`, `check-wrappers`, `ci-changes`, `check-cli-docs` and `check-warnings`. The next release adds `coverage-gate`, `check-snippets` and `check-installation`. It runs on
Swift 6.4 (0.1.0 did not: it could not find its scripts there; since 0.2.0 it does, and since 0.3.0 `check-api` reads the module selectors that Swift 6.4 prints).
The CI installs `shellcheck` and `actionlint` from
Homebrew at whatever version Homebrew has;
the version is printed in the log and is not pinned.

DMDevKit lints itself with its own `lint` command and the rules in `.swiftlint.yml` (the rules the three libraries share, without their layer rules). The CI job `lint` runs `devkit lint` and `devkit lint --analyze` on the log of `swift build --build-tests -v`; both must report no violation. The CI job `linux` runs `ci-changes --self-test` through `run.sh` on `ubuntu-24.04`, without
Swift, Python or `jq`.
