#!/bin/bash
#
# Proves that what a consumer of the package gets is what the repository promises: no dependency, plugin, downloaded binary,
# unsafe flag or environment read that nobody approved, and a README manifest that resolves and builds from a tagged copy.
#
#   devkit check-installation
#   devkit check-installation --self-test [<case name>]
#
# Every manifest file is read (Package.swift and Package@swift-*.swift). The README has one Swift block with `Package(` that
# asks for this package with url: and from:, at the URL of INSTALL_URL and the version of the newest release heading of
# CHANGELOG.md, and declares platforms no lower than the package's. That manifest, pointed at a tagged copy of the tracked
# sources, is built for the host when the package declares macOS, else for the iOS simulator at the package's floor, with
# caches of its own, and resolves this package and the approved runtime dependencies only.
#
# The settings of devkit.conf:
#   MODULE                 the module the consumer imports
#   INSTALL_URL            the URL that a consumer's manifest names, as the README writes it
#   INSTALL_DEPENDENCIES   "identity|url|lower|upper|role" for each approved dependency; role runtime or test
#
# --self-test runs the decisions on texts it carries, without a compiler or the network, or the one case of that name.
#
# Needs git, python3, swift and, for a simulator build, xcrun.
#
# Example:
#
#   devkit check-installation
#
# Exit codes: 0 every check holds; 1 a finding; 2 the check could not be made: wrong usage, a setting or a tool is missing,
# something could not be read or run, or run outside devkit.

set -euo pipefail
export LC_ALL=C

# Functions imported from the caller's environment could replace a tool this script trusts (git, python3, swift, xcrun):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)
# The git variables of a caller (a hook exports them) would aim every git command, also those on the probe, at its repository.
# shellcheck disable=SC2046 # one name on each line
unset $(git rev-parse --local-env-vars)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_WORK:-}" ]; then
    echo "check-installation: run it as 'devkit check-installation'" >&2
    exit 2
fi
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
# shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
# shellcheck source=SCRIPTDIR/lib/changelog-headings.sh
. "$DEVKIT_RESOURCES/Scripts/lib/changelog-headings.sh"

# fail <kind> <message>: the message on standard error, the kind and the message in the result file, status 2.
fail() {
    echo "check-installation: $2" >&2
    # The message above is already out; a helper that cannot write its file says so itself, on standard error.
    devkit_result_error "$1" "$2" || true
    exit 2
}

PROBE=""
VERDICT=""
SIGNAL=""
# The status comes from the verdict alone, so that nothing else can pass or report a finding. The probe is removed whatever
# ended the run.
# shellcheck disable=SC2329  # invoked by the trap below
on_exit() {
    [ -z "$PROBE" ] || rm -rf "$PROBE"
    [ -z "$SIGNAL" ] || exit "$SIGNAL"
    case "$VERDICT" in
        clean) exit 0 ;;
        finding) exit 1 ;;
        *) exit 2 ;;
    esac
}
trap on_exit EXIT
# A signal ends the script after the build that runs has ended, so that nothing writes into what the trap removes.
trap 'SIGNAL=129; exit 129' HUP
trap 'SIGNAL=130; exit 130' INT
trap 'SIGNAL=143; exit 143' TERM

if [ "${1:-}" = --self-test ] && [ "$#" -le 2 ]; then
    STATUS=0
    python3 -I -B "$DEVKIT_RESOURCES/Scripts/lib/installation_self_test.py" ${2+"$2"} || STATUS=$?
    case "$STATUS" in
        0) VERDICT=clean ;;
        1) VERDICT=finding ;;
    esac
    exit 0
fi
[ "$#" -eq 0 ] || fail usage "usage: check-installation [--self-test [<case>]]"

for TOOL in git python3 swift; do
    command -v "$TOOL" > /dev/null || fail environment "$TOOL is not installed"
done
devkit_conf_load || fail configuration "devkit.conf is refused: see the message above"
[ -n "${INSTALL_URL:-}" ] || fail configuration "devkit.conf sets no INSTALL_URL"
[ -n "${MODULE:-}" ] || fail configuration "devkit.conf sets no MODULE"

WORK="$DEVKIT_WORK/check-installation"
rm -rf "$WORK"
mkdir -p "$WORK"
PROBE="$(mktemp -d "$WORK/probe.XXXXXX")"

# The newest release heading, read by the reader of `check-release --latest`.
CHANGELOG=ok NEWEST="" READ=0
changelog_read "$DEVKIT_REPO_ROOT/CHANGELOG.md" 1 "$WORK/rows" check-installation 2> "$WORK/changelog.log" || READ=$?
case "$READ" in
    0) NEWEST="$(cut -f1 "$WORK/rows")" ;;
    1) CHANGELOG=finding ;;
    *) CHANGELOG=unreadable ;;
esac

python3 -I -B "$DEVKIT_RESOURCES/Scripts/lib/check-installation.py" "$WORK/verdict" "$WORK/reason" "$DEVKIT_REPO_ROOT" \
    "$WORK" "$PROBE" "$MODULE" "$INSTALL_URL" "$NEWEST" "$CHANGELOG" "$WORK/changelog.log" \
    ${INSTALL_DEPENDENCIES[@]+"${INSTALL_DEPENDENCIES[@]}"} || {
    # The call was right: what failed is the machine or the checkout.
    KIND="$(cat "$WORK/reason.kind" 2> /dev/null || echo environment)"
    devkit_result_error "$KIND" "$(cat "$WORK/reason" 2> /dev/null)" || true
    exit 2
}
VERDICT="$(cat "$WORK/verdict")"
