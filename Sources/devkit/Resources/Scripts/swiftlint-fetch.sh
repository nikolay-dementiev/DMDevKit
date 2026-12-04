#!/bin/bash
#
# Fetches the SwiftLint of one version into .build/tools of the repository and prints the path of the tool.
#
#   devkit swiftlint-fetch <version>      such as 0.65.1
#
# Needs curl (for the first fetch of a version), unzip and shasum.
#
# Example:
#
#   devkit swiftlint-fetch 0.65.1
#
# The archive is checked against the checksum table of DMDevKit before it is unpacked. A version that is not
# in the table is status 2. Exit codes: 0 the tool is there, 2 wrong usage, a version without a checksum, or a
# download or an unpack that fails (the kind of the error is environment for the last two).

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts (shasum, cut, unzip, mv):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ]; then
    echo "swiftlint-fetch: run it as 'devkit swiftlint-fetch <version>'" >&2
    exit 2
fi
# shellcheck source=SCRIPTDIR/lib/swiftlint-tool.sh
. "$DEVKIT_RESOURCES/Scripts/lib/swiftlint-tool.sh"
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"

if [ "$#" -ne 1 ] || ! valid_version "$1"; then
    echo "usage: devkit swiftlint-fetch <version>, such as 0.65.1" >&2
    exit 2
fi
swiftlint_fetch "$DEVKIT_REPO_ROOT" "$1" swiftlint-fetch || {
    devkit_result_error environment "the SwiftLint $1 tool could not be fetched or unpacked"
    exit 2
}
