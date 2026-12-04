#!/bin/bash
#
# Checks that every test method of some test files ran, and passed, in a result bundle.
#
#   devkit count-tests [--label <text>] <xcresult> <glob>...
#
# The expected number is the test methods in the files that the globs name (git pathspecs, relative
# to the repository, among the files git tracks). The pattern allows attributes, also with
# arguments such as @available(iOS 18, *), the modifiers public, open, internal, final, override and
# nonisolated before func, and a test that returns nothing. The summary of the bundle comes from
# xcresulttool and must hold exactly that many tests, all passed, none failed, none skipped: a run
# that lost a test class, or has a test that skips itself, passes the build and the coverage floor
# too. Nothing is expected to skip by design here: a job whose tests may skip on some device keeps
# its own reader, which names the tests that may.
#
# A test that meets its XCTExpectFailure is an expected failure to xcresulttool, not a pass. It counts
# as passed here, and the output names how many there were. A test whose expectation is not met is a
# failed test.
#
# --label names the count in every message, such as the platform of the run.
#
# Output is one line with the number of tests; a disagreement is named on standard error.
#
# Needs git, python3 and xcrun.
#
# Example:
#
#   devkit count-tests --label iOS tests.xcresult 'Tests/*.swift'
#
# Exit codes: 0 every test ran and passed, 1 the counts disagree (or there is no test method), 2 the
# check could not be made: wrong usage, a search or xcresulttool that failed, a summary that cannot
# be read. A search that fails is never an expected count of 0.

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts (git, python3):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_WORK:-}" ]; then
    echo "count-tests: run it as 'devkit count-tests'" >&2
    exit 2
fi
ROOT="$DEVKIT_REPO_ROOT"

LABEL="count-tests"
if [ "${1:-}" = "--label" ]; then
    if [ "$#" -lt 2 ]; then
        echo "usage: devkit count-tests [--label <text>] <xcresult> <glob>..." >&2
        exit 2
    fi
    LABEL="$2"
    shift 2
fi
if [ "$#" -lt 2 ]; then
    echo "usage: devkit count-tests [--label <text>] <xcresult> <glob>..." >&2
    exit 2
fi
BUNDLE="$1"
shift

ERRORS="$(mktemp "${TMPDIR:-/tmp}/count-tests.XXXXXX")"
trap 'rm -f "$ERRORS"' EXIT

# A glob that names no tracked file is a folder that was renamed or a mistake, not a count of 0 among the others.
for GLOB in "$@"; do
    if ! TRACKED="$(git -C "$ROOT" ls-files -- "$GLOB" 2> "$ERRORS")"; then
        echo "$LABEL: the files of $GLOB could not be listed: $(tr '\n' ' ' < "$ERRORS")" >&2
        exit 2
    fi
    if [ -z "$TRACKED" ]; then
        echo "$LABEL: no tracked file matches $GLOB" >&2
        exit 2
    fi
done

PATTERN='^[[:space:]]*((@[[:alnum:]_]+(\([^)]*\))?|public|open|internal|final|override|nonisolated)[[:space:]]+)*func[[:space:]]+test[[:alnum:]_]*[[:space:]]*\(\)[[:space:]]*(async[[:space:]]*)?(throws[[:space:]]*)?(\{.*|//.*)?$'
SEARCH_STATUS=0
COUNTS="$(git -C "$ROOT" grep -hcE "$PATTERN" -- "$@" 2> "$ERRORS")" || SEARCH_STATUS=$?
# Status 1 is a search that found no test method, which is a count of 0. Anything above is a search that failed.
if [ "$SEARCH_STATUS" -gt 1 ]; then
    echo "$LABEL: the test methods could not be counted: $(tr '\n' ' ' < "$ERRORS")" >&2
    exit 2
fi
# A search that succeeded and still said something skipped a file it could not read: that test class is not counted.
if [ -s "$ERRORS" ]; then
    echo "$LABEL: the test methods could not be counted: $(tr '\n' ' ' < "$ERRORS")" >&2
    exit 2
fi
EXPECTED="$(printf '%s\n' "$COUNTS" | awk '{ total += $1 } END { print total + 0 }')"

if ! SUMMARY="$(xcrun xcresulttool get test-results summary --path "$BUNDLE" 2> "$ERRORS")"; then
    echo "$LABEL: xcresulttool could not read $BUNDLE: $(tr '\n' ' ' < "$ERRORS")" >&2
    exit 2
fi

# The single quotes hand the Python program to python3 unexpanded. skipcq: SH-2016
# shellcheck disable=SC2016
python3 -c '
import json
import os
import sys

expected, label = int(sys.argv[1]), sys.argv[2]
try:
    summary = json.loads(sys.stdin.read())
except Exception as error:
    print(f"{label}: the summary of the bundle is not JSON: {error!r}", file=sys.stderr)
    sys.exit(2)
keys = ("totalTestCount", "passedTests", "failedTests", "skippedTests")
actual = {key: summary.get(key) if isinstance(summary, dict) else None for key in keys}
# Whole numbers only: a missing key, a string or a boolean is a summary of another shape, which is no measurement.
if any(type(value) is not int for value in actual.values()):
    print(f"{label}: the summary of the bundle does not hold four whole numbers {keys}, got {actual}", file=sys.stderr)
    sys.exit(2)
# A test that uses XCTExpectFailure and meets its expectation is counted by xcresulttool as an expected failure, not as a
# pass; it did what it said, so it counts as passed here. An expectation that is not met is already a failed test. The key
# is missing from the summary of an older xcresulttool, which is no expected failure.
expected_failures = summary.get("expectedFailures", 0)
if type(expected_failures) is not int:
    print(f"{label}: the summary of the bundle holds expectedFailures that is no whole number: {expected_failures!r}", file=sys.stderr)
    sys.exit(2)
if expected_failures:
    actual["expectedFailures"] = expected_failures
# Under devkit --json the figures are the result, on a pass and on a mismatch alike.
result_path = os.environ.get("DEVKIT_RESULT")
if result_path:
    figures = {"label": label, "expected": expected, "total": actual["totalTestCount"], "passed": actual["passedTests"],
               "failed": actual["failedTests"], "skipped": actual["skippedTests"], "expectedFailures": expected_failures}
    with open(result_path, "w", encoding="utf-8") as handle:
        handle.write(json.dumps(figures, separators=(",", ":")) + "\n")
if not (expected > 0 and actual["totalTestCount"] == expected and actual["passedTests"] + expected_failures == expected
        and actual["failedTests"] == 0 and actual["skippedTests"] == 0):
    print(f"{label}: Expected {expected} tests to run and pass, got {actual}", file=sys.stderr)
    sys.exit(1)
tail = f" ({expected_failures} of them as expected failures)" if expected_failures else ""
print(f"{label}: all {expected} tests ran and passed{tail}.")
' "$EXPECTED" "$LABEL" <<< "$SUMMARY"
