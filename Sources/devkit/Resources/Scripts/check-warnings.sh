#!/bin/bash
#
# Fails when a build log holds a warning that points into this repository's own files.
#
#   devkit check-warnings <xcodebuild log> [--expect-compiled <pathspec>]...
#
# The build setting that turns warnings into errors cannot be used for a package: Xcode builds the
# dependencies with warnings suppressed, and the compiler refuses the two flags together. So the
# log of the build is checked instead. A warning inside a dependency's checkout (.build/) is not
# this repository's to fix and does not count. A warning is a line that starts, after any blanks,
# with the path of a file of the repository, as xcodebuild prints it, as SwiftPM prints it (the
# real path) or with the link that macOS keeps for /tmp and /var, and goes on with line, column
# and `warning:`. A note that quotes a warning, and a warning that has other text before the
# path, do not count.
#
# No warning means something only if the build compiled. A log that never names the repository is
# the wrong log, and a log that shows no Swift file of the repository compiled (a second run on a
# built tree) proves nothing: both are exit 2. A file is compiled when a line that starts with
# SwiftCompile, or a compiler invocation with -primary-file, names it outside .build/. The
# root of the repository starts its own path: a copy of it inside another folder is another tree. The
# manifest (Package.swift, Package@swift-*.swift) is compiled by every SwiftPM build and does not
# count: the log of a Swift Build backend that names no source file is "compiled nothing", exit 2.
#
# --expect-compiled <pathspec> (repeatable) lists the tracked files that match with git ls-files,
# and every one of them must be named by a line that starts with SwiftCompile: a scheme that lost a
# target would build, and have no warning in it, and pass. A pathspec that matches no tracked
# file is exit 2, so that a typo cannot pass. The tracked files are those of the checkout's own repository: the Git
# variables of the caller (GIT_DIR, GIT_INDEX_FILE and the rest) are cleared before git is asked.
#
# Standard output has each warning as file:line:column: warning: message, with the file relative to
# the repository, or one line when there is none. Under devkit --json the result is
#   {"warnings":[{"file":..,"line":..,"column":..,"message":..}],"compiled":<count of files>,"missing":[..]}
#
# Under --json the result names the kind of a failure: usage, or environment for a log that proves nothing.
#
# Needs no Swift: Bash, git and the usual tools of the system.
#
# Example:
#
#   devkit check-warnings build.log
#
# Exit codes: 0 no warning in the files of the repository, and every expected file compiled;
# 1 a warning, or an expected file that the log does not show compiled; 2 wrong usage, no such
# log, a log that is not a build of this repository or that compiled nothing, or run outside
# devkit.

set -euo pipefail
# Bytes, not characters: a log can hold a byte that is not UTF-8, and sed stops at it in a UTF-8 locale.
export LC_ALL=C

# Functions imported from the caller's environment could replace a tool this script trusts (git, awk, sed, sort):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ]; then
    echo "check-warnings: run it as 'devkit check-warnings'" >&2
    exit 2
fi
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"

# fail <kind> <message>: the message on standard error, the kind and the message in the result file, status 2.
fail() {
    echo "check-warnings: $2" >&2
    # The message above is already out; a helper that cannot write its file says so itself, on standard error.
    devkit_result_error "$1" "$2" || true
    exit 2
}

usage() {
    fail usage "usage: devkit check-warnings <xcodebuild log> [--expect-compiled <pathspec>]..."
}

LOG="" EXPECT=()
while [ "$#" -gt 0 ]; do
    case "$1" in
        --expect-compiled)
            [ "$#" -ge 2 ] || usage
            EXPECT+=("$2")
            shift 2
            ;;
        -*) usage ;;
        *)
            [ -z "$LOG" ] || usage
            LOG="$1"
            shift
            ;;
    esac
done
[ -n "$LOG" ] || usage

ROOT="${DEVKIT_REPO_ROOT%/}"
# The checkout may be reached through a link, and the tools print it differently: xcodebuild by the path it was reached
# through, SwiftPM by the real path (/tmp is /private/tmp on macOS). A line of the log can start with either, so both are
# roots. A third form: the links of macOS itself (/tmp, /var and /etc point into /private), which a build run from a real
# path still prints as the link. They are the same when no link is in the way.
REAL_ROOT="$(cd "$ROOT" && pwd -P)" || fail environment "the repository root $ROOT cannot be entered"
SYSTEM_LINK_ROOT="$REAL_ROOT"
case "$REAL_ROOT" in
    /private/*) SYSTEM_LINK_ROOT="${REAL_ROOT#/private}" ;;
esac
ROOT_LIST=("$ROOT")
for CANDIDATE in "$REAL_ROOT" "$SYSTEM_LINK_ROOT"; do
    KNOWN=0
    for KNOWN_ROOT in "${ROOT_LIST[@]}"; do
        [ "$KNOWN_ROOT" != "$CANDIDATE" ] || KNOWN=1
    done
    [ "$KNOWN" -eq 1 ] || ROOT_LIST+=("$CANDIDATE")
done
ROOTS="" ROOT_PATTERNS=()
for CANDIDATE in "${ROOT_LIST[@]}"; do
    ROOTS="${ROOTS:+$ROOTS$'\n'}$CANDIDATE/"
    ROOT_PATTERNS+=(-e "$CANDIDATE/")
done

if [ ! -f "$LOG" ]; then
    fail usage "there is no log at $LOG"
fi

# A build of this checkout names its files. A log that never does is the wrong log, or a build that stopped before it
# compiled anything, and proves nothing.
MENTIONS=0
grep -q -F "${ROOT_PATTERNS[@]}" "$LOG" || MENTIONS=$?
[ "$MENTIONS" -ne 2 ] || fail usage "the log $LOG cannot be read"
if [ "$MENTIONS" -ne 0 ]; then
    fail environment "$LOG never mentions $ROOT; it is not a build of this checkout."
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-warnings.XXXXXX")" || fail environment "no scratch folder can be made"
trap 'rm -rf "$WORK"' EXIT

# A log can name the checkout in lines that compile nothing: the include paths and the folders of a build that found
# everything up to date. A compile line names a Swift file of the checkout outside .build/ and is a line of xcodebuild's
# that starts with SwiftCompile, or one of the compiler's invocations that SwiftPM prints with -v, which holds -primary-file.
CHECK_WARNINGS_ROOTS="$ROOTS" awk '
    BEGIN { count = split(ENVIRON["CHECK_WARNINGS_ROOTS"], roots, "\n") }
    index($0, "SwiftCompile ") == 1 || index($0, " -primary-file ") > 0 {
        for (i = 1; i <= count; i++) {
            from = 1
            while ((position = index(substr($0, from), roots[i])) > 0) {
                start = from + position - 1
                from = start + length(roots[i])
                # The root starts a path of its own: a blank, a tab, a quote or nothing comes before it. A copy of the path
                # inside another folder (/archive<root>/...) is no file of this checkout.
                if (start > 1 && substr($0, start - 1, 1) !~ /[ \t"\047]/) continue
                rest = substr($0, from)
                # A name is a whole token: a blank, a quote or the end of the line comes after .swift, so the build/A.swift.o
                # and the Lib.swiftmodule that a compiler names beside its input are no source file.
                if (index(rest, ".build/") != 1 && match(rest, /^[^ \t"\047]*\.swift([ \t"\047]|$)/)) {
                    name = substr(rest, 1, RLENGTH)
                    if (name !~ /\.swift$/) name = substr(name, 1, length(name) - 1)
                    # The manifest is compiled by every SwiftPM build and says nothing about the sources.
                    if (name !~ /^Package(@[^\/]*)?\.swift$/) print name
                }
            }
        }
    }' "$LOG" | sort -u > "$WORK/compiled.txt"
if [ ! -s "$WORK/compiled.txt" ]; then
    fail environment "$LOG shows no Swift file of this checkout compiled: the build compiled nothing (a second run on a built tree?) and proves nothing. Build clean."
fi
COMPILED="$(wc -l < "$WORK/compiled.txt" | tr -d ' ')"

# A diagnostic starts with the file it points to. The path is compared as text, so a folder name with characters that mean
# something in a pattern cannot change the match. It reaches awk through the environment: -v would turn a backslash in it
# into an escape. The build folder inside the checkout holds dependency checkouts and generated files, so it is left out.
# The colour codes are taken out of the log first: Swift 6.4 puts them into the log of `swift build` between the position
# and the word warning. One line for each warning: file, line, column and message, with tabs between.
sed "s/$(printf '\033')\[[0-9;]*m//g" "$LOG" | CHECK_WARNINGS_ROOTS="$ROOTS" awk '
    BEGIN { count = split(ENVIRON["CHECK_WARNINGS_ROOTS"], roots, "\n") }
    {
        # Swift 6.4 indents the diagnostics of a `swift build -v` log; other text before the path still does not count.
        line = $0
        sub(/^[ \t]+/, "", line)
        for (i = 1; i <= count; i++) {
            root = roots[i]
            if (index(line, root) == 1 && index(line, root ".build/") != 1) {
                rest = substr(line, length(root) + 1)
                if (rest ~ /^[^:]+:[0-9]+:[0-9]+: warning:/) {
                    split_at = index(rest, ":")
                    file = substr(rest, 1, split_at - 1)
                    rest = substr(rest, split_at + 1)
                    split_at = index(rest, ":")
                    line = substr(rest, 1, split_at - 1)
                    rest = substr(rest, split_at + 1)
                    split_at = index(rest, ":")
                    column = substr(rest, 1, split_at - 1)
                    message = substr(rest, split_at + 1)
                    sub(/^ warning: ?/, "", message)
                    print file "\t" line "\t" column "\t" message
                }
                break
            }
        }
    }' | sort -u > "$WORK/warnings.tsv"

# Every tracked file that a pathspec names must show in a line that starts with SwiftCompile: a scheme that lost a target
# would build, have no warning, and pass.
: > "$WORK/expected.txt"
# The files of the checkout are the files of its own repository: a Git variable that the caller set (GIT_DIR,
# GIT_INDEX_FILE, GIT_WORK_TREE and the rest that git names as local to a repository) would point git at another one.
while IFS= read -r GIT_VARIABLE; do unset "$GIT_VARIABLE"; done < <(git rev-parse --local-env-vars)
for SPEC in ${EXPECT[@]+"${EXPECT[@]}"}; do
    # core.quotePath=false: git otherwise prints a name with a letter that is not ASCII as "Caf\303\251.swift" in quotes.
    TRACKED="$(git -c core.quotePath=false -C "$ROOT" ls-files -- "$SPEC")" || fail environment "git ls-files failed for the pathspec '$SPEC'"
    [ -n "$TRACKED" ] || fail usage "the pathspec '$SPEC' matches no tracked file"
    printf '%s\n' "$TRACKED" >> "$WORK/expected.txt"
done
sort -u "$WORK/expected.txt" > "$WORK/expected-sorted.txt"
# A file is seen when the line names its whole path under a root of the checkout, as a token of its own: a dependency that
# has the same tail under .build/, or another tree whose path ends the same, is not this file.
CHECK_WARNINGS_FILES="$(cat "$WORK/expected-sorted.txt")" CHECK_WARNINGS_ROOTS="$ROOTS" awk '
    BEGIN {
        count = split(ENVIRON["CHECK_WARNINGS_FILES"], files, "\n")
        root_count = split(ENVIRON["CHECK_WARNINGS_ROOTS"], roots, "\n")
    }
    index($0, "SwiftCompile ") == 1 {
        for (i = 1; i <= count; i++) {
            if (files[i] == "" || index(files[i], ".build/") == 1) continue
            for (j = 1; j <= root_count; j++) {
                needle = roots[j] files[i]
                from = 1
                while ((position = index(substr($0, from), needle)) > 0) {
                    start = from + position - 1
                    before = substr($0, start - 1, 1)
                    after = substr($0, start + length(needle), 1)
                    if (before ~ /[ \t"\047]/ && (after == "" || after ~ /[ \t"\047]/)) { print files[i]; break }
                    from = start + 1
                }
            }
        }
    }' "$LOG" | sort -u > "$WORK/seen.txt"
comm -23 "$WORK/expected-sorted.txt" "$WORK/seen.txt" > "$WORK/missing.txt"

devkit_result_write --rows warnings file:str,line:int,column:int,message:str "$WORK/warnings.tsv" \
    --int compiled "$COMPILED" --strings missing "$WORK/missing.txt" || exit 2

if [ ! -s "$WORK/warnings.tsv" ] && [ ! -s "$WORK/missing.txt" ]; then
    echo "check-warnings: no warning from this repository's files in ${LOG#"$ROOT"/}."
    exit 0
fi
if [ -s "$WORK/warnings.tsv" ]; then
    echo "check-warnings: the build reports warnings in this repository's files:"
    awk -F'\t' '{ message = $4; for (i = 5; i <= NF; i++) message = message "\t" $i; print $1 ":" $2 ":" $3 ": warning: " message }' \
        "$WORK/warnings.tsv"
fi
if [ -s "$WORK/missing.txt" ]; then
    echo "check-warnings: the build log does not show these compiled:"
    sed 's/^/  /' "$WORK/missing.txt"
fi
exit 1
