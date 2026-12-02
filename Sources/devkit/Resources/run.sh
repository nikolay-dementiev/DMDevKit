#!/bin/bash -p
#
#   <DMDevKit>/Sources/devkit/Resources/run.sh <command> [<argument>...]
#
# Runs one command of DMDevKit without building devkit, for a job that has no Swift. It sets the four
# variables that devkit sets (DEVKIT_REPO_ROOT, DEVKIT_RESOURCES, DEVKIT_CONF, DEVKIT_WORK) for the
# repository of the current folder, takes out of the environment what devkit takes out (BASH_ENV, ENV,
# SHELLOPTS, BASHOPTS, PS4, DEVKIT_RESULT and exported functions) and starts the script with /bin/bash in the place of
# this process, so arguments, streams, signals and the exit status are the script's own. -p keeps this
# shell itself from reading BASH_ENV and from taking functions of the caller. Only a command whose
# script is Bash runs this way; the others need devkit.
#
# Exit codes: those of the script; 64 no command, a name that no script has, a command that needs
# devkit, or a folder outside a git repository; 70 the command cannot be started.

set -euo pipefail

# A start as `bash run.sh` skips the -p of the first line.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

fail() {
    local status="$1"
    shift
    echo "run.sh: $*" >&2
    exit "$status"
}

if [ "$#" -eq 0 ] || [ -z "$1" ]; then
    fail 64 "usage: run.sh <command> [<argument>...]"
fi
NAME="$1"
shift
# The letters are listed: what a range holds depends on the locale. A name is never turned into a path
# unless it is made of these.
case "$NAME" in
    -* | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) fail 64 "unknown command '$NAME'" ;;
esac

# CDPATH would make cd print the folder it went to.
unset CDPATH
# The folder of this file, found without a tool: cd into an empty name stays in the folder of the caller,
# whose scripts would then run.
SELF="${BASH_SOURCE[0]}"
case "$SELF" in
    */*) SELF="${SELF%/*}" ;;
    *) SELF=. ;;
esac
RESOURCES="$(cd -- "${SELF:-/}" && pwd -P)" || fail 70 "the folder of run.sh cannot be found"
[ -d "$RESOURCES/Scripts" ] || fail 70 "there is no Scripts folder beside run.sh in $RESOURCES"
SCRIPT="$RESOURCES/Scripts/$NAME.sh"
if [ ! -f "$SCRIPT" ]; then
    [ ! -f "$RESOURCES/Scripts/$NAME.py" ] || fail 64 "'$NAME' needs devkit: its script is not Bash"
    fail 64 "unknown command '$NAME'"
fi

# git_top_level: the root of the repository of the current folder. A git hook exports variables that
# would aim git at another one.
git_top_level() (
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_PREFIX
    exec git rev-parse --show-toplevel
)

STATUS=0
ROOT="$(git_top_level 2> /dev/null)" || STATUS=$?
if [ "$STATUS" -eq 126 ] || [ "$STATUS" -eq 127 ]; then
    fail 70 "git was not found or cannot run"
fi
if [ "$STATUS" -ne 0 ] || [ -z "$ROOT" ]; then
    # Run once more for the line of git alone: mixed into the answer, a warning would be part of the path.
    MESSAGE="$(git_top_level 2>&1 > /dev/null)" || true
    fail 64 "not inside a git repository: ${MESSAGE%%$'\n'*}"
fi

# An exported function is a variable whose name starts with BASH_FUNC_; a shell cannot name it, awk can.
FUNCTIONS="$(awk 'BEGIN { for (name in ENVIRON) if (index(name, "BASH_FUNC_") == 1) print name }')" ||
    fail 70 "the environment cannot be read with awk"
REMOVED=(-u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u PS4 -u DEVKIT_RESULT)
# One name for each line, split without a here-string, which needs a temporary file.
IFS=$'\n'
set -f
for FUNCTION in $FUNCTIONS; do
    REMOVED+=(-u "$FUNCTION")
done
set +f
unset IFS

if [ ! -x /usr/bin/env ] || [ ! -x /bin/bash ]; then
    fail 70 "/usr/bin/env or /bin/bash is missing"
fi
exec /usr/bin/env "${REMOVED[@]}" \
    "DEVKIT_REPO_ROOT=$ROOT" \
    "DEVKIT_RESOURCES=$RESOURCES" \
    "DEVKIT_CONF=$ROOT/devkit.conf" \
    "DEVKIT_WORK=$ROOT/.build/devkit" \
    /bin/bash "$SCRIPT" "$@"
