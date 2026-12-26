#!/bin/bash
#
# Builds every Swift code block of the documents and of the doc comments, and fails when one does not compile cleanly.
#
#   devkit check-snippets
#
# Read: the tracked Markdown files of the repository and the /// comments of the tracked files under Sources/. A block is
# fenced ```swift on a line of its own; a Swift fence written another way, or in another kind of comment, is a finding.
#
# The settings of devkit.conf:
#   MODULE               the product of the package that every block can use
#   SNIPPET_SWIFT_MODES  the Swift language modes every block that is no manifest is built in, from 5 and 6; default (6)
#
# A block with `Package(` is a manifest and is evaluated; a block with `import UIKit` or `import SwiftUI` is built for iOS;
# every other block is the main file of a command-line tool. The platforms are those of the package: a package with no
# macOS platform has every block built for iOS.
#
# Needs git, python3, swift and, for iOS blocks, xcodebuild.
#
# Example:
#
#   devkit check-snippets
#
# Exit codes: 0 every block builds without a warning; 1 a block or a fence is wrong; 2 the check could not be made: wrong
# usage, no block at all, settings that are wrong, a build that could not run or whose log proves nothing, or run outside
# devkit.

set -euo pipefail
export LC_ALL=C

# Functions imported from the caller's environment could replace a tool this script trusts (git, python3, swift):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)
# The git variables of a caller (a hook exports them) would aim every git command, also those on the probe, at its repository.
# shellcheck disable=SC2046 # one name on each line
unset $(git rev-parse --local-env-vars)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ]; then
    echo "check-snippets: run it as 'devkit check-snippets'" >&2
    exit 2
fi
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
# shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"

# fail <kind> <message>: the message on standard error, the kind and the message in the result file, status 2.
fail() {
    echo "check-snippets: $2" >&2
    # The message above is already out; a helper that cannot write its file says so itself, on standard error.
    devkit_result_error "$1" "$2" || true
    exit 2
}

WORK=""
VERDICT=""
SIGNAL=""
# The status comes from the verdict alone, so that nothing else can pass or report a finding.
# shellcheck disable=SC2329  # invoked by the trap below
on_exit() {
    [ -z "$WORK" ] || rm -rf "$WORK"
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

[ "$#" -eq 0 ] || fail usage "takes no argument"
devkit_conf_load || fail configuration "devkit.conf is refused: see the message above"
[ -n "${MODULE:-}" ] || fail configuration "devkit.conf sets no MODULE"
MODES=(${SNIPPET_SWIFT_MODES[@]+"${SNIPPET_SWIFT_MODES[@]}"})
[ "${#MODES[@]}" -gt 0 ] || MODES=(6)

WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-snippets.XXXXXX")"
python3 -I -B "$DEVKIT_RESOURCES/Scripts/lib/check-snippets.py" "$WORK/verdict" "$DEVKIT_REPO_ROOT" "$MODULE" \
    "${MODES[*]}" "$WORK/reason" || {
    # The call was right: what failed is the machine or the checkout.
    KIND="$(cat "$WORK/reason.kind" 2> /dev/null || echo environment)"
    devkit_result_error "$KIND" "$(cat "$WORK/reason" 2> /dev/null)" || true
    exit 2
}
VERDICT="$(cat "$WORK/verdict")"
