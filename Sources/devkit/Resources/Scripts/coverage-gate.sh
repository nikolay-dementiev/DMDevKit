#!/bin/bash
#
# Fails when the line coverage of the library target is under its floor.
#
#   devkit coverage-gate <result bundle>
#
# The report comes from `xcrun xccov view --report --json`, so the tests must have run with -enableCodeCoverage YES. A bundle
# of Xcode 27.1 or later holds no coverage archive for xccov, so this check needs an Xcode 26.
#
# The settings of devkit.conf:
#   COVERAGE_TARGET          the target of the report: its name up to the first dot, so Lib and Lib.framework both match
#   COVERAGE_FLOOR           the floor in percent, a number, never under 90; only devkit.conf sets it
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
BELOW=""
# Status 1 means one thing, under the floor: any other failure of this script is status 2.
# shellcheck disable=SC2329  # invoked by the trap below
on_exit() {
    local status=$?
    [ -z "$WORK" ] || rm -rf "$WORK"
    if [ "$status" -ne 0 ] && [ -z "$BELOW" ]; then
        status=2
    fi
    exit "$status"
}
trap on_exit EXIT

[ -d "$BUNDLE" ] || fail usage "no result bundle at $BUNDLE"

devkit_conf_load || exit 2
[ -n "${COVERAGE_TARGET:-}" ] || fail environment "devkit.conf sets no COVERAGE_TARGET"
[ -n "${COVERAGE_FLOOR:-}" ] || fail environment "devkit.conf sets no COVERAGE_FLOOR"
if [[ ! "$COVERAGE_FLOOR" =~ ^[0-9]+(\.[0-9]+)?$ ]] || [ "${COVERAGE_FLOOR%%.*}" -lt 90 ]; then
    fail environment "COVERAGE_FLOOR must be a number of 90 or more, not '$COVERAGE_FLOOR'"
fi
FILES=(${COVERAGE_EXCLUDE_FILES[@]+"${COVERAGE_EXCLUDE_FILES[@]}"})
TYPES=(${COVERAGE_EXCLUDE_TYPES[@]+"${COVERAGE_EXCLUDE_TYPES[@]}"})
if [ "${#FILES[@]}" -gt 0 ] && [ -z "${SOURCE_DIR:-}" ]; then
    fail environment "COVERAGE_EXCLUDE_FILES needs SOURCE_DIR in devkit.conf"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/coverage-gate.XXXXXX")"
if ! xcrun xccov view --report --json "$BUNDLE" > "$WORK/report.json" 2> "$WORK/xccov.log"; then
    echo "coverage-gate: xccov could not read a coverage report from $BUNDLE." >&2
    echo "  Run the tests with -enableCodeCoverage YES. A bundle of Xcode 27.1 or later holds no coverage archive for" >&2
    echo "  xccov, so this gate needs an Xcode 26." >&2
    tail -5 "$WORK/xccov.log" >&2
    devkit_result_error environment "xccov could not read a coverage report" || true
    exit 2
fi

STATUS=0
python3 "$DEVKIT_RESOURCES/Scripts/lib/coverage-gate.py" "$WORK/report.json" "$COVERAGE_TARGET" "$COVERAGE_FLOOR" \
    "${SOURCE_DIR:-}" "${#FILES[@]}" ${FILES[@]+"${FILES[@]}"} ${TYPES[@]+"${TYPES[@]}"} || STATUS=$?
case "$STATUS" in
    0) exit 0 ;;
    1)
        BELOW=yes
        exit 1
        ;;
    *) exit 2 ;;
esac
