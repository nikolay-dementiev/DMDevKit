# devkit command reference

`devkit` runs the shared scripts of DMDevKit against the repository it is started in. In a repository with a nested
`Tools/Package.swift` that depends on DMDevKit, start it from inside that repository:

```sh
swift run --package-path Tools devkit --help
```

- The usage lines below leave out `swift run --package-path Tools`.
- `devkit --help` lists the commands and `devkit --version` prints the release.
- `devkit` ends with 0, 1 or 2, or 128 + n for a signal; see [Exit statuses](#exit-statuses). A status of a script outside that set is turned into 2 with the error kind `internal`.
- Settings come from `devkit.conf` at the repository root (schema version 1). A name that the schema of the pinned
  release does not have is status 2, and so is a line that starts with a name and has a space or a tab before its `=`, or
  after it with a value behind.
- `devkit <command> --help` prints the header of the script of the command, and `--json` turns the output of any command
  into one document; see [JSON output and help](#json-output-and-help).

## Without Swift: run.sh

A job without Swift, such as a filter job on Linux, runs a command from a checkout of DMDevKit:

```text
<DMDevKit>/Sources/devkit/Resources/run.sh <command> [<argument>...]
```

It sets what `devkit` sets for the repository of the current folder and starts the script with `/bin/bash`, so the
arguments, the streams and the exit status are the script's own. Only a command whose script is Bash runs this way. It
needs Bash, git, the usual tools of the system (such as `awk` and `env`) and what the command itself needs;
`ci-changes` also uses `grep` and `sed`, and the object of its result needs `iconv`. Exit statuses: those of the script; 2 no
command, an unknown one, one that needs `devkit`, a folder outside a git repository, or a command that cannot be
started.

## JSON output and help

Two options belong to `devkit` itself, `--json` and `--help`. They are read before the command and at the start of its
arguments, in any order; the first other word ends them.

```text
devkit [--json] [--help] <command> [--json] [--help] [--] [<argument>...]
```

- `--` ends the options and is consumed, also before the command. A `--json` or `--help` behind it, or behind the first
  argument of the command, is the command's own: `devkit ci-changes -- --json ...` hands `--json` to the script.
- `--version` is only the first argument. `devkit --version --json` prints the version as an envelope whose `result` is
  `{"version": ...}`. `devkit --json --version` is an unknown command, status 2.
- `devkit <command> --help` prints the header of the script of the command, the comment block at its top with the comment
  marks taken off, and exits 0. `devkit --help <command>` does the same. No script runs.
- `devkit --help` lists the commands. `devkit --help --json` prints the catalog; `devkit <command> --help --json` is an
  envelope with the header as `text` and `result` null.

### The envelope

`devkit --json <command> [arguments]` runs the script with its standard output captured, and prints one JSON object on
one line, the envelope, in place of that output:

```json
{"schema":2,"tool":{"name":"devkit","version":"1.0.0"},"command":"check-api","arguments":[],"status":"ok","exit":0,"result":{"delta":"none"},"text":"check-api: the public interface matches the baseline.\n","error":null}
```

| Key | Meaning |
|---|---|
| `schema` | 2 |
| `tool` | `{"name": "devkit", "version": ...}`: the name of the tool and its release |
| `command` | the name of the command, or null when there was none |
| `arguments` | the arguments after the command, with `--` consumed |
| `status` | `ok`, `failure` or `usage`, by the table below |
| `exit` | the exit status of the script, or of `devkit` when no script ran; the process exits with it too |
| `result` | the object that the script wrote to `DEVKIT_RESULT`, or null |
| `text` | what the script printed on standard output, without colour codes, in UTF-8 (a byte that is not is replaced) |
| `error` | null, or `{"kind": ..., "message": ...}` |

Standard error and standard input are the script's own, so a person sees the log as always. The script runs with
`NO_COLOR=1`.

`status` and `error` follow from the command and the exit:

| Exit | `status` | `error` |
|---|---|---|
| 0 | `ok` | null |
| 1 | `failure` | null |
| 2 | `usage` | what the script says in `devkit_error` (below), else kind `usage` and a message that points at standard error |
| any other status of the script, except 129 to 159 | `usage` | kind `internal`, "the script ended with status N", exit 2, `result` null |
| 128 + n | `failure` | kind `signal`, "ended by signal n" |

A result file that does not hold one JSON object is kind `internal` and exit 2. A result file that `devkit` cannot read after
the run (a script that removed it) is another case: exit 2, kind `environment`, and the text of the script is not
in the envelope.

### The catalog

`devkit --help --json` prints `{"schema":2,"tool":{..},"exits":{..},"commands":[..]}`. `exits` maps each status a caller
can meet to its meaning. Each command has `name`, `summary`, `interpreter` (`bash` or `python`) and `help`, the header
that `devkit <command> --help` prints. The key `interpreter` is left out (it is never `null`) for a command that is not a
script, such as a Swift command of a feature CLI that builds its catalog with `DevKitContract`; every command of `devkit` has it. The list is in the order of the table behind `devkit --help`.

### For script authors: DEVKIT_RESULT

In `--json` mode `devkit` sets `DEVKIT_RESULT` to a file that is empty and private to the run. A script that has something
to say besides its text writes one JSON object there, and `devkit` embeds it as `result`. Without `--json` the variable is
not set and a script runs as before. The object is one line: `devkit` embeds the text of the file as it is, so an object on
several lines would break the one-line envelope, and the helper always writes one line. `Scripts/lib/devkit-result.sh`
writes the object:

```bash
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
devkit_result_write --rows warnings file:str,line:int,column:int,message:str "$ROWS_FILE" --int compiled 12 --strings missing "$MISSING_FILE"
devkit_result_error environment "the build compiled nothing"
```

- `devkit_result_write` takes `--int KEY NUMBER`, `--string KEY TEXT`, `--strings KEY FILE` (one string for each line),
  `--rows KEY NAME:TYPE,... FILE` (one object for each line; fields split by tabs; TYPE is `str` or `int`) and
  `--raw FILE` (the object as it is; it goes alone). Escaping is done by the `json` module of `python3`, never by hand. The
  file is written once, after every argument has been checked; a mistake prints a line that starts with `devkit-result:`
  and returns 2.
- `devkit_result_error KIND MESSAGE` writes `{"devkit_error":{"kind":..,"message":..}}`, with KIND `usage`,
  `configuration`, `environment` or `internal`. `devkit` takes it as the `error` of the envelope only when the script
  exits 2. At any other exit it is not taken as the error: the envelope is kind `internal` with exit 2, because a script
  that reports an error exits 2.
- Both do nothing when `DEVKIT_RESULT` is not set, and return 2 when `python3` is not on `PATH`.
- `run.sh` and `devkit` without `--json` take `DEVKIT_RESULT` out of the environment of the script, so a variable left
  behind by the caller is never written to.

### Results of the commands

Under `--json` these commands put an object in `result`; without it they print what they printed before. The keys of every
object are camelCase (`expectedFailures`), which is the one spelling rule of the results, and they are frozen with the
release: a key is never renamed or removed within a major version. A key that is not in the table is not written.

| Command | Keys | When |
|---|---|---|
| `lint` | `files` (int, the files linted), `analyzed` (int, only with `--analyze`), `violations` (rows, below) | exit 0, with no row, and exit 1 |
| `count-tests` | `label` (string), `expected` (int, the test methods in the sources), `total`, `passed`, `failed`, `skipped`, `expectedFailures` (int, 0 when the bundle has none) | exit 0 and exit 1 |
| `check-api` | `delta` (`none`, `added` or `removed`; `removed` also means changed) | compare and `--since`; compare ends 1 for anything but `none`, `--since` ends 0 for `added` |
| `check-api --since` | `baseline` (`missing`, when the ref holds no baseline; there is no `delta` then) | exit 0 |
| `check-api --update` | `updated` (true) | exit 0 |
| `prepare-simulator` | `udid` (string) | exit 0 |
| `launch-example` | `udid`, `app` (absolute path), `bundleId`, `built` (bool), `pid` (int), `screenshot` (absolute path, or null), `settledAfterMs` (int, or null), `terminated` (bool) | exit 0 only |
| `check-release` | `version`, `released` (`YYYY-MM-DD`), `pod` (the frozen pod version, not written when the library has no pod) | exit 0 only |
| `check-installation` | `manifests` (strings, the manifest files read), `version` (the one the README asks for), `copy` (the name of the tagged copy), `build` (`host` or `ios-simulator`), `findings` (strings); a key whose check did not run holds the empty text, and the two lists are empty | exit 0 and exit 1 |

A row of `lint.violations` has `file` (string), `line` (int), `column` (int, or null when SwiftLint gives none), `severity`
(`error` or `warning`), `rule` (the identifier of the rule) and `message`. The rows follow SwiftLint's json reporter through
a mapping inside devkit, so a release of SwiftLint cannot change a key.

## Exit statuses

| Status | Meaning |
|---|---|
| 0 | The script succeeded, or `--help` or `--version` ran. |
| 1 | A finding: a check ran and found something. The script's own status. |
| 2 | A failure: a mistake of the caller, a configuration or environment problem, or an internal error; the kind is in `error.kind` of the envelope. This is also what `devkit` itself ends with when no script ran: no command, an unknown command, a working directory in which git cannot find the repository (the message quotes the first line git wrote, such as a refusal over the ownership of the folder), a missing folder with the scripts, or git or the interpreter that cannot start. |
| 128 + n | A signal ended the script, or `devkit` forwarded the signal n (SIGINT is 130, SIGTERM is 143). |

Any other status of a script (3 to 128, and 160 to 255) is not part of the contract. `devkit` ends with 2 and the kind
`internal`, and says "the script ended with status N".

## Commands

Each entry below is the header of the script of the command, as `devkit <command> --help` prints it, and it is generated: the
part between the two marker lines is what `devkit --help --markdown` prints. Edit a header, not this part, then regenerate it
from the root of a checkout of DMDevKit:

```text
{ sed '/^<!-- devkit:commands:begin -->$/,$d' Documentation/CLI.md; swift run devkit --help --markdown; } > CLI.new && mv CLI.new Documentation/CLI.md
```

A test of `swift test` regenerates the part and fails when it differs from this file. The usage lines leave out
`swift run --package-path Tools`.

<!-- devkit:commands:begin -->
<!-- Generated by `devkit --help --markdown` from the script headers. Do not edit between the markers. -->

### prepare-simulator

Prepares the simulator that a CI job builds and tests on, and prints its udid.

```text
devkit prepare-simulator <device type name> <version> [iOS|watchOS]
devkit prepare-simulator --start <folder> <device type name> <version> [iOS|watchOS]
devkit prepare-simulator --wait <folder> [--timeout <seconds>]
```

Example:

```text
udid="$(devkit prepare-simulator "iPhone 17" 26.5)"
udid="$(devkit prepare-simulator "Apple Watch Series 11 (46mm)" 26.5 watchOS)"
```

--start does the same work in a process that outlives the step that started it, and returns at once with status 0 and nothing on
standard output. It writes into \<folder\>: `started` (the mark that a start was made), `pid` (the process), then, as that process
ends, `udid` and `log` (what standard error carried) and, last of all, `status` (its exit status). The files of an earlier start
are removed first. --wait waits for `status` and ends as the synchronous form would: the log on standard error, the udid on
standard output and status 0, or status 2 when the start failed. It also ends with status 2 when no start was made in the
folder (a usage error), when the process is gone and left no status (its status is read once more before that is said, because
it may have ended right after writing it), and when there is no status after --timeout seconds (default 600). A job starts the
simulator in its first step and waits for the udid in the step that builds.

The platform is iOS when it is left out, and then the script behaves as it did before the
argument existed.

The newest available runtime of that platform and version is used, or of a patch release of
it: an image keeps its label when its runtime moves to 26.5.1. The available device of that
name on that runtime is used; when the image has none, the script creates it from the device
type. The device is booted, and the script waits until the boot completes. A job passes the
udid to xcodebuild as id=\<udid\>, never a name and an OS: a hosted image can list a runtime
with no device in it, and a destination that names a missing device fails before the build
(xcodebuild ends with status 70).

Standard output is the udid and nothing else. Standard error carries the progress, the runtime
used and whether the device was created.

Exit codes: 0 the simulator is booted. 2 no available runtime of that platform and version is
listed within five minutes, the device type does not exist or the runtime does not support it,
a step on the device failed, or the usage is wrong; under `devkit --json` the kind of the error
is environment for the first four and usage for the last. The script never ends 1: it checks
nothing, so it has no finding.

### launch-example

Starts the example app of a repository on a booted simulator, in the state its launch arguments ask for, and takes a
screenshot of it once the screen stands still.

```text
devkit launch-example --udid <udid> [--app <path.app>] [--screenshot <file.png>]
                      [--settle <frames>:<seconds>] [--timeout <seconds>]
                      [--appearance light|dark] [--terminate] [-- <app arguments>...]
```

Example:

```text
udid="$(devkit prepare-simulator "iPhone 17" 26.5)"
devkit launch-example --udid "$udid" --screenshot docs/example.png --appearance dark -- --scene gallery
```

Without --app the example is built first, from EXAMPLE\_PROJECT (a .xcodeproj or a .xcworkspace) and EXAMPLE\_SCHEME of
devkit.conf, for the simulator that --udid names, with -onlyUsePackageVersionsFromResolvedFile, into
.build/devkit/launch-example. One build at a time per repository: a second run shares that folder, so give it --app. The
build must leave exactly one .app; with more, the script names them and asks for --app. The bundle id is read from the
app. A copy of the example that an earlier run installed is uninstalled first, so that the new build is what runs; no other
app is removed. The script boots, creates, erases and shuts down no simulator: it needs one that is booted, and
prepare-simulator makes it.

Everything after -- reaches the app unchanged, one word each, empty words and a second -- included.

With --screenshot the home screen is shown first, so that the status bar carries no link back to another app, and the status
bar is set to 9:41, a full battery and full signal. A frame of the home screen is taken. Then the example is launched and
frames are taken until \<frames\> of them in a row are equal byte for byte and the first and the last are at least
\<seconds\> apart on a monotonic clock (--settle, default 3:1; at least 2 frames). A frame equal to the home screen never
counts. --timeout is the whole wait after the launch, 30 seconds by default, and has to be longer than \<seconds\>; the build is
not under it. The screenshot is written beside its place and moved onto it, so a reader never finds half of it. The
screen that never stands still ends 1 and keeps its last frame as \<file\>.unsettled.png; a file of that name from an earlier
run is removed when the run starts. --settle and --timeout need --screenshot.

What the settle rule cannot see: an animation that repeats exactly, a spinner that is in the same position at every frame,
a screen that is still while the app waits for something, and a change in a part of the screen that the pixels of two frames
do not show. A job that needs such a screen passes an argument that stops the animation.

The app is checked after every frame, and once after the launch without --screenshot: the pid that simctl launch printed
has to be listed by launchctl under UIKitApplication:\<bundle id\>\[. An app that crashed after it drew its first frame is seen
by the last check, which comes after the last frame, as far as launchctl still lists it.

--appearance sets the interface style for the run and puts back the one that was set before. The status bar and the
appearance are put back on every path, a signal included, and only when this run set them; an override that somebody set
before the run is replaced by ours and then cleared. --terminate ends the example when the run ends, also after a finding
that came after the launch.

Relative paths of --app and --screenshot start at the root of the repository. The folder of --screenshot has to exist.

Standard output is the line "launched \<bundle id\> (pid \<n\>) on \<udid\>", and with --screenshot a second line with the
absolute path of the picture. Everything else goes to standard error; a build that failed prints the path of its log and
the last lines of it. Under --json the result is {"udid", "app", "bundleId", "built", "pid", "screenshot", "settledAfterMs",
"terminated"}: app and screenshot are absolute paths, settledAfterMs is the time from the launch to the settled frame, and
screenshot and settledAfterMs are null without --screenshot.

Exit codes: 0 launched. 1 a finding about the example: it does not build (xcodebuild status 65, which is a compile error and
also a scheme that does not exist; the log says which), it is not running after the launch, or the screen never stood still.
2 the call or the machine is wrong: a usage error, a missing EXAMPLE\_PROJECT or EXAMPLE\_SCHEME (kind configuration), no booted
simulator with that udid, --app that is no app, simctl or xcodebuild missing or refusing, or any other status of xcodebuild
(66 a project that is not there, 70 an unknown device, 74 packages that do not resolve), with that status in the message.
A signal ends it with 128 + n (129, 130, 143), after the cleanup.
With --terminate the example is ended before the result is written; the result says "terminated": true only when simctl
terminate ended 0. A terminate that failed is a warning on standard error and the status stays 0.

### ci-retry

Decides whether a CI run that failed should be started again, because GitHub gave some of its jobs no machine.

```text
devkit ci-retry --event <event> --workflow-name <name> --payload-attempt <n> --max-reruns <n>
                --run <run.json> --jobs <jobs.json> --annotations <folder> [--newer <runs.json>] [--summary <file>]
devkit ci-retry --self-test
```

It reads files and writes nothing to GitHub; a workflow fetches the answers of the REST API with `gh api` and acts on the
decision. The files are the run (fetched after the event, so that its attempt is the live one), the jobs of the attempt that
the event names (all pages, with total\_count), one file \<job id\>.json in the folder for each job that was cancelled before
its first step (the annotations of its check run), and, for pull\_request and push, the newest runs of the same workflow.

Standard output is two lines, in the form that $GITHUB\_OUTPUT takes: decision=retry\|hands-off and reason=\<slug\>.
--summary writes the table of the jobs and the reason as Markdown, for the job summary of the workflow. Under devkit --json the
result is {"decision", "reason", "attempt", "jobs": \[{"name", "conclusion", "steps", "verdict"}\]}.

A run is retried only when every rule holds, in this order (the reason of the first one that does not is the answer):

```text
workflow-not-ci        the run is not of the workflow named by --workflow-name
event-not-listed       the event is not pull_request, push, schedule or workflow_dispatch
not-failure            the conclusion of the run is not failure (cancelled, success, anything else)
attempt-changed        the attempt of the run is not the one of the event: a newer attempt exists
attempt-limit          the attempt is more than --max-reruns: the run has been started again that many times
real-failure           a job that is not green ran steps, or ended in another way than cancelled
unknown-cancel         a job was cancelled before its first step without the known annotation of a lost machine
no-lost-job            no job is red: nothing to start again
newer-run              (pull_request and push) a run of the same workflow, branch and event with a larger run number exists
```

Otherwise the decision is retry with the reason lost-machine. The annotation that proves a lost machine is the one of level
failure with the text "The job was not acquired by Runner of type hosted even after multiple attempts".

An answer that is incomplete or cannot be read (a missing or empty file, text that is not JSON, fewer jobs than total\_count,
jobs of another attempt than the event names, no annotations for a cancelled job, no list of newer runs where it is needed)
is an error and never a retry.

Needs python3.

Example:

```text
devkit ci-retry --event pull_request --workflow-name CI --payload-attempt 1 --max-reruns 3 \
    --run run.json --jobs jobs.json --annotations annotations --newer newer.json --summary summary.md
```

Exit codes: 0 a decision was made (retry and hands-off both), 2 wrong usage, not run through devkit, or an answer that is
incomplete or cannot be read.

### check-api

Compares the public interface of the library with the committed baseline.

```text
devkit check-api               compare, exit 1 on any difference
devkit check-api --update      rewrite the baseline from the current sources
devkit check-api --since <ref> print the lines the baseline lost, changed or gained since
                               a git ref, such as a release tag, without a compiler
devkit check-api --since <ref> --summary
                               the same as Markdown for a job summary; exit 0 for any delta
devkit check-api --self-test [<case name>]
                               run the normalisation on the cases in the Fixtures/API/normalizer
                               folder of DMDevKit, no compiler needed; with a case name, that case alone
```

Any difference fails. A removed or changed line breaks the public contract: it needs a new major
version. The check cannot tell a line that a new compiler reworded from a line that the code
changed, so both count. An added line is additive only after a review. A new case of a public
enum (a switch over it stops compiling), a protocol requirement without a default implementation
(every type that conforms to it stops compiling) and an overload that makes an existing call
ambiguous are breaking and need a new major version; a requirement with a default implementation
is additive only when its name is new to the protocol and to its extensions. This check cannot
see which of them an added line is. Nor does --since see the order
of the members of a type, so the order of the cases of an enum, which decides allCases and the
raw values that are not written out, is invisible to it. So are the order and the repetition of
the statements in the body of an inlinable function, which no baseline of these packages holds
today. Run with --update and commit the baseline together with the change, so the whole API
delta is readable in the diff of one file.

The interface text depends on the compiler and the SDK. CI runs this check on one
pinned Xcode; after a toolchain change the baseline may need --update with no API change.

The library is compiled for the iOS simulator at the iOS version that its Package.swift declares as its platform
(18.0 for .iOS(.v18)), so a public signature that uses a newer symbol without @available fails here as it fails in the
build. A package with no Package.swift or no iOS platform is compiled at 17.0; a manifest that cannot be read is exit 2.

Settings: MODULE and SOURCE\_DIR of devkit.conf are required; SWIFT\_FLAGS, LIBRARY\_EVOLUTION (no unless it says yes),
DEPENDENCIES and PREPARE are as the library needs them. --since and --self-test read none of them.

Output is the verdict on standard output; for a difference, the explanation and a unified diff are on standard error.
The work files are in .build/devkit/check-api. A comparison and --update need xcrun with the iOS simulator SDK.

Example:

```text
devkit check-api --since 1.1.0
```

Exit codes: 0 the same interface, 1 a different interface, 2 the check could not run.
With --since: 0 the same, or lines were only added, or the ref holds no baseline; 1 a line was
removed or changed; 2 the comparison could not run (no such ref, no baseline in the working
tree). Under --json the result says which of the 0 cases it was: "delta" is "none", "added" or
"removed", and "baseline" is "missing" when the ref holds none (the interface was not recorded,
and there is no delta then).

### export-coverage

Exports the line coverage of a library target from an Xcode result bundle to LCOV.

```text
devkit export-coverage <xcresult> <target> <output>
```

The files are those under Sources/\<target\> of the repository that have executable lines; the counts come from xccov.
Nothing is written when the export fails.

Standard output is the LCOV file's path and the number of files, on one line.

Needs python3 and xcrun.

Example:

```text
devkit export-coverage tests.xcresult MyLibrary coverage.lcov
```

Exit codes: 0 written, 1 the export failed (no executable file, a bad count, xccov failed), 2 wrong usage or not run
through devkit.

### coverage-gate

Fails when the line coverage of the library target is under its floor.

```text
devkit coverage-gate <result bundle>
```

The report comes from `xcrun xccov view --report --json`, so the tests must have run with -enableCodeCoverage YES.

The settings of devkit.conf:

```text
COVERAGE_TARGET          the target of the report: its name up to the first dot, so Lib and Lib.framework both match
COVERAGE_FLOOR           the floor in percent, a number from 90 to 100; only devkit.conf sets it
COVERAGE_EXCLUDE_FILES   "<path under SOURCE_DIR>|<why>" for each file left out of the measure
COVERAGE_EXCLUDE_TYPES   "<Type>|<why>" for each type whose functions are left out
```

An exclusion that matches nothing is an error, so that it cannot outlive what it excluded.

The lines are summed over the functions of the files that count. The gate compares exactly: a run of 89.996 percent prints
90.00 and is under a floor of 90. When the files' own totals disagree with the sum of their functions, one line says what
they are.

Output is one line with the verdict, one line for each exclusion, and one line for each file with lines not covered.

Needs python3 and xcrun.

Example:

```text
devkit coverage-gate tests.xcresult
```

Exit codes: 0 at or above the floor; 1 below the floor, and only that; 2 no measurement: wrong usage, a missing bundle,
settings that are wrong, xccov failed, a report that cannot be read, or run outside devkit.

### count-tests

Checks that every test method of some test files ran, and passed, in a result bundle.

```text
devkit count-tests [--label <text>] <xcresult> <glob>...
```

The expected number is the test methods in the files that the globs name (git pathspecs, relative
to the repository, among the files git tracks). The pattern allows attributes, also with
arguments such as @available(iOS 18, \*), the modifiers public, open, internal, final, override and
nonisolated before func, and a test that returns nothing. The summary of the bundle comes from
xcresulttool and must hold exactly that many tests, all passed, none failed, none skipped: a run
that lost a test class, or has a test that skips itself, passes the build and the coverage floor
too. Nothing is expected to skip by design here: a job whose tests may skip on some device keeps
its own reader, which names the tests that may.

A test that meets its XCTExpectFailure is an expected failure to xcresulttool, not a pass. It counts
as passed here, and the output names how many there were. A test whose expectation is not met is a
failed test.

--label names the count in every message, such as the platform of the run.

Output is one line with the number of tests; a disagreement is named on standard error.

Needs git, python3 and xcrun.

Example:

```text
devkit count-tests --label iOS tests.xcresult 'Tests/*.swift'
```

Exit codes: 0 every test ran and passed, 1 the counts disagree (or there is no test method), 2 the
check could not be made: wrong usage, a search or xcresulttool that failed, a summary that cannot
be read. A search that fails is never an expected count of 0.

### check-release

Checks a release version against the changelog, and, in a repository with a pod, that the podspec
names the frozen version.

```text
devkit check-release <version>           check; exit 1 if not ready, 2 if it cannot compare
devkit check-release --notes <version>   print the changelog section of that version
devkit check-release --latest [<file>]   print the newest release heading of the changelog: version and date
devkit check-release --releases [<file>] print every release heading of the changelog, newest first
devkit check-release --self-test [<case name>]   run the decisions of this script in scratch repositories, or the one case
                                         of that exact name
```

A release starts from a tag that is the version itself, such as 1.1.0. The newest heading of
CHANGELOG.md must be `## [1.1.0] - YYYY-MM-DD`, with the date of the release. The release notes
are the section under that heading. The release workflow runs this script on the tag; run it before
you push one.

--latest and --releases read nothing but the changelog (CHANGELOG.md, or the file that is named), no devkit.conf and no git,
with one strict rule (lib/changelog-headings.sh): a heading with nothing after its bracket, such as '## \[Unreleased\]', is passed
over; any other heading that opens with '## \[' must read '## \[x.y.z\] - YYYY-MM-DD' or it is named and the command ends with 1,
so that no older release stands in for a newest one that is written wrongly. The text output is one line, 'version date', for
--latest, and one line for each release for --releases. A changelog without a release heading is exit 1, a file that is not
there is exit 2.

A pod is frozen: the podspec stays at the last version published to the trunk, FROZEN\_POD\_VERSION of
devkit.conf, whatever the release version is. A repository without a pod says so with
COCOAPODS="none" in devkit.conf, and no podspec is read. Setting FROZEN\_POD\_VERSION or PODSPEC beside
it, a \*.podspec or \*.podspec.json in the repository root (a hidden one too; a subfolder is not
searched), and any other value of COCOAPODS are exit 2. Without that line a pod is expected, and a missing
FROZEN\_POD\_VERSION or podspec is exit 2.

The release is also compared with the one before it. That release comes from the tags: it is the
highest release tag (three groups of digits) below the version that the commit reaches, and the
heading right below the newest one in the changelog has to name it. A heading of another form, one
that is not lower than the version, one that skips a reachable release tag, and a changelog with
no heading below although a release tag is reachable are each a problem. The release must raise
the major version when the baseline lost or changed a line since the tag of that release
(devkit check-api --since), or when its notes have a heading of breaking changes, where a
change of behaviour is declared because no script can see one: a heading of any level, or a line
that opens with bold text, whose first word is "breaking", in any letter case, with blanks,
punctuation or an emoji in front of it. A heading that says there are none ("No breaking
changes") does not count. Only headings written with # are seen. Lines that were only added pass
with a reminder to review them, which is also a warning annotation under GitHub Actions, in the
log of the run. The first release has none before it and is not compared, and neither is a
release that holds no baseline; the script says so. A clone with no tags and a changelog with a
single release heading is read as the first release; a heading below the newest that looks like
a release but is not of a form read here ('## Version 1.0.0', '### \[1.0.0\]') is a problem. A
tag that is not in the repository, or a comparison that cannot run, is exit 2, never a pass, and
so is a CHANGELOG.md that is not there. Run devkit check-api first: the baseline is the
interface of the library only while that check passes. The tag of the release before it must
also be an ancestor of the commit being released: a tag on a side branch is a problem. When the
newest heading is for the version, a shallow clone, which cannot say which release is below the
version, is exit 2. A version has no group of ten digits or more: the groups are compared as
integers. The reminder for added lines names an added case of a public enum, a protocol
requirement without a default implementation and an overload that makes an existing call
ambiguous as breaking; it cannot see which of them an added line is.

--self-test builds a scratch repository for each decision and runs a copy of this script in it,
with the real check-api --since, a python3 that is missing or fails, and a digester
that finds a break or cannot run. It needs git and python3, and no compiler. With a case name only that case runs, with the
same line and status as in the full run; a name that no case has, or that two cases have, is status 2.

Where Scripts/check-api-digester.sh exists, a release that keeps its major version is also
compared with the previous one by swift-api-digester, which classifies what lines cannot, such as
a protocol requirement added without a default: a break it reports needs a new major version too.
The script is called with the previous version. It ends with status 0 for no break; with status 1
for a break, and then prints a line of the form 'N breaking change(s) detected in \<module\>' (behind
the name of the script or not) and what broke, which is printed here; any other status, or
status 1 without that line, is a comparison that could not be made and is exit 2.
In a repository without that script this does nothing.

When the repository has a SECURITY.md, its table of supported versions must cover the release: a row
'\| 1.2.x \| yes \|' for the major and the minor of the version (also 1.2.\*, 1.x and 1.\*, in any letter case).
No covering row, or one that says no, is a problem; a file with no row that has a version and a yes or
no is exit 2, because the table cannot be read. A repository without SECURITY.md is not asked.

A changelog that uses link references ('\[1.1.0\]: url') has to say the release in them: a '\[\<version\>\]:' line,
and an '\[Unreleased\]:' line, when there is one, that compares from the version ('.../compare/\<version\>...HEAD').
A '## \[Unreleased\]' heading with no such line is a problem too. A changelog without link lines is not asked for any.

Settings: FROZEN\_POD\_VERSION and MODULE (or PODSPEC, relative to the repository root) for a repository with a
pod; COCOAPODS="none" for one without. --notes reads no devkit.conf.

Output is the verdict on standard output and each problem on standard error. Under GitHub Actions the added
public lines are also a warning annotation. Needs git and python3.

Example:

```text
devkit check-release 1.2.0
```

Exit codes: 0 ready, 1 not ready, 2 wrong usage or the comparison could not run.

### check-tag

Checks a release tag before a release is drafted: the commit under test is a state that main has been at, and the tag
on origin still points at it.

```text
devkit check-tag --on-main <tag> --commit <rev> [--main <ref>]        history only, no network
devkit check-tag --unmoved <tag> --commit <rev> [--remote <name>]     asks the remote
devkit check-tag <tag> --commit <rev> [--main <ref>] [--remote <name>]   both, the first one first
```

--commit has no default. With HEAD as the default, a call from a checkout of main would always pass: the commit that was
tested is named by the caller, which takes it from the tag that started the run. --main is origin/main and --remote is
origin unless they are given.

--on-main reads the first-parent line of main: a commit that main has been at. A commit inside a merged branch is an
ancestor of main too, but main was never at it, and a release must not be cut there. The message tells the two cases
apart: "inside a merged branch, main was never at it" and "not on main at all". It needs the whole history, so a shallow
clone is exit 2. It reads no devkit.conf: that file is shell code, and the tag may be on a commit nobody reviewed.

--unmoved asks the remote for the tag and its peeled line (the commit of an annotated tag, which wins over the tag
object). The tag gone, or pointing at another commit, is exit 1. A remote that cannot be asked is exit 2, never a pass.

Exit codes: 0 the check holds; 1 it does not (the finding is on standard error); 2 a check could not be made (git failed,
a shallow clone, a missing commit, tag or ref) or the usage is wrong. With --json the result is
{"check": "on-main", "tag", "commit", "main"} or {"check": "unmoved", "tag", "tested", "now"}; for both checks it is the
result of the last one.

### check-wrappers

Proves that the scripts of a library which forward to DMDevKit forward faithfully. It needs no network
and no DMDevKit: `swift` is a shim that records how it was called, and `xcrun` and `curl` are
shims that fail, so a script that does its own work instead of forwarding cannot reach the
simulator or the network.

```text
devkit check-wrappers [<folder with the wrappers>]
```

The folder is Scripts/ of the repository unless one is given. The wrappers are the files that
WRAPPERS lists in devkit.conf, such as WRAPPERS=(lint.sh prepare-simulator.sh): file names relative
to the folder, each the name of a devkit command and then ".sh". The list is the contract; a
library that sets none gets status 2, so that a pass always means that named files were checked.
Each wrapper, copied into a scratch repository that has a Tools/ folder, is checked for these:

1. The shim is called once, as `run --quiet --package-path Tools devkit <command> <arguments>`,
   from the root of the repository, even when the script is started in another directory. The
   arguments reach it as they were given: plain, with a space, with a newline, empty, a star, a
   dash, with quotes.
2. Started with no argument and from its own folder, it passes none, and finds the root.
3. The status of the shim is the status of the script: 0, 1, 2 and 130.
4. Standard output and standard error are the shim's, byte for byte, with nothing added, whatever
   the status. The script that prints a simulator's UDID depends on this.
5. The script ends in an exec: the process that was started is the process of the shim, so a
   signal sent to the script reaches devkit.
6. DEVELOPER\_DIR, the Xcode a job selects, reaches swift as the caller had it: set to a value, and
   not set at all. A wrapper that unsets it, or sets a default of its own, fails.
7. Standard input reaches swift byte for byte, bytes that are not text included. A wrapper that
   reads it from /dev/null fails.
8. The first line is exactly #!/bin/bash. A text check on purpose: on macOS /bin/sh is bash in POSIX
   mode and runs a wrapper that finds its own folder with a variable only bash has, which dash does
   not, so running the wrapper alone would pass a #!/bin/sh wrapper that breaks on a Linux runner.
   \#!/usr/bin/env bash is
   refused too: a wrapper must not depend on the bash that the PATH of the caller finds.
9. No line of the wrapper that is not a comment ends with `exit N` for an N other than 0, 1 or 2: the contract of
   devkit has no other status, and the 70 that the wrappers used for a cd that failed is 2 now.

All of it is checked in a scratch repository whose path holds a space, so that a wrapper which
does not quote the root it changes to, or the path of its own folder, fails.

A \*.sh file of the folder that is not listed fails when a line that is not a comment runs devkit: the word
devkit, blanks, and the name of one of its commands, such as `devkit lint`. The message names the file.
A line that only spells those words, an echo for instance, is taken for a run: list the script, or reword it.

Output is one line for each wrapper that holds and a last line with their number; each fault is on standard
error. Only .sh wrappers are checked.

Example:

```text
devkit check-wrappers
```

Exit codes: 0 all hold, 1 one does not, 2 wrong usage, a setting that is missing or wrong, or a
wrapper missing from the folder.

### check-lint-tool

Proves four behaviours of Scripts/swiftlint-tool.sh that no ordinary lint run shows, because
they fail only when two runs overlap. It needs no network and no SwiftLint: the pinned archive
is replaced by a small fake one, and `unzip` and `curl` are shims. The checksum of that fake archive
is given to the helper by redefining `swiftlint_checksum` here, in this script's own shell, for the
fake version 9.9.9 only: the helper has no setting, variable or entry that a caller could use for it.

```text
devkit check-lint-tool
```

1. While a run unpacks the tool, the file at the tool path stays whole, and the new tool takes
   its place by a rename: a process that is executing the old one keeps its file, and the path
   is never without a tool.
2. Two first-time runs at once both fetch the tool and succeed.
3. An archive with a wrong checksum is removed and never reaches the unpack.
4. A download or an unpack that fails returns its own status and leaves no part file and no
   unpack folder behind.

Output is one `ok` line for each behaviour and a last line.

Example:

```text
devkit check-lint-tool
```

Exit codes: 0 all four hold, 1 one does not, 2 a program that the check needs is missing.

### check-lint-contract

Proves that the lint rules of this repository fire. SwiftLint reports nothing for a rule that
never matches, so a rule that stopped matching (a mistyped regular expression, a changed include
pattern, a default that exempts a call) looks the same as a clean tree.

```text
devkit check-lint-contract
```

Each file of Fixtures/Lint is a text file of Swift lines. The script copies the fixtures into a
scratch copy of the package layout, lints them with the SwiftLint pinned in .swiftlint.yml and
with the .swiftlint.yml of the repository, unchanged, and compares, line by line, the
diagnostics of the rules in RULES with the ones the fixture expects. A line that must give a
diagnostic ends with `// expect: <rule>`, with the rule repeated once for each diagnostic. A
line without that comment must give none of the rules. Diagnostics of other rules are not part
of the contract and are ignored. Nothing is written into the tracked files: the pinned tool is
unpacked into .build/tools, and the fixtures are linted in a scratch folder that is removed at
the end.

Where a fixture is linted depends on where it lies in Fixtures/Lint. A file directly in that
folder is linted as a file of SOURCE\_DIR, so a repository whose fixtures are all in one flat
folder works as it did before subfolders were read, without a change. A file in a subfolder is
linted in the same subfolder of SOURCE\_DIR, so that a rule meant for one folder, such as Domain,
is proved there, and a fixture in the root proves that the rule does not reach the root. A file
under Outside is linted at the same path counted from the root of the scratch copy, outside the
library, where the rules that have an include do not apply. Such a fixture expects nothing, and a
diagnostic in it fails the check. That is how a rule that is too wide is caught, one that reaches
a fixture package or a second module. A rule without an include, such as force\_unwrapping,
applies there too, so an Outside fixture holds none of what it reports. The first folder of an
Outside path must be one that .swiftlint.yml includes, or SwiftLint does not lint the file.

Settings: SOURCE\_DIR and RULES of devkit.conf; FIXTURE\_DIR is Fixtures/Lint unless it is set.

Output is one line with the numbers of rules, expected lines and fixtures; each line that differs is on standard
error. Needs python3, and what devkit lint needs.

Example:

```text
devkit check-lint-contract
```

Exit codes: 0 every rule fires where expected and nowhere else, 1 a line differs, 2 the check
could not be made. The fetch of SwiftLint ends 2 when it fails, and the script ends with that status; a tool
that fails by itself with any other status, such as python3, is reported by devkit as 2 with the kind internal.

### lint

Lints the repository with the SwiftLint version pinned in .swiftlint.yml.

```text
devkit lint                         lint; a warning fails the run
devkit lint --analyze <build log>   also run the analyzer rules, which need the
                                    compiler invocations of an xcodebuild log, from
                                    a build whose DerivedData is still on disk
```

The tool is fetched once into .build/tools and checked against the pinned checksum
before it is unpacked. Nothing is installed or upgraded on the machine.

Output is one summary line; the violations are on standard error. Needs curl (for the first fetch of a
version), unzip and shasum.

Example:

```text
devkit lint
```

Exit codes: 0 no violation; 1 a violation, which SwiftLint reports with its status 2; 2 anything else: wrong usage, a
version that is not in the checksum table of DMDevKit, an included folder that does not exist, no file linted or
analyzed, a download or an unpack that fails, or SwiftLint itself failing (status 1 for a path or a log it cannot use,
134 when it aborts on a configuration it cannot read). The kind of the error is environment for the last three.

### swiftlint-fetch

Fetches the SwiftLint of one version into .build/tools of the repository and prints the path of the tool.

```text
devkit swiftlint-fetch <version>      such as 0.65.1
```

Needs curl (for the first fetch of a version), unzip and shasum.

Example:

```text
devkit swiftlint-fetch 0.65.1
```

The archive is checked against the checksum table of DMDevKit before it is unpacked. A version that is not
in the table is status 2. Exit codes: 0 the tool is there, 2 wrong usage, a version without a checksum, or a
download or an unpack that fails (the kind of the error is environment for the last two).

### ci-changes

Tells a CI workflow which jobs a change needs, so that a change of documents only does not use the
runners of the jobs that build and test the code.

```text
devkit ci-changes [--json] [--skip-proved <workflow>] <event> <base> <ref>
devkit ci-changes [--json] --classify <event> <ref> < <changed paths, one per line>
devkit ci-changes --check-workflow [<file>]
devkit ci-changes --check-retry-caller <file>
devkit ci-changes --check-pins <file>
devkit ci-changes --self-test [<case name>]
```

It prints two lines, `light=run|skip` and `heavy=run|skip`, in the form that $GITHUB\_OUTPUT takes:
the light jobs of a workflow read the sources and the documents, the heavy ones build and test.
--json, which must come first, prints one object instead, on one line:

```text
{"schema":1,"command":"ci-changes","event":..,"ref":..,"reason":..,
 "paths":[{"path":..,"class":"inert|document|code"}],"groups":{"light":..,"heavy":..},
 "jobs":[{"name":..,"group":"light|heavy","decision":"run|skip"}]}
```

reason is null when the paths decided, and else says why every job runs: "event-not-filtered",
"base-unusable", "diff-failed" or "no-paths", with no path listed. A path is the line that was
decided on: git puts a name with a quote, a backslash or a control character in its own quotes. jobs
are those that CI\_LIGHT\_JOBS and CI\_HEAVY\_JOBS name. Under devkit --json (the variable DEVKIT\_RESULT
names a file) the two lines are printed as always and the object is written to that file, as the
result of the command.

A path is inert when no job reads it (.coderabbit.yaml); code when git quotes it, or when a directory
of code holds it (Sources, Tests, Examples, Fixtures, Tools, Scripts, .github, in any case of the
letters), whatever its name; a document when it is a Markdown file, the LICENSE or a file under
Documentation, DocumentationAndBluePrints or .agents; and code otherwise: a path that no rule lists
runs every job. A change of inert files alone skips both groups, a change of documents and inert files
skips the heavy group, and any code runs both.

devkit.conf, which is optional, can add paths to two classes: CI\_DOCUMENT\_PATHS and CI\_INERT\_PATHS,
arrays of patterns as case reads them (\* also matches /), each in quotes. They apply to a path that
would be code by default and that no directory of code holds; a path that both lists match is a
document. So a pattern never takes a source file, or a default document, out of the jobs that read it.

A pull request and a push to refs/heads/main are filtered: the paths are those that differ between
\<base\>, the commit the pull request is based on or the one main was at before the push, and HEAD.
--classify decides for the paths on standard input instead. Any other event runs every job: a push of
another branch or of a tag (a workflow that another one calls sees the event of its caller), schedule,
workflow\_dispatch. So does a list with no path, a base that is not the full name of a commit of this
clone (a new branch, a forced push whose old tip is not fetched) and a diff that fails. A decision from
a diff writes the paths it decided on, or a warning for a fallback, to standard error. A log can show
what is printed, and the runner reads ##\[ there as a command: the listed paths have a blank in it, and
the object of --json spells the bracket as an escape, which leaves the value as it was.

--skip-proved \<workflow\> (only for a push to refs/heads/main, after the decision of the paths) lets that push skip a group
that the pull request it merges has already proved: the merge commit has two parents, the first is \<base\>, its tree is the
tree of the second parent H (the head of the pull request), no commit of main that H lacks would change that tree if merged
with H (the walk stops at the first commit that H holds, and gives up after 50 merges), and the newest finished run of
\<workflow\> for the event pull\_request with H as its head, made in this repository and not in a fork, has every job of the
group succeeded in its latest attempt (a matrix job is named `<job> (<cell>)`). Each group is proved alone, and the proof
only lowers run to skip: any doubt, a failed call of the API included, leaves the answer as the paths gave it. The run of the
pull request names its base in a step of the job `changes`, `- name: "Base branch: ${{ github.base_ref }}"` with
`run: "true"`, which the proof reads from the jobs of that run: only exactly one such step that says `Base branch: main`
proves, so a pull request that was opened against another branch and moved to main later proves nothing. The job needs
`permissions: contents: read, actions: read` and `GH_TOKEN: ${{ github.token }}`. It does not see a main that was forced
back to an older commit. The pull request that adopts the option can already be proved, because its run takes the workflow
of the merge; a pull request whose last run is older than the adoption has no such step in it and proves nothing. With --json the object gets one more key, `"proof":{"run":<id|null>,"light":"<code>","heavy":"<code>"}`, where a
code is `proved`, `not-needed` (the paths skipped it), `not-applicable` (not a push to main) or `unproved-<kind>`. The log
and, when the runner names one, the page of the step summary say for each group why it was skipped or runs. A job that a push
to main skips also skips its steps that run only on main (saving the tools cache, for example): a repository that adopts the
option lists such steps and decides what happens to them. Without the option nothing changes.

--check-workflow proves that a workflow (default: .github/workflows/ci.yml of the repository) asks
the answer in every job. CI\_LIGHT\_JOBS and CI\_HEAVY\_JOBS of devkit.conf name the jobs of the two
groups. Every job but `changes` is in exactly one of them and carries these two lines:

```text
needs: changes
if: ${{ !cancelled() && needs.changes.outputs.<group> != 'skip' }}
```

and `changes`, which is in neither, hands on under its `outputs:` both answers of one step, whose id
is the one those outputs name. Lines are compared whole and at their indent, two spaces for the key of
a job, so a comment, the condition of a step or another shape of the same YAML does not pass. A line
under `jobs:` at two spaces that is not a plain key, or at column 0 that is not a plain top-level key,
is a fault, because the check could not see the jobs behind it. The line `outputs:` alone may end in
blanks or a comment, and `...`, which ends the document, ends the jobs.
It also proves that the workflow has one key `concurrency:`, at the top, whose group holds
`github.event_name == 'pull_request' && github.ref || github.run_id` (a run that is no pull request has a group of its own,
because GitHub keeps one pending run for each group and drops the others) and whose `cancel-in-progress` is the test of a
pull request. A workflow that runs `--skip-proved` must also give the job `changes` the two rights, the token, the step
that names the base, as above, and a checkout with `fetch-depth: 0` (a shallow clone proves nothing, and nothing would show it).
It then reads the other workflows of the same folder too: every job that calls this one with `uses: ./.github/workflows/`
gives `contents: read` and `actions: read`, on the job or, when the job has no `permissions:`, at the top of its file,
because a called workflow cannot hold more rights than its caller.

--check-retry-caller proves that a workflow which calls ci-retry.yml of DMDevKit holds only what the call needs. It is a list
of what is allowed, as the rules in lib/ci-retry-caller.awk say, and every other line is a fault: a caller has the top-level
keys name, on, permissions and jobs in block form; the triggers are workflow\_run (of the type completed) and pull\_request with
a paths filter; the permissions are exactly `actions: write` and `checks: read`; a job has only name, if, uses and with, and
only calls ci-retry.yml pinned to 40 hexadecimal characters, with only the inputs of that workflow; no steps, no run, no
secrets, no permissions of a job, no flow mapping, no quoted key. A job with `dry-run: false` has an `if:` that starts with
`github.event_name == 'workflow_run' &&` and has no `||`, and no run-id. Exit 0 it holds, 1 a fault, 2 the file cannot be read.

--self-test proves these decisions in repositories that it makes, one `ok:` or `FAIL:` line for each
case. It reads no devkit.conf of the repository, and runs wherever run.sh does. A case name runs that case
alone with the same line and status as in the full run; a name that no case has, or that two cases have, is status 2.

--classify reads the paths from standard input: set pipefail when a command pipes them in, because a list that
was cut short looks like a whole one. The errexit of the shell sees a command of devkit.conf that fails, but not
a failing substitution behind export, readonly or local (assign first, then export), nor a failing \[\[ \]\] or
(( )) in the bash of macOS (3.2); a file that sets its own EXIT trap replaces the one that reports the failure.
Keep devkit.conf to plain assignments.

The object of --json has its own "schema": 1. Before 0.8.0 `devkit ci-changes --json` printed it alone; now
--json is an option of devkit and the object is the `result` of the envelope. `run.sh ci-changes --json ...`
and `devkit ci-changes -- --json ...` hand --json to this script and print the object alone.

Needs no Swift: Bash, git and the usual tools of the system; the object of --json also needs iconv.

Example:

```text
printf 'README.md\n' | devkit ci-changes --classify pull_request refs/pull/1/merge
printf 'README.md\n' | devkit --json ci-changes --classify pull_request refs/pull/1/merge
```

In a workflow job, with a checkout of the repository that holds the base commit, and DMDEVKIT set to the folder of
the checkout of DMDevKit:

```text
"$DMDEVKIT/Sources/devkit/Resources/run.sh" ci-changes "$EVENT" "$BASE" "$REF" >> "$GITHUB_OUTPUT"
```

Exit codes: 0 decided, whatever the answer, the workflow holds or every case passed; 1 the workflow
has a fault or a case failed; 2 wrong usage, a devkit.conf that is refused or has a command that
fails, a check or a self-test that cannot be made, text for --json that is not valid UTF-8 (nothing is
printed), or run outside devkit.

### check-installation

Proves that what a consumer of the package gets is what the repository promises: no dependency, plugin, downloaded binary,
unsafe flag or environment read that nobody approved, and a README manifest that resolves and builds from a tagged copy.

```text
devkit check-installation
devkit check-installation --self-test [<case name>]
```

Every manifest file is read (Package.swift and Package@swift-\*.swift). The README has one Swift block with `Package(` that
asks for this package with url: and from:, at the URL of INSTALL\_URL and the version of the newest release heading of
CHANGELOG.md, and declares platforms no lower than the package's. That manifest, pointed at a tagged copy of the tracked
sources, is built for the host when the package declares macOS, else for the iOS simulator at the package's floor, with
caches of its own, and resolves this package and the approved runtime dependencies only.

The settings of devkit.conf:

```text
MODULE                 the module the consumer imports
INSTALL_URL            the URL that a consumer's manifest names, as the README writes it
INSTALL_DEPENDENCIES   "identity|url|lower|upper|role" for each approved dependency; role runtime or test
```

--self-test runs the decisions on texts it carries, without a compiler or the network, or the one case of that name.

Needs git, python3, swift and, for a simulator build, xcrun.

Example:

```text
devkit check-installation
```

Exit codes: 0 every check holds; 1 a finding; 2 the check could not be made: wrong usage, a setting or a tool is missing,
something could not be read or run, or run outside devkit.

### check-snippets

Builds every Swift code block of the documents and of the doc comments, and fails when one does not compile cleanly.

```text
devkit check-snippets
```

Read: the tracked Markdown files of the repository and the /// comments of the tracked files under Sources/. A block is
fenced \`\`\`swift on a line of its own; a Swift fence written another way, or in another kind of comment, is a finding.

The settings of devkit.conf:

```text
MODULE               the product of the package that every block can use
SNIPPET_SWIFT_MODES  the Swift language modes every block that is no manifest is built in, from 5 and 6; default (6)
```

A block with `Package(` is a manifest and is evaluated; a block with `import UIKit` or `import SwiftUI` is built for iOS;
every other block is the main file of a command-line tool. The platforms are those of the package: a package with no
macOS platform has every block built for iOS.

Needs git, python3, swift and, for iOS blocks, xcodebuild.

Example:

```text
devkit check-snippets
```

Exit codes: 0 every block builds without a warning; 1 a block or a fence is wrong; 2 the check could not be made: wrong
usage, no block at all, settings that are wrong, a build that could not run or whose log proves nothing, or run outside
devkit.

### check-cli-docs

Checks that the "command line" section of README.md lists every command that the repository runs,
each with a copy-paste example.

```text
devkit check-cli-docs [--expect <name>...]
devkit check-cli-docs --self-test [<case name>]   prove the findings in repositories that it makes, or the one case of that
                                           exact name
```

The section stands between the lines `<!-- cli:begin -->` and `<!-- cli:end -->`. Each command has
one entry there, a \<details\> element with:

````text
- a ```sh block of one line, the example; or of two lines, where the second is the first with
  --json added once, followed by a ```json block: what that line prints, one value whose
  "command" is the name of the command.
````

An entry is for the word after `devkit`, or for \<name\> of `Scripts/<name>.sh`, in its first line.

The commands that need an entry are the ones that WRAPPERS of devkit.conf lists, which DMDevKit
documents. --expect names them instead, for a repository that documents them itself: each then has
a level-3 heading with its name, `### <name>`, in Documentation/CLI.md.

A library with a command line tool of its own sets CLI\_CATALOG, the words of the command that prints
its catalog, a JSON object with tool.name and a list commands, not empty, of objects with a name:

```text
CLI_CATALOG=(swift run --quiet --package-path Tools <tool> --help --json)
```

Each of those commands needs an entry, for the words `<tool> <name>`, and a heading `### <tool> <name>`
in Documentation/CLI.md. A line `<!-- cli:run -->` in such an entry makes the check run its second
line from the repository root, split into words without a shell, and compare what it prints with the
json block, all but tool.version. The line must start with the words of CLI\_CATALOG without --help
and --json. No marked line runs when one mark may not run, or while a comment of README.md is left open.
The catalog command and each marked line have 600 seconds. devkit.conf is shell code and these are
commands that run with the rights of the caller: run the check only on changes that you would run
as code, in a job with no secrets.

A finding is: a command with no entry, an entry for another command, a second entry, an entry of
another shape, an sh example in the section (inside an entry too) or in that reference that names a
command that does not exist, a missing heading, a section that does not link its references (that of
DMDevKit on its main branch, and Documentation/CLI.md where the repository has headings there), a
line that looks like the mark and is not exactly it inside an entry, and a marked line that prints
something else or no JSON, cannot be started, does not end in time or is ended by a signal (its exit
status is not judged otherwise). A command inside a quoted text is not read, and in the first block of
an entry a script path behind a command is its argument. The files are read as plain lines, without
parsing Markdown (Documentation/CLI.md of DMDevKit names the limits): outside code blocks a comment
that does not end on its line is a finding, and a link inside one that does is not counted.

The check reads README.md and the local reference as plain lines and does not parse Markdown, so it can differ
from GitHub: a line that GitHub shows as indented code, or keeps inside HTML such as \<pre\>, is read like any
other, headings and entries too; a code fence counts at any indent, and one behind the marker of a list or of a
quote is not seen; code that goes over lines is paired from one blank line to the next with code blocks left out,
so it can reach past the start of a code block or of an HTML block.

A library links the reference of DMDevKit on its main branch, and Documentation/CLI.md where it has a tool of its
own, which then needs a heading `### <tool> <name>` for each local command. With --expect the section links
Documentation/CLI.md. In CI, give the job no secrets and a token that can only read.

Output is one line with the number of commands; each finding is on standard error.

Example:

```text
devkit check-cli-docs
```

Needs python3. Exit codes: 0 all documented; 1 each finding is named on standard error; 2 wrong
usage, a devkit.conf that is refused or has a command that fails, no README.md or no markers, no
WRAPPERS (without --expect) or a wrong entry of it, a catalog command that fails, does not end or
prints no catalog, a file that cannot be read, no python3 that runs, or run outside devkit. --expect
runs no catalog command and no line of the README.

--self-test never reads the repository: one `ok:` or `FAIL:` line for each case, then the count. A case name runs that case
alone with the same line and status as in the full run; a name that no case has, or that two cases have, is status 2.
Exit codes: 0 all passed; 1 a case failed; 2 the self-test could not run to its end.

### check-warnings

Fails when a build log holds a warning that points into this repository's own files.

```text
devkit check-warnings <xcodebuild log> [--expect-compiled <pathspec>]...
```

The build setting that turns warnings into errors cannot be used for a package: Xcode builds the
dependencies with warnings suppressed, and the compiler refuses the two flags together. So the
log of the build is checked instead. A warning inside a dependency's checkout (.build/) is not
this repository's to fix and does not count. A warning is a line that starts, after any blanks,
with the path of a file of the repository, as xcodebuild prints it, as SwiftPM prints it (the
real path) or with the link that macOS keeps for /tmp and /var, and goes on with line, column
and `warning:`. A note that quotes a warning, and a warning that has other text before the
path, do not count.

No warning means something only if the build compiled. A log that never names the repository is
the wrong log, and a log that shows no Swift file of the repository compiled (a second run on a
built tree) proves nothing: both are exit 2. A file is compiled when a line that starts with
SwiftCompile, or a compiler invocation with -primary-file, names it outside .build/. The
root of the repository starts its own path: a copy of it inside another folder is another tree. The
manifest (Package.swift, Package@swift-\*.swift) is compiled by every SwiftPM build and does not
count: the log of a Swift Build backend that names no source file is "compiled nothing", exit 2.

--expect-compiled \<pathspec\> (repeatable) lists the tracked files that match with git ls-files,
and every one of them must be named by a line that starts with SwiftCompile: a scheme that lost a
target would build, and have no warning in it, and pass. A pathspec that matches no tracked
file is exit 2, so that a typo cannot pass. The tracked files are those of the checkout's own repository: the Git
variables of the caller (GIT\_DIR, GIT\_INDEX\_FILE and the rest) are cleared before git is asked.

Standard output has each warning as file:line:column: warning: message, with the file relative to
the repository, or one line when there is none. Under devkit --json the result is

```text
{"warnings":[{"file":..,"line":..,"column":..,"message":..}],"compiled":<count of files>,"missing":[..]}
```

Under --json the result names the kind of a failure: usage, or environment for a log that proves nothing.

Needs no Swift: Bash, git and the usual tools of the system.

Example:

```text
devkit check-warnings build.log
```

Exit codes: 0 no warning in the files of the repository, and every expected file compiled;
1 a warning, or an expected file that the log does not show compiled; 2 wrong usage, no such
log, a log that is not a build of this repository or that compiled nothing, or run outside
devkit.

<!-- devkit:commands:end -->
