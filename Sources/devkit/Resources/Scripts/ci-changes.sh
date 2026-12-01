#!/bin/bash
#
# Tells a CI workflow which jobs a change needs, so that a change of documents only does not use the
# runners of the jobs that build and test the code.
#
#   devkit ci-changes <event> <base> <ref>
#   devkit ci-changes --classify <event> <ref> < <changed paths, one per line>
#   devkit ci-changes --check-workflow [<file>]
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
# --check-workflow proves that a workflow (default: .github/workflows/ci.yml of the repository) asks
# the answer in every job. CI_LIGHT_JOBS and CI_HEAVY_JOBS of devkit.conf name the jobs of the two
# groups. Every job but `changes` is in exactly one of them and carries these two lines:
#       needs: changes
#       if: ${{ !cancelled() && needs.changes.outputs.<group> != 'skip' }}
# and `changes` hands on both answers of one step, whose id is the one its outputs name. Lines are
# compared whole and at their indent, two spaces for the key of a job, so a comment, the condition of a
# step or another shape of the same YAML does not pass; a line at two spaces under `jobs:` that is not
# a plain key is a fault, because the check could not see the job behind it.
#
# Exit codes: 0 decided, whatever the answer, or the workflow holds; 1 the workflow has a fault; 2
# wrong usage, a devkit.conf that is refused, a check that cannot be made (no job list, no file), or
# run outside devkit.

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
    echo "usage: devkit ci-changes <event> <base> <ref> | --classify <event> <ref> < <changed paths> |" \
        "--check-workflow [<file>]" >&2
    exit 2
}

# The lists of devkit.conf are optional, and so is the file.
load_settings() {
    # A value of the environment is not a setting.
    CI_LIGHT_JOBS=()
    CI_HEAVY_JOBS=()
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

# job_names <workflow>: the keys under jobs:, one per line. A line there at two spaces that is not a
# plain key is printed after a bar. A top-level key ends the jobs; a line that starts with a tab or a
# carriage return is not one.
job_names() {
    awk '/^jobs:/ { on = 1; next }
        on && /^[^ #\t\r]/ { exit }
        on && /^  [A-Za-z_][A-Za-z0-9_-]*:$/ { print substr($0, 3, length($0) - 3); next }
        on && /^  [^ #]/ { print "|" $0 }' "$1"
}

# job_block <workflow> <job>: the lines under the key of the job, up to the next job or top-level key.
job_block() {
    awk -v key="  $2:" '/^jobs:/ { jobs = 1; next }
        jobs && /^[^ #\t\r]/ { exit }
        jobs && $0 == key { on = 1; next }
        on && /^  [^ #]/ { exit }
        on' "$1"
}

# has_line <text> <line>
has_line() {
    grep -qxF -- "$2" <<< "$1"
}

# is_listed <name> [<name of the list>...]
is_listed() {
    local wanted="$1" name=""
    shift
    for name in "$@"; do
        [ "$name" != "$wanted" ] || return 0
    done
    return 1
}

# job_table_faults <workflow>: one line for each way that a job can run unfiltered, skip without a
# reason or read the wrong group. Status 2 when the file could not be read through: errexit is off in a
# function whose status is asked, so each tool is checked by name.
job_table_faults() {
    local workflow="$1" found="" job="" names=() group="" block="" want="" id="" light=0 heavy=0
    found="$(job_names "$workflow")" || return 2
    while IFS= read -r job; do
        case "$job" in
            "") ;;
            "|"*) echo "the line \"${job#|}\" under jobs is not the key of a job" ;;
            *) names+=("$job") ;;
        esac
    done <<< "$found"
    for job in ${names[@]+"${names[@]}"}; do
        [ "$job" != changes ] || continue
        light=0
        heavy=0
        ! is_listed "$job" ${CI_LIGHT_JOBS[@]+"${CI_LIGHT_JOBS[@]}"} || light=1
        ! is_listed "$job" ${CI_HEAVY_JOBS[@]+"${CI_HEAVY_JOBS[@]}"} || heavy=1
        case "$light$heavy" in
            10) group=light ;;
            01) group=heavy ;;
            00) echo "the job '$job' is in neither group"; continue ;;
            *) echo "the job '$job' is in both groups"; continue ;;
        esac
        block="$(job_block "$workflow" "$job")" || return 2
        for want in "    needs: changes" "    if: \${{ !cancelled() && needs.changes.outputs.$group != 'skip' }}"; do
            has_line "$block" "$want" || echo "the job '$job' does not carry the line \"$want\""
        done
    done
    for job in ${CI_LIGHT_JOBS[@]+"${CI_LIGHT_JOBS[@]}"} ${CI_HEAVY_JOBS[@]+"${CI_HEAVY_JOBS[@]}"}; do
        is_listed "$job" ${names[@]+"${names[@]}"} || echo "'$job' is in a group but is not a job"
    done
    if ! is_listed changes ${names[@]+"${names[@]}"}; then
        echo "there is no job 'changes'"
        return
    fi
    block="$(job_block "$workflow" changes)" || return 2
    id="$(sed -n 's/^      light: \${{ steps\.\([A-Za-z_][A-Za-z0-9_-]*\)\.outputs\.light }}$/\1/p' <<< "$block")" || return 2
    id="${id%%$'\n'*}"
    if [ -z "$id" ]; then
        echo "the job 'changes' does not carry the line \"      light: \${{ steps.<id>.outputs.light }}\""
        return
    fi
    for want in "      heavy: \${{ steps.$id.outputs.heavy }}" "        id: $id"; do
        has_line "$block" "$want" || echo "the job 'changes' does not carry the line \"$want\""
    done
}

# check_workflow <file>
check_workflow() {
    local workflow="$1" faults="" fault=""
    if [ "${#CI_LIGHT_JOBS[@]}" -eq 0 ] && [ "${#CI_HEAVY_JOBS[@]}" -eq 0 ]; then
        echo "ci-changes: devkit.conf sets no CI_LIGHT_JOBS and no CI_HEAVY_JOBS, so there is nothing to check" >&2
        exit 2
    fi
    if [ ! -f "$workflow" ] || [ ! -r "$workflow" ]; then
        echo "ci-changes: $workflow is not a file that can be read" >&2
        exit 2
    fi
    if ! faults="$(job_table_faults "$workflow")"; then
        echo "ci-changes: $workflow could not be checked" >&2
        exit 2
    fi
    if [ -z "$faults" ]; then
        echo "ci-changes: every job of $workflow is in one group and asks for the answer of its group."
        return
    fi
    while IFS= read -r fault; do echo "ci-changes: $workflow: $fault" >&2; done <<< "$faults"
    exit 1
}

case "${1:-}" in
    --check-workflow)
        [ "$#" -le 2 ] || usage
        load_settings
        check_workflow "${2:-$DEVKIT_REPO_ROOT/.github/workflows/ci.yml}"
        ;;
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
