# shellcheck shell=bash
#
# The cases of `ci-changes --self-test`, which Scripts/ci-changes.sh reads in. Each case runs
# `run.sh ci-changes` in a repository that the self-test makes, so what is proved is the command as a
# job runs it, with the settings of that repository only. It needs Bash, git and the usual tools of
# the system: no Swift, no Python, no jq.
#
# Output: one `ok: <case>` or `FAIL: <case>` line for each case, then the count. Status 0 all passed,
# 1 a case failed, 2 the self-test could not run to its end.

# shellcheck source=SCRIPTDIR/ci-changes-proof-self-test.sh
. "$DEVKIT_RESOURCES/Scripts/lib/ci-changes-proof-self-test.sh"

ST_DIR="" ST_DONE=0 ST_TOTAL=0 ST_FAILED=0 ST_OUT="" ST_LOG="" ST_STATUS=0 ST_BASE=""
# The case of one named run, whether one was asked for, the case that is now being made (and whether it is skipped), and
# the names seen so far, one on each line.
ST_ONLY="" ST_FILTER=0 ST_CUR="" ST_SKIP=0 ST_NAMES=""

# What a decision answers, after its status.
ST_BOTH="0 light=run heavy=run"
ST_DOCS="0 light=run heavy=skip"
ST_NONE="0 light=skip heavy=skip"

# The EXIT trap: a command of the preparation that fails ends the script, and that is status 2.
st_end() {
    [ -z "$ST_DIR" ] || rm -rf "$ST_DIR"
    if [ "$ST_DONE" -ne 1 ]; then
        echo "ci-changes: the self-test could not run to its end" >&2
        exit 2
    fi
}

# st_fail <message>: the self-test cannot go on, which is status 2 and not a failed case.
st_fail() {
    echo "ci-changes: self-test: $1" >&2
    ST_DONE=1
    exit 2
}

# st_case <case>: every case begins here. A name that two cases have would let a named run stand for either of them,
# so the names are checked in every run. A case that is not the one asked for is skipped: its run and its verdict do
# nothing, while the setup between cases still happens, as the next case may stand on it.
st_case() {
    if grep -q -x -F -- "$1" <<< "$ST_NAMES"; then
        st_fail "two cases are named '$1'"
    fi
    ST_NAMES="$ST_NAMES$1"$'\n'
    ST_CUR="$1"
    ST_SKIP=0
    if [ "$ST_FILTER" -eq 1 ] && [ "$1" != "$ST_ONLY" ]; then
        ST_SKIP=1
    fi
}

# st_verdict <case> <expected> <actual>
st_verdict() {
    [ "$1" = "$ST_CUR" ] || st_fail "a verdict for '$1' while the case is '$ST_CUR'"
    [ "$ST_SKIP" -eq 0 ] || return 0
    ST_TOTAL=$((ST_TOTAL + 1))
    if [ "$2" = "$3" ]; then
        echo "ok: $1"
        return
    fi
    ST_FAILED=$((ST_FAILED + 1))
    printf 'FAIL: %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3" >&2
}

# st_repository <name>: an empty repository in the folder of the self-test, on the branch main.
st_repository() {
    local setting=""
    git init -q "$ST_DIR/$1"
    git -C "$ST_DIR/$1" symbolic-ref HEAD refs/heads/main
    # The last two are what a clone can be set to: the command must not depend on them.
    for setting in user.name=self-test user.email=self-test@example.invalid commit.gpgsign=false \
        core.hooksPath=/dev/null core.quotePath=true diff.renames=true; do
        git -C "$ST_DIR/$1" config "${setting%%=*}" "${setting#*=}"
    done
}

# st_run <repository> [<argument>...]: ci-changes there through run.sh, with the file `input` on
# standard input. Sets ST_STATUS, ST_OUT and ST_LOG.
st_run() {
    local repository="$1"
    shift
    [ "$ST_SKIP" -eq 0 ] || return 0
    ST_STATUS=0
    (cd -- "$ST_DIR/$repository" && "$DEVKIT_RESOURCES/run.sh" ci-changes "$@") \
        < "$ST_DIR/input" > "$ST_DIR/out" 2> "$ST_DIR/log" || ST_STATUS=$?
    ST_OUT="$(cat "$ST_DIR/out")"
    ST_LOG="$(cat "$ST_DIR/log")"
}

# st_answer: the status and the output of the last run, on one line.
st_answer() {
    local joined=""
    joined=${ST_OUT//$'\n'/ }
    printf '%s %s' "$ST_STATUS" "$joined"
}

# st_classify <case> <expected> <repository> <event> <ref> [<path>...]
st_classify() {
    local name="$1" expected="$2" repository="$3" event="$4" ref="$5"
    shift 5
    st_case "$name"
    printf '%s\n' "$@" > "$ST_DIR/input"
    st_run "$repository" --classify "$event" "$ref"
    st_verdict "$name" "$expected" "$(st_answer)"
    : > "$ST_DIR/input"
}

# st_paths <case> <expected> [<path>...]: the paths of a pull request, with no devkit.conf.
st_paths() {
    local name="$1" expected="$2"
    shift 2
    st_classify "$name" "$expected" plain pull_request refs/pull/1/merge "$@"
}

st_classes() {
    local path="" source=Sources/X/X.swift inert=.coderabbit.yaml
    # A Markdown file under a directory of code proves the rule of that directory.
    for path in "$source" Tests/XTests/XTests.swift Examples/App/App.swift Fixtures/API/public.txt \
        Scripts/lint.sh Tools/Package.swift Package.swift .github/workflows/ci.yml Sources/NOTES.md \
        Tests/NOTES.md Examples/NOTES.md Fixtures/NOTES.md Tools/NOTES.md Scripts/NOTES.md \
        .github/NOTES.md new/dir/x.bin '"Documentation/caf\303\251.md"' tests/XTests/NOTES.md \
        .GitHub/NOTES.md; do
        st_paths "$path alone runs both groups" "$ST_BOTH" "$path"
    done
    for path in README.md CHANGELOG.md LICENSE Documentation/Review/README.md Documentation/Images/modes.jpeg \
        DocumentationAndBluePrints/plan.pdf .agents/skills/x/SKILL.md "My Docs/a b.md"; do
        st_paths "$path alone skips the heavy group" "$ST_DOCS" "$path"
    done
    st_paths "a document and a Swift file run both groups" "$ST_BOTH" README.md "$source"
    st_paths "a Swift file and a document run both groups" "$ST_BOTH" "$source" README.md
    st_paths "a document and a path that no rule lists run both groups" "$ST_BOTH" README.md new/dir/x.bin
    st_paths "a blank line is not a path" "$ST_DOCS" "" README.md ""
    st_paths "a list with no path runs both groups" "$ST_BOTH"
    st_paths "the inert file alone skips both groups" "$ST_NONE" "$inert"
    st_paths "the inert file and a document skip the heavy group" "$ST_DOCS" "$inert" README.md
    st_paths "a document and the inert file skip the heavy group" "$ST_DOCS" README.md "$inert"
    st_paths "the inert file and a Swift file run both groups" "$ST_BOTH" "$inert" "$source"
    st_paths "a Swift file and the inert file run both groups" "$ST_BOTH" "$source" "$inert"
    st_paths "the inert file and a path that no rule lists run both groups" "$ST_BOTH" "$inert" new/dir/x.bin
    for path in .coderabbit.yml .coderabbit.yaml.bak docs/.coderabbit.yaml; do
        st_paths "$path is not the inert file, so it runs both groups" "$ST_BOTH" "$path"
    done
    st_case "a last path with no line break after it is read"
    printf 'README.md' > "$ST_DIR/input"
    st_run plain --classify pull_request refs/pull/1/merge
    st_verdict "a last path with no line break after it is read" "$ST_DOCS" "$(st_answer)"
    : > "$ST_DIR/input"
}

st_events() {
    local event="" ref=""
    # A scheduled run is on refs/heads/main too, so the event decides before the ref does.
    for event in schedule workflow_dispatch workflow_call; do
        st_classify "$event on main with a document runs both groups" "$ST_BOTH" plain "$event" \
            refs/heads/main README.md
    done
    st_classify "a push to main with a document skips the heavy group" "$ST_DOCS" plain push \
        refs/heads/main README.md
    st_classify "a push to main with the inert file skips both groups" "$ST_NONE" plain push \
        refs/heads/main .coderabbit.yaml
    st_classify "a push to main with a Swift file runs both groups" "$ST_BOTH" plain push \
        refs/heads/main Sources/X/X.swift
    for ref in refs/heads/feature/x refs/heads/feature/main refs/heads/main2 refs/heads/mainline \
        refs/tags/v1.2.3 refs/tags/main ""; do
        st_classify "a push to ${ref:-an empty ref} runs both groups" "$ST_BOTH" plain push "$ref" README.md
    done
    st_classify "a ref that is only the word main runs both groups" "$ST_BOTH" plain push main README.md
}

# st_added <case> <expected> <path>
st_added() {
    st_classify "$1" "$2" added pull_request refs/pull/1/merge "$3"
}

st_added_paths() {
    st_repository added
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_DOCUMENT_PATHS=('docs/*' 'Sources/*' 'both/*')" \
        "CI_INERT_PATHS=('assets/*' '*.md' 'both/*' '*quoted/*')" > "$ST_DIR/added/devkit.conf"
    st_added "an added document pattern lowers a path that was code" "$ST_DOCS" docs/guide.html
    st_added "an added inert pattern lowers a path that was code" "$ST_NONE" assets/logo.png
    st_added "an added pattern takes no file out of a directory of code" "$ST_BOTH" Sources/X/X.swift
    st_added "an added inert pattern takes nothing from a default document" "$ST_DOCS" README.md
    st_added "a path that both added lists match is a document" "$ST_DOCS" both/x.bin
    st_added "a path that no added pattern matches is still code" "$ST_BOTH" other/x.bin
    st_added "a name that git quotes runs both groups, whatever an added pattern says" "$ST_BOTH" \
        '"Sources/quoted/a\tb.swift"'
    echo "BOGUS=1" > "$ST_DIR/added/devkit.conf"
    st_added "a devkit.conf that is refused is status 2" "2 " README.md
    printf '%s\n' DEVKIT_CONF_VERSION=1 false "CI_INERT_PATHS=('*')" > "$ST_DIR/added/devkit.conf"
    st_added "a devkit.conf with a command that fails is status 2" "2 " Package.swift
    # shellcheck disable=SC2016 # the lines are code of the file
    printf '%s\n' DEVKIT_CONF_VERSION=1 'RULES="$(cat missing-file)"' 'CI_INERT_PATHS=("${RULES}*")' \
        > "$ST_DIR/added/devkit.conf"
    st_added "a devkit.conf with a substitution that fails is status 2" "2 " Package.swift
    printf '%s\n' DEVKIT_CONF_VERSION=1 "exit 0" > "$ST_DIR/added/devkit.conf"
    st_added "a devkit.conf that ends the shell is status 2" "2 " Package.swift
}

st_usage() {
    local arguments=""
    for arguments in "" "push abc" "a b c d" "--bogus" "--classify push"; do
        st_case "'ci-changes $arguments' is wrong usage"
        # shellcheck disable=SC2086 # the words of the case are the arguments
        st_run plain $arguments
        st_verdict "'ci-changes $arguments' is wrong usage" "2 " "$(st_answer)"
    done
}

# st_commit <repository>: commits everything that its folder holds.
st_commit() {
    git -C "$ST_DIR/$1" add -A
    git -C "$ST_DIR/$1" commit -q -m change
}

# st_change <path> <content>: the head of `work` becomes one commit on top of the base that writes it.
st_change() {
    git -C "$ST_DIR/work" checkout -q -B scratch "$ST_BASE"
    mkdir -p "$(dirname -- "$ST_DIR/work/$1")"
    printf '%s\n' "$2" > "$ST_DIR/work/$1"
    st_commit work
}

# st_diff <case> <expected> <event> <base> <ref> [<repository>]
st_diff() {
    st_case "$1"
    st_run "${6:-work}" "$3" "$4" "$5"
    st_verdict "$1" "$2" "$(st_answer)"
}

# st_logged <case> <yes|no> <text> <event> <base> <ref> [<repository>]: whether the log of a run of its own, with the
# arguments of a diff, holds the text. A case never reads what an earlier one left, so a named run can ask for it alone.
st_logged() {
    local found=no
    st_case "$1"
    st_run "${7:-work}" "$4" "$5" "$6"
    case "$ST_LOG" in
        *"$3"*) found=yes ;;
    esac
    st_verdict "$1" "$2" "$found"
}

st_real_diff() {
    local main=refs/heads/main head="" tree="" base="" name=""
    st_repository work
    mkdir -p "$ST_DIR/work/Sources" "$ST_DIR/work/Documentation"
    echo "let a = 1" > "$ST_DIR/work/Sources/A.swift"
    echo "text" > "$ST_DIR/work/README.md"
    echo "text" > "$ST_DIR/work/.coderabbit.yaml"
    st_commit work
    ST_BASE="$(git -C "$ST_DIR/work" rev-parse HEAD)"
    tree="$(git -C "$ST_DIR/work" rev-parse 'HEAD^{tree}')"
    st_change README.md changed
    head="$(git -C "$ST_DIR/work" rev-parse HEAD)"
    st_diff "a pull request that changes a document skips the heavy group" "$ST_DOCS" pull_request \
        "$ST_BASE" refs/pull/1/merge
    st_logged "a decision from a usable base is no warning" no "::warning" pull_request "$ST_BASE" refs/pull/1/merge
    st_diff "a push to main that changes a document skips the heavy group" "$ST_DOCS" push "$ST_BASE" "$main"
    st_diff "a push to another branch with a base runs both groups" "$ST_BOTH" push "$ST_BASE" refs/heads/x
    st_diff "a push of a tag with a base runs both groups" "$ST_BOTH" push "$ST_BASE" refs/tags/v1.0.0
    st_diff "a scheduled run on main with a base runs both groups" "$ST_BOTH" schedule "$ST_BASE" "$main"
    st_diff "a base that is not in the clone runs both groups" "$ST_BOTH" push \
        1111111111111111111111111111111111111111 "$main"
    st_logged "a base that is not usable is a warning" yes "::warning" push \
        1111111111111111111111111111111111111111 "$main"
    st_diff "a base of zeros, a new branch, runs both groups" "$ST_BOTH" push \
        0000000000000000000000000000000000000000 "$main"
    st_diff "a base that is a tree and not a commit runs both groups" "$ST_BOTH" push "$tree" "$main"
    st_diff "a base that is a branch name runs both groups" "$ST_BOTH" push main "$main"
    st_diff "a base that is a short commit name runs both groups" "$ST_BOTH" push "${ST_BASE%??????????}" "$main"
    st_diff "an empty base runs both groups" "$ST_BOTH" push "" "$main"
    st_diff "a base that is an option runs both groups" "$ST_BOTH" push "--output=$ST_DIR/written" "$main"
    st_case "a base that is an option writes no file"
    st_run work push "--output=$ST_DIR/written" "$main"
    name=no
    [ ! -e "$ST_DIR/written" ] && [ ! -e "$ST_DIR/written..HEAD" ] || name=yes
    st_verdict "a base that is an option writes no file" no "$name"
    st_diff "a change that lists no path runs both groups" "$ST_BOTH" push "$head" "$main"
    st_logged "a change that lists no path is a warning" yes "::warning" push "$head" "$main"
    st_change .coderabbit.yaml changed
    st_diff "a push to main that changes the inert file alone skips both groups" "$ST_NONE" push "$ST_BASE" "$main"
    st_change Sources/A.swift "let a = 2"
    base="$(git -C "$ST_DIR/work" rev-parse HEAD)"
    st_diff "a push to main that changes a source file runs both groups" "$ST_BOTH" push "$ST_BASE" "$main"
    # The old tip of main had a source change that the new one does not: the trees differ in it.
    st_change README.md changed
    st_diff "a forced push of main that drops a source change runs both groups" "$ST_BOTH" push "$base" "$main"
    git -C "$ST_DIR/work" checkout -q -B scratch "$ST_BASE"
    git -C "$ST_DIR/work" mv Sources/A.swift Documentation/A.md
    st_commit work
    st_diff "a source file moved into Documentation runs both groups" "$ST_BOTH" push "$ST_BASE" "$main"
    name="Documentation/R$(printf '\303\251')sum$(printf '\303\251').md"
    st_change "$name" text
    st_diff "a document with a non-ASCII name skips the heavy group" "$ST_DOCS" push "$ST_BASE" "$main"
    # The runner reads a workflow command after the blanks at the start of a line.
    st_change "::notice::x.md" text
    st_diff "a document whose name starts with :: skips the heavy group" "$ST_DOCS" push "$ST_BASE" "$main"
    st_logged "the log lists a name that starts with :: after a bar" yes "  | ::notice::x.md" push "$ST_BASE" "$main"
    st_case "no line of that log is a workflow command"
    st_run work push "$ST_BASE" "$main"
    name=no
    ! grep -qE '^[[:space:]]*::' "$ST_DIR/log" || name=yes
    st_verdict "no line of that log is a workflow command" no "$name"
    st_change "docs/##[error]x.md" text
    st_diff "a document with the mark of a command in its name skips the heavy group" "$ST_DOCS" push \
        "$ST_BASE" "$main"
    st_logged "the log parts the two marks of such a name" no "##[" push "$ST_BASE" "$main"
}

# A repository can ask git to leave submodules out of a diff; a moved submodule is a change of code.
st_submodule() {
    local base=""
    st_repository modules
    git -C "$ST_DIR/modules" update-index --add --cacheinfo \
        160000,1111111111111111111111111111111111111111,Dependency
    git -C "$ST_DIR/modules" commit -q -m base
    base="$(git -C "$ST_DIR/modules" rev-parse HEAD)"
    git -C "$ST_DIR/modules" update-index --cacheinfo 160000,2222222222222222222222222222222222222222,Dependency
    git -C "$ST_DIR/modules" commit -q -m moved
    git -C "$ST_DIR/modules" config diff.ignoreSubmodules all
    st_diff "a moved submodule runs both groups" "$ST_BOTH" push "$base" refs/heads/main modules
}

# A git that fails on diff alone, in front of the real one.
st_failing_diff() {
    local before="$PATH" head=""
    head="$(git -C "$ST_DIR/work" rev-parse HEAD)"
    ST_REAL_GIT="$(command -v git)"
    export ST_REAL_GIT
    mkdir "$ST_DIR/shim"
    # shellcheck disable=SC2016 # the shim expands these, not this script
    printf '%s\n' '#!/bin/sh' 'for word in "$@"; do [ "$word" != diff ] || exit 128; done' \
        'exec "$ST_REAL_GIT" "$@"' > "$ST_DIR/shim/git"
    chmod +x "$ST_DIR/shim/git"
    PATH="$ST_DIR/shim:$PATH"
    st_diff "a diff that fails runs both groups" "$ST_BOTH" push "$head" refs/heads/main
    st_logged "a diff that fails is a warning" yes "::warning" push "$head" refs/heads/main
    st_object "the object names a diff that failed" diff-failed push "$head" refs/heads/main
    PATH="$before"
}

# st_object <case> <reason> <event> <base> <ref>: the object of a decision of `work`, which has no
# job list, that runs every job.
st_object() {
    local want=""
    st_case "$1"
    printf -v want '0 {"schema":1,"command":"ci-changes","event":"%s","ref":"%s","reason":"%s",%s' \
        "$3" "$5" "$2" '"paths":[],"groups":{"light":"run","heavy":"run"},"jobs":[]}'
    st_run work --json "$3" "$4" "$5"
    st_verdict "$1" "$want" "$(st_answer)"
}

st_json() {
    local main=refs/heads/main zero=0000000000000000000000000000000000000000 head="" want=""
    head="$(git -C "$ST_DIR/work" rev-parse HEAD)"
    st_object "the object names an event that is not filtered" event-not-filtered schedule "$head" "$main"
    st_object "the object names a base that is not usable" base-unusable push "$zero" "$main"
    st_object "the object names a change with no path" no-paths push "$head" "$main"
    st_repository jobs
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_LIGHT_JOBS=(lint)" "CI_HEAVY_JOBS=(test)" > "$ST_DIR/jobs/devkit.conf"
    want='0 {"schema":1,"command":"ci-changes","event":"pull_request","ref":"a\"b","reason":null,"paths":['
    want="$want"'{"path":"say \"hi\"\\\u0009.md","class":"document"},{"path":".coderabbit.yaml","class":"inert"}],'
    want="$want"'"groups":{"light":"run","heavy":"skip"},"jobs":[{"name":"lint","group":"light","decision":"run"},'
    want="$want"'{"name":"test","group":"heavy","decision":"skip"}]}'
    printf '%s\n' "$(printf 'say "hi"\\\t.md')" .coderabbit.yaml > "$ST_DIR/input"
    st_case "the object escapes text and lists each path and job"
    st_run jobs --json --classify pull_request 'a"b'
    st_verdict "the object escapes text and lists each path and job" "$want" "$(st_answer)"
    printf 'a\377.md\n' > "$ST_DIR/input"
    st_case "a path that is not UTF-8 gives no object"
    st_run jobs --json --classify pull_request ref
    st_verdict "a path that is not UTF-8 gives no object" "2 " "$(st_answer)"
    printf 'a\364\220\200\200.md\n' > "$ST_DIR/input"
    st_case "a code point past the last one gives no object"
    st_run jobs --json --classify pull_request ref
    st_verdict "a code point past the last one gives no object" "2 " "$(st_answer)"
    printf 'a\357\273\277.md\n' > "$ST_DIR/input"
    st_case "a path with a byte order mark gives an object"
    st_run jobs --json --classify pull_request ref
    st_verdict "a path with a byte order mark gives an object" 0 "$ST_STATUS"
    : > "$ST_DIR/input"
}

# st_check <case> <status> <text>: the check of faulty.yml ends with the status and says the text.
st_check() {
    local said=no
    st_run jobs --check-workflow faulty.yml
    case "$ST_OUT$ST_LOG" in
        *"$3"*) said=yes ;;
    esac
    st_verdict "$1" "$2 yes" "$ST_STATUS $said"
}

# st_edit <case> <sed script> <fault>: a copy of the good workflow with one change has the fault.
st_edit() {
    st_case "$1"
    sed -e "$2" "$ST_DIR/jobs/good.yml" > "$ST_DIR/jobs/faulty.yml"
    if cmp -s "$ST_DIR/jobs/good.yml" "$ST_DIR/jobs/faulty.yml"; then
        st_verdict "$1" "a changed workflow" "the change did not apply"
        return
    fi
    st_check "$1" 1 "$3"
}

# st_append <case> <status> <text> <line>...: the same for lines added at the end.
st_append() {
    local name="$1" status="$2" text="$3"
    shift 3
    st_case "$name"
    cp "$ST_DIR/jobs/good.yml" "$ST_DIR/jobs/faulty.yml"
    printf '%s\n' "$@" >> "$ST_DIR/jobs/faulty.yml"
    st_check "$name" "$status" "$text"
}

# st_variant <case> <status> <text> <sed script> [<workflow>]: a copy of the good workflow (or of another one that is
# in the folder) with the change that the script makes is checked, and the check ends with the status and says the text.
st_variant() {
    st_case "$1"
    sed -e "$4" "$ST_DIR/jobs/${5:-good.yml}" > "$ST_DIR/jobs/faulty.yml"
    st_check "$1" "$2" "$3"
}

# A run that is no pull request has a concurrency group of its own: GitHub keeps one pending run for each group and
# drops the others, so a group that main shares would lose a pending run of main even when nothing is cancelled.
# The group may begin with the name of the workflow.
st_concurrency() {
    local fault="the concurrency group of the workflow is not one that gives a run that is no pull request a group of its own"
    local group="  group: ci-\${{ github.event_name == 'pull_request' \&\& github.ref || github.run_id }}"
    # shellcheck disable=SC2016 # the scripts of sed hold the text of a workflow
    {
        st_variant "a group that begins with the name of the workflow passes" 0 "$1" \
            's#^  group: ci-#  group: ci-${{ github.workflow }}-#'
        st_variant "a group of the ref alone is found" 1 "$fault" 's#^  group: .*#  group: ci-${{ github.ref }}#'
        st_variant "a group of the workflow and the ref is found" 1 "$fault" \
            's#^  group: .*#  group: ci-${{ github.workflow }}-${{ github.ref }}#'
        st_variant "a workflow with no concurrency is found" 1 "$fault" '/^concurrency:$/,/^  cancel-in-progress/ d'
        st_variant "a second concurrency key, in a job, is found" 1 "has 2 concurrency keys" \
            's#^  lint:$#  lint:\
    concurrency: other#'
        st_variant "the accepted group in a comment is no group" 1 "$fault" \
            "s#^  group: .*#  \# $group\\
  group: other#"
    }
}

st_workflow() {
    # The lines of the jobs of one group, from lint to the next job.
    local lint='/^  lint:$/,/^  test:$/' passes="is in one group"
    cat > "$ST_DIR/jobs/good.yml" << 'YAML'
name: CI
on: [push, pull_request]
concurrency:
  group: ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
jobs:
  changes:
    runs-on: ubuntu-24.04
    outputs:
      light: ${{ steps.filter.outputs.light }}
      heavy: ${{ steps.filter.outputs.heavy }}
    steps:
      - name: Decide
        id: filter
        run: echo decide
  lint:
    needs: changes
    if: ${{ !cancelled() && needs.changes.outputs.light != 'skip' }}
    runs-on: ubuntu-24.04
  test:
    needs: changes
    if: ${{ !cancelled() && needs.changes.outputs.heavy != 'skip' }}
    runs-on: ubuntu-24.04
YAML
    st_append "a workflow whose jobs ask for their group passes" 0 "$passes" ""
    st_append "a key after the jobs is not a job" 0 "$passes" "env:" "  other: value"
    st_edit "a job without its needs line is found" "$lint { /^    needs: changes\$/ d; }" \
        "the job 'lint' does not carry the line \"    needs: changes\""
    st_edit "a job with its condition in a comment is found" "$lint s/^    if: /    # if: /" \
        "the job 'lint' does not carry the line \"    if: "
    st_edit "a job with its condition at the indent of a step is found" "$lint s/^    if: /        if: /" \
        "the job 'lint' does not carry the line \"    if: "
    st_edit "a job that asks for the other group is found" "$lint s/outputs\\.light != /outputs.heavy != /" \
        "the job 'lint' does not carry the line \"    if: \${{ !cancelled() && needs.changes.outputs.light"
    st_edit "an output of changes under a wrong name is found" "s/^      light: /      lite: /" \
        "the job 'changes' does not carry the line \"      light: "
    st_edit "a step of changes without its id is found" "/^        id: filter\$/ d" \
        "the job 'changes' does not carry the line \"        id: filter\""
    st_edit "a job of a group that is not there is found" "s/^  test:\$/  tests:/" \
        "'test' is in a group but is not a job"
    st_edit "a workflow without the job changes is found" "s/^  changes:\$/  change:/" "there is no job 'changes'"
    st_append "a job in no group is found" 1 "the job 'extra' is in neither group" "  extra:" "    needs: changes"
    st_append "a job after a line with a tab is found" 1 "the job 'extra' is in neither group" \
        "$(printf '\t')" "  extra:" "    needs: changes"
    st_append "a line under jobs that is no key is found" 1 "is not the key of a job" '  "quoted": {}'
    st_append "a line at column 0 that is no key is found" 1 'the line "two" under jobs' two
    st_append "a job after such a line is found" 1 "the job 'extra' is in neither group" two "  extra:" \
        "    needs: changes"
    st_edit "answers that are not outputs are found" "s/^    outputs:\$/    env:/" \
        "the job 'changes' does not carry the line \"      light: "
    sed -e 's/^    outputs:$/    outputs:  # both answers/' "$ST_DIR/jobs/good.yml" > "$ST_DIR/jobs/faulty.yml"
    st_case "outputs with a comment hold"
    st_check "outputs with a comment hold" 0 "$passes"
    st_append "the end of the document is no fault" 0 "$passes" "..."
    st_concurrency "$passes"
    st_proof_workflow
    cp "$ST_DIR/jobs/good.yml" "$ST_DIR/jobs/a=b.yml"
    st_case "a file name with an equals sign is read as a file"
    st_run jobs --check-workflow a=b.yml
    st_verdict "a file name with an equals sign is read as a file" 0 "$ST_STATUS"
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_LIGHT_JOBS=(lint test)" "CI_HEAVY_JOBS=(test)" > "$ST_DIR/jobs/devkit.conf"
    st_append "a job in both groups is found" 1 "the job 'test' is in both groups" ""
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_LIGHT_JOBS=(changes lint)" "CI_HEAVY_JOBS=(test)" \
        > "$ST_DIR/jobs/devkit.conf"
    st_append "the job changes in a group is found" 1 "the job 'changes' is in a group" ""
    mkdir -p "$ST_DIR/jobs/.github/workflows"
    cp "$ST_DIR/jobs/good.yml" "$ST_DIR/jobs/.github/workflows/ci.yml"
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_LIGHT_JOBS=(lint)" "CI_HEAVY_JOBS=(test)" > "$ST_DIR/jobs/devkit.conf"
    st_case "with no file named, ci.yml of the repository is checked"
    st_run jobs --check-workflow
    st_verdict "with no file named, ci.yml of the repository is checked" 0 "$ST_STATUS"
    st_case "a workflow that is not there is status 2"
    st_run jobs --check-workflow missing.yml
    st_verdict "a workflow that is not there is status 2" "2 " "$(st_answer)"
    st_case "a check with no job list is status 2"
    st_run plain --check-workflow "$ST_DIR/jobs/good.yml"
    st_verdict "a check with no job list is status 2" "2 " "$(st_answer)"
}

# self_test [<case name>]: every case, or the one case of that exact name.
self_test() {
    trap st_end EXIT
    if [ "$#" -gt 0 ]; then
        ST_ONLY="$1"
        ST_FILTER=1
    fi
    # The git settings of the caller must not decide what a case proves.
    unset GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    ST_DIR="$(mktemp -d)"
    : > "$ST_DIR/input"
    st_repository plain
    st_classes
    st_events
    st_added_paths
    st_usage
    st_real_diff
    st_submodule
    st_failing_diff
    st_json
    st_workflow
    st_proof_cases
    if [ "$ST_FILTER" -eq 1 ] && [ "$ST_TOTAL" -eq 0 ]; then
        st_fail "no case named '$ST_ONLY'"
    fi
    ST_DONE=1
    if [ "$ST_FAILED" -ne 0 ]; then
        echo "ci-changes: $ST_FAILED of $ST_TOTAL cases failed." >&2
        exit 1
    fi
    echo "ci-changes: all $ST_TOTAL cases passed."
}
