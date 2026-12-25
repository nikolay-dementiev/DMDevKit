#!/bin/bash
#
# Checks that the "command line" section of README.md lists every command that the repository runs,
# each with a copy-paste example.
#
#   devkit check-cli-docs [--expect <name>...]
#   devkit check-cli-docs --self-test [<case name>]   prove the findings in repositories that it makes, or the one case of that
#                                              exact name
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
# A library with a command line tool of its own sets CLI_CATALOG, the words of the command that prints
# its catalog, a JSON object with tool.name and a list commands, not empty, of objects with a name:
#     CLI_CATALOG=(swift run --quiet --package-path Tools <tool> --help --json)
# Each of those commands needs an entry, for the words `<tool> <name>`, and a heading `### <tool> <name>`
# in Documentation/CLI.md. A line `<!-- cli:run -->` in such an entry makes the check run its second
# line from the repository root, split into words without a shell, and compare what it prints with the
# json block, all but tool.version. The line must start with the words of CLI_CATALOG without --help
# and --json. No marked line runs when one mark may not run, or while a comment of README.md is left open.
# The catalog command and each marked line have 600 seconds. devkit.conf is shell code and these are
# commands that run with the rights of the caller: run the check only on changes that you would run
# as code, in a job with no secrets.
#
# A finding is: a command with no entry, an entry for another command, a second entry, an entry of
# another shape, an sh example in the section (inside an entry too) or in that reference that names a
# command that does not exist, a missing heading, a section that does not link its references (that of
# DMDevKit on its main branch, and Documentation/CLI.md where the repository has headings there), a
# line that looks like the mark and is not exactly it inside an entry, and a marked line that prints
# something else or no JSON, cannot be started, does not end in time or is ended by a signal (its exit
# status is not judged otherwise). A command inside a quoted text is not read, and in the first block of
# an entry a script path behind a command is its argument. The files are read as plain lines, without
# parsing Markdown (Documentation/CLI.md of DMDevKit names the limits): outside code blocks a comment
# that does not end on its line is a finding, and a link inside one that does is not counted.
#
# The check reads README.md and the local reference as plain lines and does not parse Markdown, so it can differ
# from GitHub: a line that GitHub shows as indented code, or keeps inside HTML such as <pre>, is read like any
# other, headings and entries too; a code fence counts at any indent, and one behind the marker of a list or of a
# quote is not seen; code that goes over lines is paired from one blank line to the next with code blocks left out,
# so it can reach past the start of a code block or of an HTML block.
#
# A library links the reference of DMDevKit on its main branch, and Documentation/CLI.md where it has a tool of its
# own, which then needs a heading `### <tool> <name>` for each local command. With --expect the section links
# Documentation/CLI.md. In CI, give the job no secrets and a token that can only read.
#
# Output is one line with the number of commands; each finding is on standard error.
#
# Example:
#
#   devkit check-cli-docs
#
# Needs python3. Exit codes: 0 all documented; 1 each finding is named on standard error; 2 wrong
# usage, a devkit.conf that is refused or has a command that fails, no README.md or no markers, no
# WRAPPERS (without --expect) or a wrong entry of it, a catalog command that fails, does not end or
# prints no catalog, a file that cannot be read, no python3 that runs, or run outside devkit. --expect
# runs no catalog command and no line of the README.
#
# --self-test never reads the repository: one `ok:` or `FAIL:` line for each case, then the count. A case name runs that case
# alone with the same line and status as in the full run; a name that no case has, or that two cases have, is status 2.
# Exit codes: 0 all passed; 1 a case failed; 2 the self-test could not run to its end.

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_CONF:-}" ]; then
    echo "check-cli-docs: run it as 'devkit check-cli-docs'" >&2
    exit 2
fi

usage() {
    echo "usage: devkit check-cli-docs [--expect <name>...] | --self-test [<case name>]" >&2
    exit 2
}

# Asked to run, not only looked for: a shim of macOS can be there and fail, with a status that means findings.
need_python() {
    python3 -c '' > /dev/null 2>&1 || {
        echo "check-cli-docs: needs python3, and 'python3' does not run" >&2
        exit 2
    }
}

if [ "${1:-}" = --self-test ]; then
    [ "$#" -le 2 ] || usage
    need_python
    exec python3 -B "$DEVKIT_RESOURCES/Scripts/lib/check-cli-docs-self-test.py" "$DEVKIT_RESOURCES" "${@:2}"
fi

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
CLI_CATALOG=()
# A link that leads nowhere is a file that cannot be read, not a repository without one.
if [ -e "$DEVKIT_CONF" ] || [ -L "$DEVKIT_CONF" ]; then
    # shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
    # A command of the file that fails ends the check: a list it left short would pass.
    trap 'echo "check-cli-docs: $DEVKIT_CONF did not load" >&2; exit 2' EXIT
    devkit_conf_load --errexit >&2
    trap - EXIT
fi
for WRAPPER in ${WRAPPERS[@]+"${WRAPPERS[@]}"}; do
    ARGUMENTS+=("--wrapper=$WRAPPER")
done
# With = in one word, so that a word such as --help is read as the value.
for WORD in ${CLI_CATALOG[@]+"${CLI_CATALOG[@]}"}; do
    ARGUMENTS+=("--catalog-word=$WORD")
done

need_python
exec python3 -B "$DEVKIT_RESOURCES/Scripts/lib/check-cli-docs.py" "${ARGUMENTS[@]}"
