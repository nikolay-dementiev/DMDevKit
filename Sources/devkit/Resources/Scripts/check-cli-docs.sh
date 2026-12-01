#!/bin/bash
#
# Checks that the "command line" section of README.md lists every command that the repository runs,
# each with a copy-paste example.
#
#   devkit check-cli-docs [--expect <name>...]
#
# The section stands between the lines `<!-- cli:begin -->` and `<!-- cli:end -->`. Each command has
# one entry there, a <details> element with:
#   - a ```sh block of one line, the example; or of two lines, where the second is the first with
#     --json added once, followed by a ```json block: what that line prints, one value whose
#     "command" is the name of the command.
# An entry is for the word after `devkit`, or for <name> of `Scripts/<name>.sh`, in its first line.
#
# The commands that need an entry are the ones that WRAPPERS of devkit.conf lists, which DMDevKit
# documents. --expect names them instead, for a repository that documents them itself: each then has
# a level-3 heading with its name, `### <name>`, in Documentation/CLI.md.
#
# A finding is: a command with no entry, an entry for another command, a second entry, an entry of
# another shape, an sh example in the section or in that reference that names a command devkit does
# not have, a missing heading, and a section that does not link its reference: that of DMDevKit on
# its main branch, or with --expect Documentation/CLI.md.
#
# Needs python3. Exit codes: 0 all documented; 1 each finding is named on standard error; 2 wrong
# usage, a devkit.conf that is refused, no README.md or no markers, no WRAPPERS (without --expect) or
# a wrong entry of it, a file that cannot be read, or run outside devkit.

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_CONF:-}" ]; then
    echo "check-cli-docs: run it as 'devkit check-cli-docs'" >&2
    exit 2
fi

usage() {
    echo "usage: devkit check-cli-docs [--expect <name>...]" >&2
    exit 2
}

ARGUMENTS=(--root "$DEVKIT_REPO_ROOT" --scripts "$DEVKIT_RESOURCES/Scripts")
if [ "$#" -gt 0 ]; then
    [ "$1" = --expect ] && [ "$#" -gt 1 ] || usage
    shift
    for NAME in "$@"; do
        case "$NAME" in
            "" | -*) usage ;;
        esac
        ARGUMENTS+=("--expect=$NAME")
    done
fi

# A value of the environment is not a setting, and the file is optional with --expect.
WRAPPERS=()
# A link that leads nowhere is a file that cannot be read, not a repository without one.
if [ -e "$DEVKIT_CONF" ] || [ -L "$DEVKIT_CONF" ]; then
    # shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
    devkit_conf_load >&2 || exit 2
fi
for WRAPPER in ${WRAPPERS[@]+"${WRAPPERS[@]}"}; do
    ARGUMENTS+=("--wrapper=$WRAPPER")
done

exec python3 -B "$DEVKIT_RESOURCES/Scripts/lib/check-cli-docs.py" "${ARGUMENTS[@]}"
