#!/bin/bash
#
# Fails when the line coverage of the library target is under its floor.
#
#   devkit coverage-gate <result bundle>
#
# The report comes from `xcrun xccov view --report --json`, so the tests must have run with -enableCodeCoverage YES.
#
# The settings of devkit.conf:
#   COVERAGE_TARGET          the target of the report: its name up to the first dot, so Lib and Lib.framework both match
#   COVERAGE_FLOOR           the floor in percent, a number from 90 to 100; only devkit.conf sets it
#   COVERAGE_EXCLUDE_FILES   "<path under SOURCE_DIR>|<why>" for each file left out of the measure
#   COVERAGE_EXCLUDE_TYPES   "<Type>|<why>" for each type whose functions are left out
# An exclusion that matches nothing is an error, so that it cannot outlive what it excluded.
#
# The lines are summed over the functions of the files that count. The gate compares exactly: a run of 89.996 percent prints
# 90.00 and is under a floor of 90. When the files' own totals disagree with the sum of their functions, one line says what
# they are.
#
# Output is one line with the verdict, one line for each exclusion, and one line for each file with lines not covered.
#
# Needs python3 and xcrun.
#
# Example:
#
#   devkit coverage-gate tests.xcresult
#
# Exit codes: 0 at or above the floor; 1 below the floor, and only that; 2 no measurement: wrong usage, a missing bundle,
# settings that are wrong, xccov failed, a report that cannot be read, or run outside devkit.

set -euo pipefail
export LC_ALL=C

# Functions imported from the caller's environment could replace a tool this script trusts (xcrun, python3):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ]; then
    echo "coverage-gate: run it as 'devkit coverage-gate'" >&2
    exit 2
fi
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
# shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"

# fail <kind> <message>: the message on standard error, the kind and the message in the result file, status 2.
fail() {
    echo "coverage-gate: $2" >&2
    # The message above is already out; a helper that cannot write its file says so itself, on standard error.
    devkit_result_error "$1" "$2" || true
    exit 2
}

[ "$#" -eq 1 ] || fail usage "usage: devkit coverage-gate <result bundle>"
BUNDLE="$1"

WORK=""
VERDICT=""
# The status comes from the verdict alone, so that nothing else can pass or report a finding: without a verdict it is 2,
# whatever ended the shell (bash 3.2 gives the trap status 0 after an unbound variable, and devkit.conf may run `exit`).
# shellcheck disable=SC2329  # invoked by the trap below
on_exit() {
    [ -z "$WORK" ] || rm -rf "$WORK"
    case "$VERDICT" in
        pass) exit 0 ;;
        below) exit 1 ;;
        *) exit 2 ;;
    esac
}
trap on_exit EXIT

[ -d "$BUNDLE" ] || fail usage "no result bundle at $BUNDLE"

devkit_conf_load || fail configuration "devkit.conf is refused: see the message above"
[ -n "${COVERAGE_TARGET:-}" ] || fail configuration "devkit.conf sets no COVERAGE_TARGET"
[ -n "${COVERAGE_FLOOR:-}" ] || fail configuration "devkit.conf sets no COVERAGE_FLOOR"
# From 90 to 100: a floor over 100 could never be reached.
if [[ ! "$COVERAGE_FLOOR" =~ ^(9[0-9](\.[0-9]+)?|100(\.0+)?)$ ]]; then
    fail configuration "COVERAGE_FLOOR must be a number from 90 to 100, not '$COVERAGE_FLOOR'"
fi
FILES=(${COVERAGE_EXCLUDE_FILES[@]+"${COVERAGE_EXCLUDE_FILES[@]}"})
TYPES=(${COVERAGE_EXCLUDE_TYPES[@]+"${COVERAGE_EXCLUDE_TYPES[@]}"})
if [ "${#FILES[@]}" -gt 0 ] && [ -z "${SOURCE_DIR:-}" ]; then
    fail configuration "COVERAGE_EXCLUDE_FILES needs SOURCE_DIR in devkit.conf"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/coverage-gate.XXXXXX")"
if ! xcrun xccov view --report --json "$BUNDLE" > "$WORK/report.json" 2> "$WORK/xccov.log"; then
    echo "coverage-gate: xccov could not read a coverage report from $BUNDLE." >&2
    echo "  Run the tests with -enableCodeCoverage YES." >&2
    tail -5 "$WORK/xccov.log" >&2
    devkit_result_error environment "xccov could not read a coverage report" || true
    exit 2
fi

# The verdict is a word the judge writes, not its status: Python itself ends with 1 when it fails.
python3 -I -B "$DEVKIT_RESOURCES/Scripts/lib/coverage-gate.py" "$WORK/verdict" "$WORK/report.json" "$COVERAGE_TARGET" \
    "$COVERAGE_FLOOR" "${SOURCE_DIR:-}" "${#FILES[@]}" ${FILES[@]+"${FILES[@]}"} ${TYPES[@]+"${TYPES[@]}"} 2> "$WORK/reason" || {
    cat "$WORK/reason" >&2
    # The call was right: what failed is the report or a setting.
    KIND="$(cat "$WORK/verdict.kind" 2> /dev/null || echo environment)"
    devkit_result_error "$KIND" "$(sed 's/^coverage-gate: //' "$WORK/reason")" || true
    exit 2
}
cat "$WORK/reason" >&2
VERDICT="$(cat "$WORK/verdict")"
