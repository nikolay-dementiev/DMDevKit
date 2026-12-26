#!/bin/bash
#
# Tells a CI workflow which jobs a change needs, so that a change of documents only does not use the
# runners of the jobs that build and test the code.
#
#   devkit ci-changes [--json] [--skip-proved <workflow>] <event> <base> <ref>
#   devkit ci-changes [--json] --classify <event> <ref> < <changed paths, one per line>
#   devkit ci-changes --check-workflow [<file>]
#   devkit ci-changes --check-retry-caller <file>
#   devkit ci-changes --check-pins <file>
#   devkit ci-changes --self-test [<case name>]
#
# It prints two lines, `light=run|skip` and `heavy=run|skip`, in the form that $GITHUB_OUTPUT takes:
# the light jobs of a workflow read the sources and the documents, the heavy ones build and test.
# --json, which must come first, prints one object instead, on one line:
#   {"schema":1,"command":"ci-changes","event":..,"ref":..,"reason":..,
#    "paths":[{"path":..,"class":"inert|document|code"}],"groups":{"light":..,"heavy":..},
#    "jobs":[{"name":..,"group":"light|heavy","decision":"run|skip"}]}
# reason is null when the paths decided, and else says why every job runs: "event-not-filtered",
# "base-unusable", "diff-failed" or "no-paths", with no path listed. A path is the line that was
# decided on: git puts a name with a quote, a backslash or a control character in its own quotes. jobs
# are those that CI_LIGHT_JOBS and CI_HEAVY_JOBS name. Under devkit --json (the variable DEVKIT_RESULT
# names a file) the two lines are printed as always and the object is written to that file, as the
# result of the command.
#
# A path is inert when no job reads it (.coderabbit.yaml); code when git quotes it, or when a directory
# of code holds it (Sources, Tests, Examples, Fixtures, Tools, Scripts, .github, in any case of the
# letters), whatever its name; a document when it is a Markdown file, the LICENSE or a file under
# Documentation, DocumentationAndBluePrints or .agents; and code otherwise: a path that no rule lists
# runs every job. A change of inert files alone skips both groups, a change of documents and inert files
# skips the heavy group, and any code runs both.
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
# clone (a new branch, a forced push whose old tip is not fetched) and a diff that fails. A decision from
# a diff writes the paths it decided on, or a warning for a fallback, to standard error. A log can show
# what is printed, and the runner reads ##[ there as a command: the listed paths have a blank in it, and
# the object of --json spells the bracket as an escape, which leaves the value as it was.
#
# --skip-proved <workflow> (only for a push to refs/heads/main, after the decision of the paths) lets that push skip a group
# that the pull request it merges has already proved: the merge commit has two parents, the first is <base>, its tree is the
# tree of the second parent H (the head of the pull request), no commit of main that H lacks would change that tree if merged
# with H (the walk stops at the first commit that H holds, and gives up after 50 merges), and the newest finished run of
# <workflow> for the event pull_request with H as its head, made in this repository and not in a fork, has every job of the
# group succeeded in its latest attempt (a matrix job is named `<job> (<cell>)`). Each group is proved alone, and the proof
# only lowers run to skip: any doubt, a failed call of the API included, leaves the answer as the paths gave it. The run of the
# pull request names its base in a step of the job `changes`, `- name: "Base branch: ${{ github.base_ref }}"` with
# `run: "true"`, which the proof reads from the jobs of that run: only exactly one such step that says `Base branch: main`
# proves, so a pull request that was opened against another branch and moved to main later proves nothing. The job needs
# `permissions: contents: read, actions: read` and `GH_TOKEN: ${{ github.token }}`. It does not see a main that was forced
# back to an older commit. The pull request that adopts the option can already be proved, because its run takes the workflow
# of the merge; a pull request whose last run is older than the adoption has no such step in it and proves nothing. With --json the object gets one more key, `"proof":{"run":<id|null>,"light":"<code>","heavy":"<code>"}`, where a
# code is `proved`, `not-needed` (the paths skipped it), `not-applicable` (not a push to main) or `unproved-<kind>`. The log
# and, when the runner names one, the page of the step summary say for each group why it was skipped or runs. A job that a push
# to main skips also skips its steps that run only on main (saving the tools cache, for example): a repository that adopts the
# option lists such steps and decides what happens to them. Without the option nothing changes.
#
# --check-workflow proves that a workflow (default: .github/workflows/ci.yml of the repository) asks
# the answer in every job. CI_LIGHT_JOBS and CI_HEAVY_JOBS of devkit.conf name the jobs of the two
# groups. Every job but `changes` is in exactly one of them and carries these two lines:
#       needs: changes
#       if: ${{ !cancelled() && needs.changes.outputs.<group> != 'skip' }}
# and `changes`, which is in neither, hands on under its `outputs:` both answers of one step, whose id
# is the one those outputs name. Lines are compared whole and at their indent, two spaces for the key of
# a job, so a comment, the condition of a step or another shape of the same YAML does not pass. A line
# under `jobs:` at two spaces that is not a plain key, or at column 0 that is not a plain top-level key,
# is a fault, because the check could not see the jobs behind it. The line `outputs:` alone may end in
# blanks or a comment, and `...`, which ends the document, ends the jobs.
# It also proves that the workflow has one key `concurrency:`, at the top, whose group holds
# `github.event_name == 'pull_request' && github.ref || github.run_id` (a run that is no pull request has a group of its own,
# because GitHub keeps one pending run for each group and drops the others) and whose `cancel-in-progress` is the test of a
# pull request. A workflow that runs `--skip-proved` must also give the job `changes` the two rights, the token, the step
# that names the base, as above, and a checkout with `fetch-depth: 0` (a shallow clone proves nothing, and nothing would show it).
# It then reads the other workflows of the same folder too: every job that calls this one with `uses: ./.github/workflows/`
# gives `contents: read` and `actions: read`, on the job or, when the job has no `permissions:`, at the top of its file,
# because a called workflow cannot hold more rights than its caller.
#
# --check-retry-caller proves that a workflow which calls ci-retry.yml of DMDevKit holds only what the call needs. It is a list
# of what is allowed, as the rules in lib/ci-retry-caller.awk say, and every other line is a fault: a caller has the top-level
# keys name, on, permissions and jobs in block form; the triggers are workflow_run (of the type completed) and pull_request with
# a paths filter; the permissions are exactly `actions: write` and `checks: read`; a job has only name, if, uses and with, and
# only calls ci-retry.yml pinned to 40 hexadecimal characters, with only the inputs of that workflow; no steps, no run, no
# secrets, no permissions of a job, no flow mapping, no quoted key. A job with `dry-run: false` has an `if:` that starts with
# `github.event_name == 'workflow_run' &&` and has no `||`, and no run-id. Exit 0 it holds, 1 a fault, 2 the file cannot be read.
#
# --self-test proves these decisions in repositories that it makes, one `ok:` or `FAIL:` line for each
# case. It reads no devkit.conf of the repository, and runs wherever run.sh does. A case name runs that case
# alone with the same line and status as in the full run; a name that no case has, or that two cases have, is status 2.
#
# --classify reads the paths from standard input: set pipefail when a command pipes them in, because a list that
# was cut short looks like a whole one. The errexit of the shell sees a command of devkit.conf that fails, but not
# a failing substitution behind export, readonly or local (assign first, then export), nor a failing [[ ]] or
# (( )) in the bash of macOS (3.2); a file that sets its own EXIT trap replaces the one that reports the failure.
# Keep devkit.conf to plain assignments.
#
# The object of --json has its own "schema": 1. Before 0.8.0 `devkit ci-changes --json` printed it alone; now
# --json is an option of devkit and the object is the `result` of the envelope. `run.sh ci-changes --json ...`
# and `devkit ci-changes -- --json ...` hand --json to this script and print the object alone.
#
# Needs no Swift: Bash, git and the usual tools of the system; the object of --json also needs iconv.
#
# Example:
#
#   printf 'README.md\n' | devkit ci-changes --classify pull_request refs/pull/1/merge
#   printf 'README.md\n' | devkit --json ci-changes --classify pull_request refs/pull/1/merge
#
# In a workflow job, with a checkout of the repository that holds the base commit, and DMDEVKIT set to the folder of
# the checkout of DMDevKit:
#
#   "$DMDEVKIT/Sources/devkit/Resources/run.sh" ci-changes "$EVENT" "$BASE" "$REF" >> "$GITHUB_OUTPUT"
#
# Exit codes: 0 decided, whatever the answer, the workflow holds or every case passed; 1 the workflow
# has a fault or a case failed; 2 wrong usage, a devkit.conf that is refused or has a command that
# fails, a check or a self-test that cannot be made, text for --json that is not valid UTF-8 (nothing is
# printed), or run outside devkit.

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
    echo "usage: devkit ci-changes [--json] [--skip-proved <workflow>] <event> <base> <ref> | [--json] --classify <event> <ref>" \
        "< <changed paths> | --check-workflow [<file>] | --check-retry-caller <file> | --check-pins <file> |" \
        "--self-test [<case name>]" >&2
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
    # A command of the file that fails ends the run, within the limits that lib/devkit-conf.sh names: a
    # setting that depends on it would be wrong, and a wrong pattern skips a job. What the file prints
    # must not reach standard output, which a workflow reads as the answer.
    trap 'echo "ci-changes: $DEVKIT_CONF did not load" >&2; exit 2' EXIT
    devkit_conf_load --errexit >&2
    trap - EXIT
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

# inert, document or code; the first rule that matches decides. A name that git quotes starts with a
# quote and so matches no directory: it is code before a pattern can take a source file out. A directory
# of code wins over the extension: a Markdown file under Sources is a DocC article, and .github holds the
# workflows. It is found in any case of its letters, because a file system that ignores case puts tests/
# into Tests/. It runs in a subshell, so the option it sets ends with it.
classify() {
    case "$1" in
        \"*) echo code; return ;;
        .coderabbit.yaml) echo inert; return ;;
    esac
    shopt -s nocasematch
    case "$1" in
        Sources/* | Tests/* | Examples/* | Fixtures/* | Tools/* | Scripts/* | .github/*) echo code; return ;;
    esac
    shopt -u nocasematch
    case "$1" in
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

# json_string <text>: sets JSON_STRING to the text as a JSON string. Bytes past ASCII go in as they are.
json_string() {
    local text="$1" out="" char="" index=0 mark='##[' escaped='##\u005b'
    case "$text" in
        *[\"\\]* | *[[:cntrl:]]*)
            while [ "$index" -lt "${#text}" ]; do
                char="${text:$index:1}"
                case "$char" in
                    \" | \\) out="$out\\$char" ;;
                    [[:cntrl:]])
                        printf -v char '\\u%04x' "'$char"
                        out="$out$char"
                        ;;
                    *) out="$out$char" ;;
                esac
                index=$((index + 1))
            done
            ;;
        *) out="$text" ;;
    esac
    out=${out//"$mark"/$escaped}
    JSON_STRING="\"$out\""
}

# decide, with the changed paths on standard input, one per line: sets LIGHT and HEAVY. Only an answer
# of inert or document, spelt as classify spells it, lowers the answer: any other word stands for
# code, so that a mistake in classify cannot skip a job. A list with no path runs every job.
decide() {
    local path="" class="" count=0 mode=inert
    while IFS= read -r path || [ -n "$path" ]; do
        [ -n "$path" ] || continue
        count=$((count + 1))
        class="$(classify "$path")"
        case "$class" in
            inert) ;;
            document) [ "$mode" = code ] || mode=document ;;
            *) mode=code ;;
        esac
        if [ "$OBJECT" -eq 1 ]; then
            json_string "$path"
            PATH_ENTRIES="$PATH_ENTRIES${PATH_ENTRIES:+,}{\"path\":$JSON_STRING,\"class\":\"$class\"}"
        fi
    done
    if [ "$count" -eq 0 ]; then
        mode=code
        REASON="${REASON:-no-paths}"
    fi
    case "$mode" in
        code) LIGHT=run HEAVY=run ;;
        document) LIGHT=run HEAVY=skip ;;
        *) LIGHT=skip HEAVY=skip ;;
    esac
}

# job_entries <group> <decision> [<job>...]: adds the jobs to JOB_ENTRIES.
job_entries() {
    local group="$1" decision="$2" job=""
    shift 2
    for job in "$@"; do
        json_string "$job"
        JOB_ENTRIES="$JOB_ENTRIES${JOB_ENTRIES:+,}{\"name\":$JSON_STRING,\"group\":\"$group\",\"decision\":\"$decision\"}"
    done
}

# report <event> <ref>: the answer, the only thing on standard output.
report() {
    if [ "$OBJECT" -eq 0 ]; then
        printf 'light=%s\nheavy=%s\n' "$LIGHT" "$HEAVY"
        return
    fi
    local object="" event="" ref="" reason=null
    json_string "$1"
    event="$JSON_STRING"
    json_string "$2"
    ref="$JSON_STRING"
    [ -z "$REASON" ] || reason="\"$REASON\""
    job_entries light "$LIGHT" ${CI_LIGHT_JOBS[@]+"${CI_LIGHT_JOBS[@]}"}
    job_entries heavy "$HEAVY" ${CI_HEAVY_JOBS[@]+"${CI_HEAVY_JOBS[@]}"}
    object="{\"schema\":1,\"command\":\"ci-changes\",\"event\":$event,\"ref\":$ref,\"reason\":$reason,"
    object="$object\"paths\":[$PATH_ENTRIES],\"groups\":{\"light\":\"$LIGHT\",\"heavy\":\"$HEAVY\"},"
    object="$object\"jobs\":[$JOB_ENTRIES]"
    if [ -n "$SKIP_PROVED" ]; then
        object="$object,\"proof\":{\"run\":${PROOF_RUN:-null},\"light\":\"$PROOF_LIGHT\",\"heavy\":\"$PROOF_HEAVY\"}"
    fi
    object="$object}"
    if ! is_utf8 "$object"; then
        echo "ci-changes: --json needs paths, an event and a ref in valid UTF-8, checked with iconv" >&2
        exit 2
    fi
    if [ -z "${DEVKIT_RESULT:-}" ]; then
        printf '%s\n' "$object"
        return
    fi
    # Under devkit --json the text stays what it always was and the object is the result of the command.
    printf 'light=%s\nheavy=%s\n' "$LIGHT" "$HEAVY"
    if ! printf '%s\n' "$object" > "$DEVKIT_RESULT"; then
        echo "ci-changes: the result file $DEVKIT_RESULT cannot be written" >&2
        exit 2
    fi
}

# is_utf8 <text>: whether it comes back the same through UTF-16. The iconv of macOS takes a code point
# past U+10FFFF, which no reader of JSON does, and cannot carry it there and back. The byte order is
# named, because without a name that iconv drops a byte order mark on the way back.
is_utf8() {
    local back=""
    back="$(printf '%s' "$1" | iconv -f UTF-8 -t UTF-16BE 2> /dev/null | iconv -f UTF-16BE -t UTF-8 2> /dev/null)" &&
        [ "$back" = "$1" ]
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

# run_diff <event> <base> <ref>
run_diff() {
    local event="$1" base="$2" ref="$3" paths=""
    # Two dots compare the tree of the base with the one of HEAD, so the change is listed whether or not
    # the base is an ancestor of HEAD: three dots list less after a forced push of main. --no-renames
    # lists both paths of a moved file, so a source file moved into Documentation is still a source
    # change; core.quotePath=false keeps a non-ASCII path as it is; a repository can ask git to leave
    # submodules out of a diff, and a moved submodule is a change of code.
    if ! is_filtered "$event" "$ref"; then
        REASON="event-not-filtered"
    elif ! is_commit_name "$base" ||
        ! git -C "$DEVKIT_REPO_ROOT" rev-parse --verify --quiet "$base^{commit}" > /dev/null; then
        REASON="base-unusable"
    elif ! paths="$(git -C "$DEVKIT_REPO_ROOT" -c core.quotePath=false diff --no-renames --ignore-submodules=none \
        --name-only "$base..HEAD" --)"; then
        REASON="diff-failed"
        paths=""
    fi
    case "$REASON" in
        base-unusable | diff-failed)
            echo "::warning title=Change filter::The diff against the base failed, so every job runs." >&2
            ;;
        "")
            if [ -z "$paths" ]; then
                echo "::warning title=Change filter::The change lists no path, so every job runs." >&2
            else
                # Each path stands after a bar: the runner reads a workflow command after the blanks at
                # the start of a line, so a file whose name starts with :: would be one.
                echo "Changed paths:" >&2
                printf '%s\n' "$paths" | sed -e 's/##\[/## [/g' -e 's/^/  | /' >&2
            fi
            ;;
    esac
    decide <<< "$paths"
    if [ -n "$SKIP_PROVED" ]; then
        # shellcheck source=SCRIPTDIR/lib/ci-changes-proof.sh
        . "$DEVKIT_RESOURCES/Scripts/lib/ci-changes-proof.sh"
        proof_apply "$SKIP_PROVED" "$event" "$ref" "$base"
    fi
    report "$event" "$ref"
}

# job_names <workflow>: the keys under jobs:, one per line. A line there that could hide a job, one at
# two spaces that is not a plain key or one at column 0 that is not a top-level key, is printed after a
# bar. A top-level key or the end of the document ends the jobs. The file is read from standard input,
# because awk takes a name with an '=' for an assignment.
job_names() {
    awk '/^jobs:/ { on = 1; next }
        on && /^[A-Za-z_][A-Za-z0-9_-]*:([ \t\r]|$)/ { exit }
        on && /^\.\.\.[ \t\r]*$/ { exit }
        on && /^[^ #\t\r]/ { print "|" $0; next }
        on && /^  [A-Za-z_][A-Za-z0-9_-]*:$/ { print substr($0, 3, length($0) - 3); next }
        on && /^  [^ #]/ { print "|" $0 }' < "$1"
}

# job_block <workflow> <job>: the lines under the key of the job, up to the next job or top-level key.
job_block() {
    awk -v key="  $2:" '/^jobs:/ { jobs = 1; next }
        jobs && /^[A-Za-z_][A-Za-z0-9_-]*:([ \t\r]|$)/ { exit }
        jobs && $0 == key { on = 1; next }
        on && /^  [^ #]/ { exit }
        on' < "$1"
}

# outputs_block <block of a job>: the lines under its `outputs:`, up to the next key of the job.
outputs_block() {
    awk '/^    outputs:([ \t]+#.*)?[ \t\r]*$/ { on = 1; next }
        on && !/^      / && !/^[ \t\r]*(#.*)?$/ { exit }
        on' <<< "$1"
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
    local workflow="$1" found="" job="" names=() group="" block="" outputs="" want="" id="" light=0 heavy=0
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
    ! is_listed changes ${CI_LIGHT_JOBS[@]+"${CI_LIGHT_JOBS[@]}"} ${CI_HEAVY_JOBS[@]+"${CI_HEAVY_JOBS[@]}"} ||
        echo "the job 'changes' is in a group; it gives the answers and asks for none"
    if ! is_listed changes ${names[@]+"${names[@]}"}; then
        echo "there is no job 'changes'"
        return
    fi
    block="$(job_block "$workflow" changes)" || return 2
    outputs="$(outputs_block "$block")" || return 2
    # The single quotes are meant: the pattern holds a literal \${{ that the shell must not expand.
    # shellcheck disable=SC2016
    id="$(sed -n 's/^      light: \${{ steps\.\([A-Za-z_][A-Za-z0-9_-]*\)\.outputs\.light }}$/\1/p' <<< "$outputs")" || return 2
    id="${id%%$'\n'*}"
    if [ -z "$id" ]; then
        echo "the job 'changes' does not carry the line \"      light: \${{ steps.<id>.outputs.light }}\" under outputs:"
        return
    fi
    want="      heavy: \${{ steps.$id.outputs.heavy }}"
    has_line "$outputs" "$want" || echo "the job 'changes' does not carry the line \"$want\" under outputs:"
    want="        id: $id"
    has_line "$block" "$want" || echo "the job 'changes' does not carry the line \"$want\""
}

# concurrency_faults <workflow>: one line for each way that the concurrency of the workflow can lose a run of main. GitHub
# keeps one pending run for each group and drops the others, so a group that main shares loses a pending run even when
# nothing is cancelled. The workflow has one key concurrency, at the top, whose group holds the test that gives a run that
# is no pull request the number of the run, and that cancels a run in progress for a pull request only. Status 2 when the
# file could not be read.
concurrency_faults() {
    local workflow="$1" keys="" count=0 key="" group="" cancel=""
    local fault="the concurrency group of the workflow is not one that gives a run that is no pull request a group of its own"
    local test_text="github.event_name == 'pull_request' && github.ref || github.run_id"
    # shellcheck disable=SC2016 # the text is the text of a workflow
    local cancel_text='cancel-in-progress: ${{ github.event_name == '"'pull_request'"' }}'
    keys="$(LC_ALL=C awk '/^[ \t]*#/ { next } /^[ \t]*concurrency:/ { print FNR ":" $0 }' < "$workflow")" || return 2
    [ -z "$keys" ] || count="$(grep -c '' <<< "$keys")"
    if [ "$count" -gt 1 ]; then
        echo "the workflow has $count concurrency keys, it needs one at the top"
        return
    fi
    key="${keys#*:}"
    if [ "$count" -eq 0 ] || [ "${key#concurrency:}" = "$key" ]; then
        echo "$fault"
        return
    fi
    group="$(LC_ALL=C awk '
        /^[ \t]*#/ { next }
        /^concurrency:/ { inside = 1; next }
        /^[^ \t]/ { inside = 0 }
        inside && /^  group:/ { print; exit }
    ' < "$workflow")" || return 2
    case "$group" in
        *"$test_text"*) ;;
        *) echo "$fault" ;;
    esac
    cancel="$(LC_ALL=C awk '
        /^[ \t]*#/ { next }
        /^concurrency:/ { inside = 1; next }
        /^[^ \t]/ { inside = 0 }
        inside && /^  cancel-in-progress:/ { print; exit }
    ' < "$workflow")" || return 2
    case "$cancel" in
        "  $cancel_text") ;;
        *) echo "the concurrency of the workflow does not carry the line \"  $cancel_text\"" ;;
    esac
}

# caller_faults <workflow>: a called workflow cannot hold more rights than the job that calls it, so for each job of
# another workflow of the same folder that calls this one, one line for each right of the proof that the job does not give:
# in its own `permissions:`, or at the top of its file when it has none. Lines are read at the indent of two spaces, and a
# call that is written in another shape is a fault. Status 2 when a file could not be read.
caller_faults() {
    local workflow="$1" folder="." name="" file=""
    name="${workflow##*/}"
    case "$workflow" in */*) folder="${workflow%/*}" ;; esac
    for file in "$folder"/*.yml "$folder"/*.yaml; do
        [ -f "$file" ] || continue
        [ ! "$file" -ef "$workflow" ] || continue
        [ -r "$file" ] || return 2
        LC_ALL=C awk -v called="./.github/workflows/$name" -v file="${file##*/}" -v name="$name" '
            function trimmed(text) { sub(/[ \t]+#.*$/, "", text); sub(/^[ \t]+/, "", text); sub(/[ \t]+$/, "", text); return text }
            function value(line) { sub(/^[^:]*:/, "", line); return trimmed(line) }
            function grant(line, at,    key, given) {
                key = trimmed(line); sub(/:.*/, "", key); given = value(line)
                if (given != "read" && given != "write") return
                if (key == "contents") has_contents[at] = 1
                if (key == "actions") has_actions[at] = 1
            }
            function everything(text, at) {
                if (text == "read-all" || text == "write-all") { has_contents[at] = 1; has_actions[at] = 1 }
            }
            /^[ \t]*(#.*)?$/ { next }
            index($0, called) { mentions++ }
            /^[^ \t]/ {
                jobs_block = ($0 ~ /^jobs:[ \t]*(#.*)?$/); top = ($0 ~ /^permissions:/); job = ""; own = 0
                if (top) everything(value($0), "top")
                next
            }
            top && /^  [^ ]/ { grant($0, "top"); next }
            jobs_block && /^  [^ ]/ { job = trimmed($0); sub(/:.*/, "", job); own = 0; next }
            jobs_block && job != "" && /^    [^ ]/ {
                own = 0
                if ($0 ~ /^    permissions:/) { declared[job] = 1; own = 1; everything(value($0), job) }
                if ($0 ~ /^    uses:/) {
                    uses = value($0); gsub(/["\047]/, "", uses)
                    if (uses == called) { calls[++count] = job; recognised++ }
                }
                next
            }
            jobs_block && own && /^      [^ ]/ { grant($0, job); next }
            END {
                for (i = 1; i <= count; i++) {
                    at = (calls[i] in declared) ? calls[i] : "top"
                    if (!has_contents[at])
                        printf "the job \047%s\047 of %s calls %s and does not give it \047contents: read\047, which --skip-proved needs\n", calls[i], file, name
                    if (!has_actions[at])
                        printf "the job \047%s\047 of %s calls %s and does not give it \047actions: read\047, which --skip-proved needs\n", calls[i], file, name
                }
                if (mentions > recognised)
                    printf "a line of %s names %s and cannot be read as the job of a call, so its rights are not checked\n", file, name
            }
        ' < "$file" || return 2
    done
}

# skip_proved_faults <workflow>: for a workflow that runs `--skip-proved`, one line for each thing that the proof reads
# and that the job changes does not give: the right to read the runs, the token, and the step that names the base of the
# run. Status 2 when the file could not be read.
skip_proved_faults() {
    local workflow="$1" uses="" block="" want="" after=""
    # shellcheck disable=SC2016 # the text is the text of a workflow
    local base='      - name: "Base branch: ${{ github.base_ref }}"'
    uses="$(LC_ALL=C awk '/^[ \t]*#/ { next } /--skip-proved/ { print "yes"; exit }' < "$workflow")" || return 2
    [ -n "$uses" ] || return 0
    caller_faults "$workflow" || return 2
    if ! block="$(job_block "$workflow" changes)"; then
        return 2
    fi
    [ -n "$block" ] || return 0
    for want in "      contents: read" "      actions: read" "$base"; do
        has_line "$block" "$want" || echo "the job 'changes' does not carry the line \"$want\" which --skip-proved needs"
    done
    if has_line "$block" "$base"; then
        after="$(grep -xF -A1 -- "$base" <<< "$block" | sed -n 2p)" || return 2
        [ "$after" = '        run: "true"' ] ||
            echo "the job 'changes' does not carry the line \"        run: \"true\"\" right after its step that names the base"
    fi
    # A shallow clone shows no parents, so the proof would never hold.
    has_line "$block" "          fetch-depth: 0" ||
        echo "the job 'changes' does not carry the line \"          fetch-depth: 0\" which --skip-proved needs"
    # shellcheck disable=SC2016 # the text is the text of a workflow
    want='GH_TOKEN: ${{ github.token }}'
    grep -qF -- "$want" <<< "$block" ||
        echo "the job 'changes' does not carry the line \"$want\" which --skip-proved needs"
}

# check_workflow <file>
check_workflow() {
    local workflow="$1" faults="" fault="" more="" proof_faults=""
    if [ "${#CI_LIGHT_JOBS[@]}" -eq 0 ] && [ "${#CI_HEAVY_JOBS[@]}" -eq 0 ]; then
        echo "ci-changes: devkit.conf sets no CI_LIGHT_JOBS and no CI_HEAVY_JOBS, so there is nothing to check" >&2
        exit 2
    fi
    if [ ! -f "$workflow" ] || [ ! -r "$workflow" ]; then
        echo "ci-changes: $workflow is not a file that can be read" >&2
        exit 2
    fi
    if ! faults="$(job_table_faults "$workflow")" ||
        ! more="$(concurrency_faults "$workflow")" || ! proof_faults="$(skip_proved_faults "$workflow")"; then
        echo "ci-changes: $workflow could not be checked" >&2
        exit 2
    fi
    faults="$faults${more:+${faults:+$'\n'}$more}${proof_faults:+${faults:+$'\n'}$proof_faults}"
    if [ -z "$faults" ]; then
        echo "ci-changes: every job of $workflow is in one group and asks for the answer of its group, and its concurrency keeps a run of main."
        return
    fi
    while IFS= read -r fault; do echo "ci-changes: $workflow: $fault" >&2; done <<< "$faults"
    exit 1
}

# check_retry_caller <file>
check_retry_caller() {
    local caller="$1" faults="" fault=""
    if [ ! -f "$caller" ] || [ ! -r "$caller" ]; then
        echo "ci-changes: $caller is not a file that can be read" >&2
        exit 2
    fi
    if ! faults="$(awk -f "$DEVKIT_RESOURCES/Scripts/lib/ci-retry-caller.awk" < "$caller")"; then
        echo "ci-changes: $caller could not be checked" >&2
        exit 2
    fi
    if [ -z "$faults" ]; then
        echo "ci-changes: $caller calls ci-retry.yml and holds nothing else: the two rights it needs and calls that are pinned."
        return
    fi
    while IFS= read -r fault; do echo "ci-changes: $caller: $fault" >&2; done <<< "$faults"
    exit 1
}

# check_pins <file>: every `uses:` of a reusable workflow of DMDevKit names ci-retry.yml or tag-on-main.yml and is pinned to a
# commit of 40 lowercase hexadecimal characters; a comment after the pin is allowed. A file with no such call is a fault too.
check_pins() {
    local file="$1" output="" faults="" calls="" fault=""
    if [ ! -f "$file" ] || [ ! -r "$file" ]; then
        echo "ci-changes: $file is not a file that can be read" >&2
        exit 2
    fi
    if ! output="$(LC_ALL=C awk '
        /^[ \t]*#/ { next }
        {
            line = $0
            sub(/\r$/, "", line)
            if (tolower(line) !~ /^[ \t-]*uses:[ \t]*["\047]?nikolay-dementiev\/dmdevkit\//) next
            value = line
            sub(/^[ \t-]*uses:[ \t]*["\047]?/, "", value)
            sub(/["\047]([ \t]+#.*)?$/, "", value)
            sub(/[ \t]+#.*$/, "", value)
            sub(/[ \t]+$/, "", value)
            calls++
            if (value !~ /^nikolay-dementiev\/DMDevKit\/\.github\/workflows\/(ci-retry|tag-on-main)\.yml@[0-9a-f]+$/ \
                || length(value) - index(value, "@") != 40) {
                print "the call \"" value "\" is not ci-retry.yml or tag-on-main.yml of DMDevKit pinned to 40 lowercase hexadecimal characters"
            }
        }
        END {
            if (calls == 0) print "there is no call of a reusable workflow of DMDevKit in the file"
            print "#calls " calls + 0
        }
    ' < "$file")"; then
        echo "ci-changes: $file could not be checked" >&2
        exit 2
    fi
    calls="$(sed -n 's/^#calls //p' <<< "$output")"
    faults="$(grep -v '^#calls ' <<< "$output" || true)"
    if [ -z "$faults" ]; then
        echo "ci-changes: $file has $calls calls of workflows of DMDevKit, each pinned to a commit."
        return
    fi
    while IFS= read -r fault; do echo "ci-changes: $file: $fault" >&2; done <<< "$faults"
    exit 1
}

JSON=0
if [ "${1:-}" = --json ]; then
    JSON=1
    shift
    # Only a decision has an object; any other option here is wrong usage.
    case "${1:-}" in
        --classify | --skip-proved) ;;
        -*) usage ;;
    esac
fi
# The option takes the name of the workflow file that ran the pull request, and goes with the three words of a diff.
SKIP_PROVED=""
if [ "${1:-}" = --skip-proved ]; then
    [ "$#" -eq 5 ] || usage
    case "$2" in
        "" | -* | *[!A-Za-z0-9._-]*) usage ;;
        *.yml | *.yaml) ;;
        *) usage ;;
    esac
    SKIP_PROVED="$2"
    shift 2
    case "$1" in
        -*) usage ;;
    esac
fi
# OBJECT: whether the decision is also described as an object, for --json or for the result file of devkit --json.
OBJECT=$JSON
[ -z "${DEVKIT_RESULT:-}" ] || OBJECT=1
# What decide and report read and write.
REASON="" LIGHT=run HEAVY=run PATH_ENTRIES="" JOB_ENTRIES="" JSON_STRING=""

case "${1:-}" in
    --check-workflow)
        [ "$#" -le 2 ] || usage
        load_settings
        check_workflow "${2:-$DEVKIT_REPO_ROOT/.github/workflows/ci.yml}"
        ;;
    --check-retry-caller)
        [ "$#" -eq 2 ] || usage
        check_retry_caller "$2"
        ;;
    --check-pins)
        [ "$#" -eq 2 ] || usage
        check_pins "$2"
        ;;
    --classify)
        [ "$#" -eq 3 ] || usage
        load_settings
        # An event that is not filtered reads no path.
        if is_filtered "$2" "$3"; then
            decide
        else
            REASON="event-not-filtered"
            decide < /dev/null
        fi
        report "$2" "$3"
        ;;
    --self-test)
        [ "$#" -le 2 ] || usage
        # shellcheck source=SCRIPTDIR/lib/ci-changes-self-test.sh
        . "$DEVKIT_RESOURCES/Scripts/lib/ci-changes-self-test.sh"
        self_test "${@:2}"
        ;;
    "" | -*) usage ;;
    *)
        [ "$#" -eq 3 ] || usage
        load_settings
        run_diff "$1" "$2" "$3"
        ;;
esac
