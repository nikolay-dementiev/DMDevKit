#!/bin/bash
#
# Tells a CI workflow which jobs a change needs, so that a change of documents only does not use the
# runners of the jobs that build and test the code.
#
#   devkit ci-changes <event> <base> <ref>
#   devkit ci-changes --classify <event> <ref> < <changed paths, one per line>
#
# It prints two lines, `light=run|skip` and `heavy=run|skip`, in the form that $GITHUB_OUTPUT takes:
# the light jobs of a workflow read the sources and the documents, the heavy ones build and test.
#
# A path is inert when no job reads it (.coderabbit.yaml); code when a directory of code holds it
# (Sources, Tests, Examples, Fixtures, Tools, Scripts, .github), whatever its name; a document when it
# is a Markdown file, the LICENSE or a file under Documentation, DocumentationAndBluePrints or .agents;
# and code otherwise: a path that no rule lists runs every job. A change of inert files alone skips
# both groups, a change of documents and inert files skips the heavy group, and any code runs both.
#
# devkit.conf, which is optional, can add paths to two classes: CI_DOCUMENT_PATHS and CI_INERT_PATHS,
# arrays of patterns as case reads them (* also matches /), each in quotes. They apply to a path that
# would be code by default and that no directory of code holds; a path that both lists match is a
# document. So a pattern never takes a source file, or a default document, out of the jobs that read it.
#
# A pull request and a push to refs/heads/main are filtered: the paths are those that differ between
# <base>, the commit the pull request is based on or the one main was at before the push, and HEAD.
# --classify decides for the paths on standard input instead. Any other event runs every job: a push of
# another branch or of a tag (a workflow that another one calls sees the event of its caller), schedule,
# workflow_dispatch. So does a list with no path, a base that is not the full name of a commit of this
# clone (a new branch, a forced push whose old tip is not fetched) and a diff that fails. The paths that
# were decided on, and a warning for a fallback, go to standard error.
#
# Exit codes: 0 decided, whatever the answer; 2 wrong usage, a devkit.conf that is refused, or run
# outside devkit.

set -euo pipefail
export LC_ALL=C

# Functions imported from the caller's environment could replace a tool this script trusts (git, sed):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_CONF:-}" ]; then
    echo "ci-changes: run it as 'devkit ci-changes'" >&2
    exit 2
fi

# A caller can export these, a git hook does: they would aim git at another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_PREFIX

usage() {
    echo "usage: devkit ci-changes <event> <base> <ref> | --classify <event> <ref> < <changed paths>" >&2
    exit 2
}

# The two lists of devkit.conf are optional, and so is the file.
load_settings() {
    # A value of the environment is not a setting.
    CI_DOCUMENT_PATHS=()
    CI_INERT_PATHS=()
    # A link that leads nowhere is a file that cannot be read, not a repository without one.
    [ -e "$DEVKIT_CONF" ] || [ -L "$DEVKIT_CONF" ] || return 0
    # shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
    # What the file prints must not reach standard output, which a workflow reads as the answer.
    devkit_conf_load >&2 || exit 2
}

# matches_any <path> [<pattern>...]
matches_any() {
    local path="$1" pattern=""
    shift
    for pattern in "$@"; do
        # shellcheck disable=SC2254 # the setting is a pattern
        case "$path" in
            $pattern) return 0 ;;
        esac
    done
    return 1
}

# inert, document or code; the first rule that matches decides. A directory of code wins over the
# extension: a Markdown file under Sources is a DocC article, and .github holds the workflows.
classify() {
    case "$1" in
        .coderabbit.yaml) echo inert ;;
        Sources/* | Tests/* | Examples/* | Fixtures/* | Tools/* | Scripts/* | .github/*) echo code ;;
        *.md | LICENSE | Documentation/* | DocumentationAndBluePrints/* | .agents/*) echo document ;;
        *)
            if matches_any "$1" ${CI_DOCUMENT_PATHS[@]+"${CI_DOCUMENT_PATHS[@]}"}; then
                echo document
            elif matches_any "$1" ${CI_INERT_PATHS[@]+"${CI_INERT_PATHS[@]}"}; then
                echo inert
            else
                echo code
            fi
            ;;
    esac
}

# is_filtered <event> <ref>. A scheduled run is on refs/heads/main too, so the event decides first.
is_filtered() {
    [ "$1" = pull_request ] || { [ "$1" = push ] && [ "$2" = refs/heads/main ]; }
}

# decide, with the changed paths on standard input, one per line. Only an answer of inert or document,
# spelt as classify spells it, lowers the answer: any other word stands for code, so that a mistake in
# classify cannot skip a job. A list with no path runs every job.
decide() {
    local path="" count=0 mode=inert
    while IFS= read -r path || [ -n "$path" ]; do
        [ -n "$path" ] || continue
        count=$((count + 1))
        case "$(classify "$path")" in
            inert) ;;
            document) [ "$mode" = code ] || mode=document ;;
            *) mode=code ;;
        esac
    done
    [ "$count" -gt 0 ] || mode=code
    case "$mode" in
        code) printf 'light=run\nheavy=run\n' ;;
        document) printf 'light=run\nheavy=skip\n' ;;
        *) printf 'light=skip\nheavy=skip\n' ;;
    esac
}

# is_commit_name <text>: a full commit name, 40 hex digits (SHA-1) or 64 (SHA-256), in lower case.
# Nothing else is handed to git: a base that starts with a dash is read as an option (--output=<file>
# writes a file), and a branch name is not the commit the change is based on.
is_commit_name() {
    case "$1" in
        *[!0123456789abcdef]*) return 1 ;;
    esac
    [ "${#1}" -eq 40 ] || [ "${#1}" -eq 64 ]
}

# run_diff <event> <base> <ref>. Only the answer goes to standard output.
run_diff() {
    local event="$1" base="$2" ref="$3" paths=""
    if ! is_filtered "$event" "$ref"; then
        decide < /dev/null
        return
    fi
    # Two dots compare the tree of the base with the one of HEAD, so the change is listed whether or not
    # the base is an ancestor of HEAD: three dots list less after a forced push of main. --no-renames
    # lists both paths of a moved file, so a source file moved into Documentation is still a source
    # change; core.quotePath=false keeps a non-ASCII path as it is; a repository can ask git to leave
    # submodules out of a diff, and a moved submodule is a change of code.
    if ! is_commit_name "$base" ||
        ! git -C "$DEVKIT_REPO_ROOT" rev-parse --verify --quiet "$base^{commit}" > /dev/null ||
        ! paths="$(git -C "$DEVKIT_REPO_ROOT" -c core.quotePath=false diff --no-renames --ignore-submodules=none \
            --name-only "$base..HEAD" --)"; then
        echo "::warning title=Change filter::The diff against the base failed, so every job runs." >&2
        decide < /dev/null
        return
    fi
    if [ -z "$paths" ]; then
        echo "::warning title=Change filter::The change lists no path, so every job runs." >&2
    else
        # Each path stands after a bar: the runner reads a workflow command after the blanks at the start
        # of a line, so a file whose name starts with :: would be one.
        echo "Changed paths:" >&2
        printf '%s\n' "$paths" | sed 's/^/  | /' >&2
    fi
    decide <<< "$paths"
}

case "${1:-}" in
    --classify)
        [ "$#" -eq 3 ] || usage
        load_settings
        # An event that is not filtered reads no path.
        if is_filtered "$2" "$3"; then decide; else decide < /dev/null; fi
        ;;
    "" | -*) usage ;;
    *)
        [ "$#" -eq 3 ] || usage
        load_settings
        run_diff "$1" "$2" "$3"
        ;;
esac
