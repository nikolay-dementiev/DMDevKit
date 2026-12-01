# shellcheck shell=bash
#
# The cases of `ci-changes --self-test`, which Scripts/ci-changes.sh reads in. Each case runs
# `run.sh ci-changes` in a repository that the self-test makes, so what is proved is the command as a
# job runs it, with the settings of that repository only. It needs Bash, git and the usual tools of
# the system: no Swift, no Python, no jq.
#
# Output: one `ok: <case>` or `FAIL: <case>` line for each case, then the count. Status 0 all passed,
# 1 a case failed, 2 the self-test could not run to its end.

ST_DIR="" ST_DONE=0 ST_TOTAL=0 ST_FAILED=0 ST_OUT="" ST_LOG="" ST_STATUS=0 ST_BASE=""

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

# st_verdict <case> <expected> <actual>
st_verdict() {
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
        .github/NOTES.md new/dir/x.bin '"Documentation/caf\303\251.md"'; do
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
        refs/tags/v1.2.3 refs/tags/main main ""; do
        st_classify "a push to ${ref:-an empty ref} runs both groups" "$ST_BOTH" plain push "$ref" README.md
    done
}

# st_added <case> <expected> <path>
st_added() {
    st_classify "$1" "$2" added pull_request refs/pull/1/merge "$3"
}

st_added_paths() {
    st_repository added
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_DOCUMENT_PATHS=('docs/*' 'Sources/*' 'both/*')" \
        "CI_INERT_PATHS=('assets/*' '*.md' 'both/*')" > "$ST_DIR/added/devkit.conf"
    st_added "an added document pattern lowers a path that was code" "$ST_DOCS" docs/guide.html
    st_added "an added inert pattern lowers a path that was code" "$ST_NONE" assets/logo.png
    st_added "an added pattern takes no file out of a directory of code" "$ST_BOTH" Sources/X/X.swift
    st_added "an added inert pattern takes nothing from a default document" "$ST_DOCS" README.md
    st_added "a path that both added lists match is a document" "$ST_DOCS" both/x.bin
    st_added "a path that no added pattern matches is still code" "$ST_BOTH" other/x.bin
    echo "BOGUS=1" > "$ST_DIR/added/devkit.conf"
    st_added "a devkit.conf that is refused is status 2" "2 " README.md
}

st_usage() {
    local arguments=""
    for arguments in "" "push abc" "a b c d" "--bogus" "--classify push"; do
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
    st_run "${6:-work}" "$3" "$4" "$5"
    st_verdict "$1" "$2" "$(st_answer)"
}

# st_logged <case> <yes|no> <text>: whether the log of the last run holds the text.
st_logged() {
    local found=no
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
    st_logged "a decision from a usable base is no warning" no "::warning"
    st_diff "a push to main that changes a document skips the heavy group" "$ST_DOCS" push "$ST_BASE" "$main"
    st_diff "a push to another branch with a base runs both groups" "$ST_BOTH" push "$ST_BASE" refs/heads/x
    st_diff "a push of a tag with a base runs both groups" "$ST_BOTH" push "$ST_BASE" refs/tags/v1.0.0
    st_diff "a scheduled run on main with a base runs both groups" "$ST_BOTH" schedule "$ST_BASE" "$main"
    st_diff "a base that is not in the clone runs both groups" "$ST_BOTH" push \
        1111111111111111111111111111111111111111 "$main"
    st_logged "a base that is not usable is a warning" yes "::warning"
    st_diff "a base of zeros, a new branch, runs both groups" "$ST_BOTH" push \
        0000000000000000000000000000000000000000 "$main"
    st_diff "a base that is a tree and not a commit runs both groups" "$ST_BOTH" push "$tree" "$main"
    st_diff "a base that is a branch name runs both groups" "$ST_BOTH" push main "$main"
    st_diff "a base that is a short commit name runs both groups" "$ST_BOTH" push "${ST_BASE%??????????}" "$main"
    st_diff "an empty base runs both groups" "$ST_BOTH" push "" "$main"
    st_diff "a base that is an option runs both groups" "$ST_BOTH" push "--output=$ST_DIR/written" "$main"
    name=no
    [ ! -e "$ST_DIR/written" ] && [ ! -e "$ST_DIR/written..HEAD" ] || name=yes
    st_verdict "a base that is an option writes no file" no "$name"
    st_diff "a change that lists no path runs both groups" "$ST_BOTH" push "$head" "$main"
    st_logged "a change that lists no path is a warning" yes "::warning"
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
    st_logged "the log lists a name that starts with :: after a bar" yes "  | ::notice::x.md"
    name=no
    ! grep -qE '^[[:space:]]*::' "$ST_DIR/log" || name=yes
    st_verdict "no line of that log is a workflow command" no "$name"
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
    st_logged "a diff that fails is a warning" yes "::warning"
    PATH="$before"
}

self_test() {
    trap st_end EXIT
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
    ST_DONE=1
    if [ "$ST_FAILED" -ne 0 ]; then
        echo "ci-changes: $ST_FAILED of $ST_TOTAL cases failed." >&2
        exit 1
    fi
    echo "ci-changes: all $ST_TOTAL cases passed."
}
