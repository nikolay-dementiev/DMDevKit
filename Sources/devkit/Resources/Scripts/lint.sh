#!/bin/bash
#
# Lints the repository with the SwiftLint version pinned in .swiftlint.yml.
#
#   devkit lint                         lint; a warning fails the run
#   devkit lint --analyze <build log>   also run the analyzer rules, which need the
#                                       compiler invocations of an xcodebuild log, from
#                                       a build whose DerivedData is still on disk
#
# The tool is fetched once into .build/tools and checked against the pinned checksum
# before it is unpacked. Nothing is installed or upgraded on the machine.
#
# Output is one summary line; the violations are on standard error. Needs curl (for the first fetch of a
# version), unzip and shasum.
#
# Example:
#
#   devkit lint
#
# Exit codes: 0 no violation; 1 a violation, which SwiftLint reports with its status 2; 2 anything else: wrong usage, a
# version that is not in the checksum table of DMDevKit, an included folder that does not exist, no file linted or
# analyzed, a download or an unpack that fails, or SwiftLint itself failing (status 1 for a path or a log it cannot use,
# 134 when it aborts on a configuration it cannot read). The kind of the error is environment for the last three.

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts (shasum, cut, unzip, mv):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ]; then
    echo "lint: run it as 'devkit lint'" >&2
    exit 2
fi

# A mistyped option would otherwise lint without the analyzer and still pass.
case "${1:-}" in
    "") ;;
    --analyze)
        if [ -z "${2:-}" ]; then
            echo "usage: devkit lint --analyze <xcodebuild log>" >&2
            exit 2
        fi
        ;;
    *)
        echo "usage: devkit lint [--analyze <xcodebuild log>]" >&2
        exit 2
        ;;
esac

ROOT="$DEVKIT_REPO_ROOT"
# shellcheck source=SCRIPTDIR/lib/swiftlint-tool.sh
. "$DEVKIT_RESOURCES/Scripts/lib/swiftlint-tool.sh"
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"

# swiftlint_ended <status>: the end of a run of SwiftLint that did not end with 0. Its status 2 is a violation, the
# finding of this command. Any other status is not: the tool failed, whatever number it chose.
swiftlint_ended() {
    if [ "$1" -eq 2 ]; then
        exit 1
    fi
    devkit_result_error environment "SwiftLint ended with status $1"
    exit 2
}
VERSION="$(swiftlint_version "$ROOT" lint)"

# A folder of `included` that does not exist drops out of the lint without a word.
while IFS= read -r FOLDER; do
    if [ ! -d "$ROOT/$FOLDER" ]; then
        echo "lint: .swiftlint.yml includes $FOLDER, which does not exist" >&2
        exit 2
    fi
done < <(awk '/^included:/ { inside = 1; next } inside && /^  - / { sub(/^  - /, ""); print; next } inside { exit }' \
    "$ROOT/.swiftlint.yml")

SWIFTLINT="$(swiftlint_fetch "$ROOT" "$VERSION" lint)" || {
    devkit_result_error environment "the SwiftLint $VERSION tool could not be fetched or unpacked"
    exit 2
}

# lint_result <files linted> [<files analyzed> <SwiftLint arguments of the run that found the violations>...]: the result of the
# command under --json. The violations come from a second run with the json reporter of SwiftLint, made only after a finding,
# and are mapped to the rows of devkit by lib/lint-result.py. Without arguments after the counts there is no violation.
lint_result() {
    [ -n "${DEVKIT_RESULT:-}" ] || return 0
    local report object counts=("$1")
    report="$(mktemp)"
    object="$(mktemp)"
    shift
    if [ "$#" -gt 0 ] && [ "$1" != "-" ]; then
        counts+=("$1")
    fi
    [ "$#" -eq 0 ] || shift
    if [ "$#" -gt 0 ]; then
        "$SWIFTLINT" "$@" --quiet --reporter json > "$report" 2> /dev/null || true
    else
        printf '[]\n' > "$report"
    fi
    local mapped=0
    python3 "$DEVKIT_RESOURCES/Scripts/lib/lint-result.py" "$report" "${counts[@]}" > "$object" || mapped=$?
    if [ "$mapped" -eq 0 ]; then
        devkit_result_write --raw "$object" || mapped=$?
    fi
    rm -f "$report" "$object"
    if [ "$mapped" -ne 0 ]; then
        # A violation that was found and cannot be reported is not a finding the caller can read: a failure.
        devkit_result_error environment "the report of SwiftLint could not be mapped to the result of lint (status $mapped)"
        exit 2
    fi
}

cd "$ROOT"
# Not --quiet: the summary names how many files were linted.
STATUS=0
REPORT="$("$SWIFTLINT" lint --strict 2>&1)" || STATUS=$?
LINTED="$(printf '%s\n' "$REPORT" | sed -n 's/^Done linting!.* in \([0-9][0-9]*\) files*\.$/\1/p')"
if [ "$STATUS" -ne 0 ]; then
    printf '%s\n' "$REPORT" | grep -vE "^Linting '" >&2
    if [ "$STATUS" -eq 2 ]; then
        lint_result "${LINTED:-0}" - lint --strict
    fi
    swiftlint_ended "$STATUS"
fi
if [ -z "$LINTED" ] || [ "$LINTED" -eq 0 ]; then
    printf '%s\n' "$REPORT" >&2
    echo "lint: SwiftLint linted no file" >&2
    exit 2
fi

ANALYZED=""
if [ "${1:-}" = "--analyze" ]; then
    # Not --quiet: the summary names how many files were analyzed. A log without compiler
    # invocations, or one whose file lists left with their DerivedData, gets no file analyzed
    # and SwiftLint still exits 0.
    STATUS=0
    REPORT="$("$SWIFTLINT" analyze --strict --compiler-log-path "$2" 2>&1)" \
        || STATUS=$?
    if [ "$STATUS" -ne 0 ]; then
        printf '%s\n' "$REPORT" >&2
        if [ "$STATUS" -eq 2 ]; then
            lint_result "$LINTED" - analyze --strict --compiler-log-path "$2"
        fi
        swiftlint_ended "$STATUS"
    fi
    FILES="$(printf '%s\n' "$REPORT" | sed -n 's/^Done analyzing!.* in \([0-9][0-9]*\) files*\.$/\1/p')"
    if [ -z "$FILES" ] || [ "$FILES" -eq 0 ]; then
        printf '%s\n' "$REPORT" >&2
        echo "lint: the analyzer read no Swift file. It needs the log of a build whose DerivedData is still on disk." >&2
        exit 2
    fi
    ANALYZED=", the analyzer read $FILES files"
fi

echo "lint: no violations (SwiftLint $("$SWIFTLINT" version)) in $LINTED files$ANALYZED."
lint_result "$LINTED" "${FILES:--}"
