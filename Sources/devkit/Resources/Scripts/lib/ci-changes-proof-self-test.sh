# shellcheck shell=bash
#
# The cases of `ci-changes --skip-proved`, which lib/ci-changes-self-test.sh reads in. Each case runs the command in
# a repository that the self-test makes, with a `gh` of its own in front of the real one: it answers the two calls
# of the proof from files, so no case reaches the network. What it prints for a call is what `gh api --jq` prints,
# one line of tab-separated fields. Needs Bash, git and the usual tools of the system.

ST_GH_DIR=""

# What the object of a decision says about the groups, after the proof.
ST_PR_RUN='"groups":{"light":"run","heavy":"run"}'
ST_PR_SKIP='"groups":{"light":"skip","heavy":"skip"}'
ST_PR_NA='"proof":{"run":null,"light":"not-applicable","heavy":"not-applicable"}'

# The jobs of a run that proves both groups, in the form of the answer of the jobs call: J, a job, its status and
# its conclusion; S, a job and one of its steps.
ST_JOBS_GOOD=(
    'S|changes|Base branch: main'
    'J|changes|completed|success'
    'J|lint|completed|success'
    'J|docs|completed|success'
    'J|test (iOS 18.6)|completed|success'
    'J|test (iOS 26.5)|completed|success'
    'J|example (iOS 26.5)|completed|success'
)

# st_gh_install: a `gh` that answers from the files of ST_GH_DIR and writes every call it gets to `calls`. It takes
# only the calls the proof makes, in the form it makes them: a call without --paginate or without --jq, or with a
# path that differs in one character, is refused, so a wrong call is a failed case and not a lucky answer.
st_gh_install() {
    ST_GH_DIR="$ST_DIR/gh-state"
    mkdir -p "$ST_GH_DIR" "$ST_DIR/gh-shim"
    cat > "$ST_DIR/gh-shim/gh" << 'SHIM'
#!/bin/sh
dir="$ST_GH_DIR"
printf '%s\n' "$*" >> "$dir/calls"
[ "$1" = api ] || exit 2
shift
paginate=no
jq=no
path=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --paginate) paginate=yes ;;
        --jq) jq=yes; shift ;;
        -*) exit 2 ;;
        *) path="$1" ;;
    esac
    shift
done
[ "$paginate" = yes ] && [ "$jq" = yes ] || { echo "gh: a call without --paginate or --jq" >&2; exit 2; }
head="$(cat "$dir/head")"
if [ "$path" = "repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs?event=pull_request&head_sha=$head&per_page=100" ]; then
    [ ! -e "$dir/fail-runs" ] || { echo "gh: HTTP 500" >&2; exit 1; }
    cat "$dir/runs.tsv"
    exit 0
fi
case "$path" in
    "repos/$GITHUB_REPOSITORY/actions/runs/"*"/jobs?filter=latest&per_page=100")
        [ ! -e "$dir/fail-jobs" ] || { echo "gh: HTTP 500" >&2; exit 1; }
        id="${path#*/runs/}"
        id="${id%%/*}"
        cat "$dir/jobs-$id.tsv"
        ;;
    *)
        echo "gh: a call that the proof does not make: $path" >&2
        exit 1
        ;;
esac
SHIM
    chmod +x "$ST_DIR/gh-shim/gh"
}

# st_tsv <file>: the lines on standard input, with a bar for a tab, written to the file. A case that is skipped
# reads its input all the same, so the command in front of it does not die of a closed pipe.
st_tsv() {
    if [ "$ST_SKIP" -eq 0 ]; then
        tr '|' '\t' > "$1"
    else
        cat > /dev/null
    fi
}

# st_good_with <old> [<new>]: the jobs that prove, with the line <old> replaced by <new>, or taken out.
st_good_with() {
    local line=""
    for line in "${ST_JOBS_GOOD[@]}"; do
        if [ "$line" != "$1" ]; then
            printf '%s\n' "$line"
        elif [ -n "${2-}" ]; then
            printf '%s\n' "$2"
        fi
    done
}

# st_gh_standard: one finished run of the pull request, the newest, with the jobs that prove both groups. A case
# that has begun calls it, and then changes what it needs.
st_gh_standard() {
    [ "$ST_SKIP" -eq 0 ] || return 0
    rm -f "$ST_GH_DIR"/*.tsv "$ST_GH_DIR"/fail-* "$ST_GH_DIR/calls"
    printf '%s\n' '900|pull_request|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/ci.yml' |
        st_tsv "$ST_GH_DIR/runs.tsv"
    st_good_with "" | st_tsv "$ST_GH_DIR/jobs-900.tsv"
}

# st_pr_commit <repository> <message>: a commit of the changes that its folder holds.
st_pr_commit() {
    git -C "$ST_DIR/$1" add -A
    git -C "$ST_DIR/$1" commit -q -m "$2"
}

# st_pr_write <repository> <file> <content>
st_pr_write() {
    printf '%s\n' "$3" > "$ST_DIR/$1/$2"
}

# st_pr_base <repository>: main has one commit, with three files and the groups of the jobs.
st_pr_base() {
    st_repository "$1"
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_LIGHT_JOBS=(lint docs)" "CI_HEAVY_JOBS=(test example)" \
        > "$ST_DIR/$1/devkit.conf"
    printf 'one\ntwo\nthree\n' > "$ST_DIR/$1/a.txt"
    printf 'red\ngreen\nblue\n' > "$ST_DIR/$1/b.txt"
    echo text > "$ST_DIR/$1/README.md"
    st_pr_commit "$1" base
}

# st_pr_feature <repository> <file> <content>: the branch feature, one commit on top of the commit that main is at.
st_pr_feature() {
    git -C "$ST_DIR/$1" checkout -q -b feature
    st_pr_write "$1" "$2" "$3"
    st_pr_commit "$1" feature
    git -C "$ST_DIR/$1" checkout -q main
}

# st_pr_merge <repository>: the merge of feature into main, which is what GitHub makes of a merged pull request.
st_pr_merge() {
    git -C "$ST_DIR/$1" merge -q --no-ff -m merge feature
}

# The builders of the repositories. Each ends on main, at the merge commit that a push to main would have as HEAD.
# A repository is made when a case asks for it, so a named case pays for its own repository only.

# A pull request whose head holds the old tip of main.
st_build_contained() {
    st_pr_base "$1"
    st_pr_feature "$1" a.txt changed
    st_pr_merge "$1"
}

# The same, with no list of jobs in devkit.conf.
st_build_no_groups() {
    st_build_contained "$1"
    printf '%s\n' DEVKIT_CONF_VERSION=1 > "$ST_DIR/$1/devkit.conf"
}

# The same, with the light group alone.
st_build_light_only() {
    st_build_contained "$1"
    printf '%s\n' DEVKIT_CONF_VERSION=1 "CI_LIGHT_JOBS=(lint docs)" > "$ST_DIR/$1/devkit.conf"
}

# Main moved on, and what it did is in the head as well: the same change of b.txt, with one of a.txt besides.
st_build_same_change() {
    st_pr_base "$1"
    git -C "$ST_DIR/$1" checkout -q -b feature
    st_pr_write "$1" a.txt changed
    st_pr_write "$1" b.txt moved
    st_pr_commit "$1" feature
    git -C "$ST_DIR/$1" checkout -q main
    st_pr_write "$1" b.txt moved
    st_pr_commit "$1" moved
    st_pr_merge "$1"
}

# Main moved on, and the merge keeps what it did: the tree of the merge is not the tree of the head.
st_build_moved() {
    st_pr_base "$1"
    st_pr_feature "$1" a.txt changed
    st_pr_write "$1" b.txt moved
    st_pr_commit "$1" moved
    st_pr_merge "$1"
}

# The same, with a merge that dropped the change of main by hand: its tree is the tree of the head.
st_build_dropped() {
    local tree="" merged=""
    st_build_moved "$1"
    tree="$(git -C "$ST_DIR/$1" rev-parse 'feature^{tree}')"
    merged="$(git -C "$ST_DIR/$1" commit-tree "$tree" -p 'main^1' -p feature -m dropped)"
    git -C "$ST_DIR/$1" reset -q --hard "$merged"
}

# Main moved away from the head and back: the tip is harmless, the commit under it is not.
st_build_old_tip() {
    st_pr_base "$1"
    st_pr_feature "$1" a.txt changed
    st_pr_write "$1" b.txt moved
    st_pr_commit "$1" moved
    git -C "$ST_DIR/$1" revert --no-edit HEAD > /dev/null
    st_pr_merge "$1"
}

# Fifty-one commits of main that the head does not hold, none of which changes a file.
st_build_long() {
    local count=0
    st_pr_base "$1"
    st_pr_feature "$1" a.txt changed
    while [ "$count" -lt 51 ]; do
        git -C "$ST_DIR/$1" commit -q --allow-empty -m "empty $count"
        count=$((count + 1))
    done
    st_pr_merge "$1"
}

# A change that is made on main itself, with one parent: a squash, a rebase and a direct push look like this.
st_build_linear() {
    st_pr_base "$1"
    st_pr_write "$1" a.txt changed
    st_pr_commit "$1" linear
}

# A merge of a pull request that changes a document alone.
st_build_document() {
    st_pr_base "$1"
    st_pr_feature "$1" README.md changed
    st_pr_merge "$1"
}

# A clone that holds the merge and its two parents, which is what a checkout with fetch-depth 2 is.
st_build_shallow() {
    st_pr_use contained
    git clone -q --depth 2 "file://$ST_DIR/contained" "$ST_DIR/$1"
}

# st_pr_use <repository>: the repository, made when no case has asked for it before.
st_pr_use() {
    [ -d "$ST_DIR/$1" ] || "st_build_$1" "$1"
}

# st_proof_exec <case> <expected> <repository> [<event> <ref> <base>]: the object of a push to main in the repository,
# its groups and its proof, after the status. HEAD^1 is the commit that main was at before the push.
st_proof_exec() {
    local name="$1" expected="$2" repository="$3" event="${4:-push}" ref="${5:-refs/heads/main}" base="${6-}" shown=""
    [ "$ST_SKIP" -eq 0 ] || return 0
    st_pr_use "$repository"
    # `older` is the commit before the one that main was at: a base that is in the clone, and is not the first parent.
    case "$base" in
        "") base="$(git -C "$ST_DIR/$repository" rev-parse HEAD^1)" ;;
        older) base="$(git -C "$ST_DIR/$repository" rev-parse 'HEAD^1^')" ;;
    esac
    git -C "$ST_DIR/$repository" rev-parse --verify --quiet 'HEAD^2' > "$ST_GH_DIR/head" || echo none > "$ST_GH_DIR/head"
    st_run "$repository" --json --skip-proved ci.yml "$event" "$base" "$ref"
    shown="$(printf '%s' "$ST_OUT" | sed -n 's/.*\("groups":{[^}]*}\).*\("proof":{[^}]*}\).*/\1 \2/p')"
    st_verdict "$name" "$expected" "$ST_STATUS $shown"
}

# st_proof_run <case> <expected> <repository> [<event> <ref> <base>]: the same, with the run that proves everything.
st_proof_run() {
    st_case "$1"
    st_gh_standard
    st_proof_exec "$@"
}

# st_proof_of <run> <light> <heavy>: the proof of the object.
st_proof_of() {
    printf '"proof":{"run":%s,"light":"%s","heavy":"%s"}' "$1" "$2" "$3"
}

# st_unproved <kind> [<run>]: the proof of both groups when something is wrong with it.
st_unproved() {
    st_proof_of "${2:-null}" "unproved-$1" "unproved-$1"
}

st_proof_usage() {
    local arguments=""
    for arguments in "--skip-proved" "--skip-proved ci.yml push" "--skip-proved ci.yml push abc" \
        "--skip-proved ../ci.yml push a refs/heads/main" "--skip-proved ci.txt push a refs/heads/main" \
        "--skip-proved -ci.yml push a refs/heads/main" "--skip-proved ci.yml --classify push refs/heads/main" \
        "--skip-proved ci.yml --self-test x"; do
        st_case "'ci-changes $arguments' is wrong usage"
        # shellcheck disable=SC2086 # the words of the case are the arguments
        st_run plain $arguments
        st_verdict "'ci-changes $arguments' is wrong usage" "2 " "$(st_answer)"
    done
}

st_proof_git() {
    local event="" ref="" before="$PATH"
    for event in schedule workflow_dispatch workflow_call; do
        st_proof_run "$event on main is not proved and calls nothing" "0 $ST_PR_RUN $ST_PR_NA" contained "$event"
    done
    for ref in refs/tags/1.2.0 refs/heads/feature; do
        st_proof_run "a push to $ref is not proved" "0 $ST_PR_RUN $ST_PR_NA" contained push "$ref"
    done
    st_proof_run "a pull request is not proved" "0 $ST_PR_RUN $ST_PR_NA" contained pull_request refs/pull/1/merge
    st_proof_run "a squash, a rebase and a direct push have one parent, so nothing is proved" \
        "0 $ST_PR_RUN $(st_unproved no-merge-commit)" linear
    st_proof_run "a base that is not the first parent of the merge is not proved" \
        "0 $ST_PR_RUN $(st_unproved base-not-first-parent)" old_tip push refs/heads/main older
    st_proof_run "a merge that keeps a change of main is not the tree of its head" \
        "0 $ST_PR_RUN $(st_unproved tree-differs)" moved
    st_proof_run "a merge that dropped a change of main by hand is found by the merge of that commit with the head" \
        "0 $ST_PR_RUN $(st_unproved merge-differs)" dropped
    st_proof_run "main that moved away from the head and back is found at the commit under the tip" \
        "0 $ST_PR_RUN $(st_unproved merge-differs)" old_tip
    st_proof_run "more than fifty commits of main that the head lacks are not walked" \
        "0 $ST_PR_RUN $(st_unproved too-many-commits)" long
    st_proof_run "a shallow clone cannot show the parents, so nothing is proved" \
        "0 $ST_PR_RUN $(st_unproved shallow-clone)" shallow
    st_proof_run "a repository with no list of jobs proves nothing" \
        "0 $ST_PR_RUN $(st_unproved no-jobs)" no_groups
    st_case "a proof that git refuses makes no call of the API"
    st_gh_standard
    st_proof_exec "a proof that git refuses makes no call of the API" "0 $ST_PR_RUN $(st_unproved tree-differs)" moved
    if [ "$ST_SKIP" -eq 0 ]; then
        st_verdict "a proof that git refuses makes no call of the API" no \
            "$([ -e "$ST_GH_DIR/calls" ] && echo yes || echo no)"
    fi
    ST_REAL_GIT="$(command -v git)"
    export ST_REAL_GIT
    mkdir -p "$ST_DIR/old-git"
    # shellcheck disable=SC2016 # the shim expands these, not this script
    printf '%s\n' '#!/bin/sh' 'for word in "$@"; do [ "$word" != --write-tree ] || exit 129; done' \
        'exec "$ST_REAL_GIT" "$@"' > "$ST_DIR/old-git/git"
    chmod +x "$ST_DIR/old-git/git"
    PATH="$ST_DIR/old-git:$PATH"
    st_proof_run "a git with no merge-tree --write-tree proves nothing" \
        "0 $ST_PR_RUN $(st_unproved git-too-old)" same_change
    PATH="$before"
}

st_proof_api() {
    local proved="" runs="" first=""
    proved="$(st_proof_of 900 proved proved)"
    st_proof_run "a merge whose head holds the old tip, with a run that proved every job, skips both groups" \
        "0 $ST_PR_SKIP $proved" contained
    st_proof_run "a merge of a change that main already had skips both groups, after one computed merge" \
        "0 $ST_PR_SKIP $proved" same_change
    st_case "a document change with a run that proved the light jobs skips both groups"
    st_gh_standard
    st_proof_exec "a document change with a run that proved the light jobs skips both groups" \
        "0 $ST_PR_SKIP $(st_proof_of 900 proved not-needed)" document
    st_case "one job of a group that was cancelled keeps that group and not the other"
    st_gh_standard
    st_good_with 'J|test (iOS 26.5)|completed|success' 'J|test (iOS 26.5)|completed|cancelled' |
        st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "one job of a group that was cancelled keeps that group and not the other" \
        "0 "'"groups":{"light":"skip","heavy":"run"}'" $(st_proof_of 900 proved unproved-job-not-successful)" contained
    first='J|lint|completed|success'
    for runs in completed-failure completed-skipped completed-neutral in_progress-null queued-null completed-null; do
        st_case "a lint job that is ${runs%%-*} with the conclusion ${runs#*-} is no proof"
        st_gh_standard
        st_good_with "$first" "J|lint|${runs%%-*}|${runs#*-}" | st_tsv "$ST_GH_DIR/jobs-900.tsv"
        st_proof_exec "a lint job that is ${runs%%-*} with the conclusion ${runs#*-} is no proof" \
            "0 "'"groups":{"light":"run","heavy":"skip"}'" $(st_proof_of 900 unproved-job-not-successful proved)" contained
    done
}

# st_runs_case <case> <expected> [<run>...]: the case, with the runs that its lines name, a bar between the fields.
st_runs_case() {
    local name="$1" expected="$2"
    shift 2
    st_case "$name"
    st_gh_standard
    printf '%s\n' "$@" | st_tsv "$ST_GH_DIR/runs.tsv"
    st_proof_exec "$name" "$expected" contained
}

# st_two_runs <case> <expected> <newest-first|newest-last> <900|901>: two runs of the head, the newer one is 901, and the
# jobs of the run that the last word names have a test job that was cancelled.
st_two_runs() {
    local name="$1" expected="$2" order="$3" red="$4" run=900
    local old='900|pull_request|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/ci.yml'
    local new='901|pull_request|completed|2026-12-21T10:00:00Z|55|55|.github/workflows/ci.yml'
    st_case "$name"
    st_gh_standard
    if [ "$order" = newest-first ]; then
        printf '%s\n' "$new" "$old" | st_tsv "$ST_GH_DIR/runs.tsv"
    else
        printf '%s\n' "$old" "$new" | st_tsv "$ST_GH_DIR/runs.tsv"
    fi
    for run in 900 901; do
        st_good_with "" | st_tsv "$ST_GH_DIR/jobs-$run.tsv"
    done
    st_good_with 'J|test (iOS 26.5)|completed|success' 'J|test (iOS 26.5)|completed|cancelled' |
        st_tsv "$ST_GH_DIR/jobs-$red.tsv"
    st_proof_exec "$name" "$expected" contained
}

st_proof_runs() {
    local old='900|pull_request|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/ci.yml' light_only=""
    light_only='"groups":{"light":"skip","heavy":"run"}'
    st_runs_case "a run of a fork is no proof" "0 $ST_PR_RUN $(st_unproved no-run)" \
        '900|pull_request|completed|2026-12-20T10:00:00Z|77|55|.github/workflows/ci.yml'
    st_runs_case "a run whose head repository is gone is no proof" "0 $ST_PR_RUN $(st_unproved no-run)" \
        '900|pull_request|completed|2026-12-20T10:00:00Z|null|55|.github/workflows/ci.yml'
    st_runs_case "a run of another event is no proof" "0 $ST_PR_RUN $(st_unproved no-run)" \
        '900|workflow_dispatch|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/ci.yml'
    st_runs_case "a run of another workflow is no proof" "0 $ST_PR_RUN $(st_unproved no-run)" \
        '900|pull_request|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/other.yml'
    st_runs_case "no run of the head is no proof" "0 $ST_PR_RUN $(st_unproved no-run)"
    st_two_runs "the newest run counts when it is listed last" \
        "0 $light_only $(st_proof_of 901 proved unproved-job-not-successful)" newest-last 901
    st_two_runs "the newest run counts when it is listed first" \
        "0 $light_only $(st_proof_of 901 proved unproved-job-not-successful)" newest-first 901
    st_two_runs "an older run that failed does not count when the newer one passed and is listed last" \
        "0 $ST_PR_SKIP $(st_proof_of 901 proved proved)" newest-last 900
    st_two_runs "an older run that failed does not count when the newer one passed and is listed first" \
        "0 $ST_PR_SKIP $(st_proof_of 901 proved proved)" newest-first 900
    st_runs_case "of two runs that began at the same second the higher number counts" \
        "0 $ST_PR_SKIP $(st_proof_of 900 proved proved)" "$old" \
        '899|pull_request|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/ci.yml'
    st_runs_case "a newest run that is not finished is no proof, whatever an older run did" \
        "0 $ST_PR_RUN $(st_unproved run-not-finished 901)" "$old" \
        '901|pull_request|in_progress|2026-12-21T10:00:00Z|55|55|.github/workflows/ci.yml'
    st_runs_case "a row of the runs with too few fields is no proof" "0 $ST_PR_RUN $(st_unproved api-error)" \
        '900|pull_request|completed'
    st_runs_case "a run that has no number is no proof" "0 $ST_PR_RUN $(st_unproved api-error)" \
        'abc|pull_request|completed|2026-12-20T10:00:00Z|55|55|.github/workflows/ci.yml'
}

st_proof_failures() {
    st_case "a call for the runs that fails is no proof"
    st_gh_standard
    [ "$ST_SKIP" -ne 0 ] || : > "$ST_GH_DIR/fail-runs"
    st_proof_exec "a call for the runs that fails is no proof" "0 $ST_PR_RUN $(st_unproved api-error)" contained
    st_case "a call for the jobs that fails is no proof"
    st_gh_standard
    [ "$ST_SKIP" -ne 0 ] || : > "$ST_GH_DIR/fail-jobs"
    st_proof_exec "a call for the jobs that fails is no proof" "0 $ST_PR_RUN $(st_unproved api-error 900)" contained
    st_case "a line of the jobs that is neither a job nor a step is no proof"
    st_gh_standard
    { st_good_with ""; echo 'X|lint|completed|success'; } | st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "a line of the jobs that is neither a job nor a step is no proof" \
        "0 $ST_PR_RUN $(st_unproved api-error 900)" contained
    st_case "a repository that is not owner/name is no proof"
    st_gh_standard
    GITHUB_REPOSITORY="owner/../x" st_proof_exec "a repository that is not owner/name is no proof" \
        "0 $ST_PR_RUN $(st_unproved no-repository)" contained
    st_case "no repository is no proof"
    st_gh_standard
    GITHUB_REPOSITORY="" st_proof_exec "no repository is no proof" "0 $ST_PR_RUN $(st_unproved no-repository)" contained
}

# st_base_case <case> <kind> <jobs line>...: the jobs of the run, with the steps of the base that the lines give in
# place of the one that the good run has. The run proves nothing then, and the kind says why.
st_base_case() {
    local name="$1" kind="$2"
    shift 2
    st_case "$name"
    st_gh_standard
    { st_good_with 'S|changes|Base branch: main'; [ "$#" -eq 0 ] || printf '%s\n' "$@"; } | st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "$name" "0 $ST_PR_RUN $(st_unproved "$kind" 900)" contained
}

# The pull request run names its base in a step of the job changes. A pull request that was opened against another
# branch and moved to main later ran against that branch, and a run does not begin again when the base changes.
st_proof_base() {
    st_base_case "a run with no step that names its base is no proof" base-step-missing
    st_base_case "a run with two steps that name a base is no proof" base-step-twice \
        'S|changes|Base branch: main' 'S|changes|Base branch: main'
    st_base_case "a run whose base was another branch is no proof" base-not-main 'S|changes|Base branch: release'
    st_base_case "a run whose base was a branch that begins with main is no proof" base-not-main \
        'S|changes|Base branch: main-2'
    st_base_case "a run whose base has a blank more is no proof" base-not-main 'S|changes|Base branch:  main'
    st_base_case "a run whose base is empty is no proof" base-not-main 'S|changes|Base branch: '
    st_base_case "the base named by a step of another job is no proof" base-step-missing 'S|lint|Base branch: main'
    st_base_case "a step that only holds the words of the base is no proof" base-step-missing \
        'S|changes|Check Base branch: main'
    st_base_case "a step of a job that only begins like changes is no proof" base-step-missing \
        'S|changes-extra|Base branch: main'
    st_case "a run with no job at all is no proof"
    st_gh_standard
    : | st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "a run with no job at all is no proof" "0 $ST_PR_RUN $(st_unproved base-step-missing 900)" contained
}

# The jobs of a group are the jobs of that name and the cells of a matrix of that name, and no job that only begins with it.
st_proof_names() {
    local light_only='"groups":{"light":"skip","heavy":"run"}'
    st_case "a job that only begins like a job of the group does not count against it"
    st_gh_standard
    { st_good_with ""; printf '%s\n' 'J|test-extra|completed|failure' 'J|tests|completed|failure' 'J|lint-fix|completed|failure'; } |
        st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "a job that only begins like a job of the group does not count against it" \
        "0 $ST_PR_SKIP $(st_proof_of 900 proved proved)" contained
    st_case "a job that only begins like the one of the group does not stand for it"
    st_gh_standard
    st_good_with 'J|docs|completed|success' 'J|docs-extra|completed|success' | st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "a job that only begins like the one of the group does not stand for it" \
        "0 "'"groups":{"light":"run","heavy":"skip"}'" $(st_proof_of 900 unproved-job-not-found proved)" contained
    st_case "a cell of a matrix that failed is no proof, whichever cell it is"
    st_gh_standard
    st_good_with 'J|test (iOS 18.6)|completed|success' 'J|test (iOS 18.6)|completed|failure' |
        st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "a cell of a matrix that failed is no proof, whichever cell it is" \
        "0 $light_only $(st_proof_of 900 proved unproved-job-not-successful)" contained
    st_case "two jobs of one name, one of which failed, are no proof"
    st_gh_standard
    { st_good_with ""; echo 'J|lint|completed|failure'; } | st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_exec "two jobs of one name, one of which failed, are no proof" \
        "0 "'"groups":{"light":"run","heavy":"skip"}'" $(st_proof_of 900 unproved-job-not-successful proved)" contained
}

# st_proof_text <case> <expected> <repository> [<summary file>]: a run with no --json, and what it said about the proof: the
# answer, the lines of the log that begin with `ci-changes: proof: ` and the page of the step summary, with a slash for
# each line break.
st_proof_text() {
    local name="$1" expected="$2" repository="$3" summary="${4-$ST_DIR/summary.md}" base="" log="" page="none"
    [ "$ST_SKIP" -eq 0 ] || return 0
    st_pr_use "$repository"
    base="$(git -C "$ST_DIR/$repository" rev-parse HEAD^1)"
    git -C "$ST_DIR/$repository" rev-parse --verify --quiet 'HEAD^2' > "$ST_GH_DIR/head" || echo none > "$ST_GH_DIR/head"
    rm -f "$ST_DIR/summary.md"
    GITHUB_STEP_SUMMARY="$summary" st_run "$repository" --skip-proved ci.yml push "$base" refs/heads/main
    log="$(grep '^ci-changes: proof: ' "$ST_DIR/log" | sed 's/^ci-changes: proof: //' | tr '\n' '/')" || true
    [ ! -e "$ST_DIR/summary.md" ] || page="$(tr '\n' '/' < "$ST_DIR/summary.md")"
    st_verdict "$name" "$expected" "$(st_answer) log=$log summary=$page"
}

st_proof_report() {
    local title='### ci-changes: what the pull request proved/' proved="" both="" docs=""
    proved='light: skipped, run 900 of the pull request proved it/heavy: skipped, run 900 of the pull request proved it/'
    both="${proved//\//\/- }"
    st_case "the answer of a proof is two lines, and the log and the page of the step summary say why"
    st_gh_standard
    st_proof_text "the answer of a proof is two lines, and the log and the page of the step summary say why" \
        "0 light=skip heavy=skip log=$proved summary=$title- light: skipped, run 900 of the pull request proved it/- heavy: skipped, run 900 of the pull request proved it/" \
        contained
    docs='light: skipped, run 900 of the pull request proved it/heavy: skipped by the paths of the change/'
    st_case "a group that the paths skipped is said so"
    st_gh_standard
    st_proof_text "a group that the paths skipped is said so" \
        "0 light=skip heavy=skip log=$docs summary=$title- light: skipped, run 900 of the pull request proved it/- heavy: skipped by the paths of the change/" \
        document
    st_case "a group that the proof did not hold says what was wrong"
    st_gh_standard
    st_good_with 'J|test (iOS 26.5)|completed|success' 'J|test (iOS 26.5)|completed|cancelled' |
        st_tsv "$ST_GH_DIR/jobs-900.tsv"
    st_proof_text "a group that the proof did not hold says what was wrong" \
        "0 light=skip heavy=run log=light: skipped, run 900 of the pull request proved it/heavy: runs, not proved: job-not-successful/ summary=$title- light: skipped, run 900 of the pull request proved it/- heavy: runs, not proved: job-not-successful/" \
        contained
    st_case "a push that git does not prove says so for both groups"
    st_gh_standard
    st_proof_text "a push that git does not prove says so for both groups" \
        "0 light=run heavy=run log=light: runs, not proved: no-merge-commit/heavy: runs, not proved: no-merge-commit/ summary=$title- light: runs, not proved: no-merge-commit/- heavy: runs, not proved: no-merge-commit/" \
        linear
    st_case "a page of the step summary that cannot be written is said, and the answer stands"
    st_gh_standard
    st_proof_text "a page of the step summary that cannot be written is said, and the answer stands" \
        "0 light=skip heavy=skip log=${proved}the page of the step summary could not be written/ summary=none" \
        contained "$ST_DIR/no/such/folder/summary.md"
    st_case "the page of the step summary is added to and not written over"
    st_gh_standard
    both=""
    if [ "$ST_SKIP" -eq 0 ]; then
        st_pr_use contained
        git -C "$ST_DIR/contained" rev-parse HEAD^2 > "$ST_GH_DIR/head"
        printf 'earlier\n' > "$ST_DIR/summary.md"
        GITHUB_STEP_SUMMARY="$ST_DIR/summary.md" st_run contained --skip-proved ci.yml push \
            "$(git -C "$ST_DIR/contained" rev-parse HEAD^1)" refs/heads/main
        both="$(head -1 "$ST_DIR/summary.md")"
    fi
    st_verdict "the page of the step summary is added to and not written over" earlier "$both"
    st_case "a run without the option writes no page"
    st_gh_standard
    both=no
    if [ "$ST_SKIP" -eq 0 ]; then
        st_pr_use contained
        rm -f "$ST_DIR/summary.md"
        GITHUB_STEP_SUMMARY="$ST_DIR/summary.md" st_run contained push \
            "$(git -C "$ST_DIR/contained" rev-parse HEAD^1)" refs/heads/main
        [ ! -e "$ST_DIR/summary.md" ] || both=yes
    fi
    st_verdict "a run without the option writes no page" no "$both"
    st_case "a pull request with the option writes no page and no line about the proof"
    st_gh_standard
    both=no
    if [ "$ST_SKIP" -eq 0 ]; then
        st_pr_use contained
        rm -f "$ST_DIR/summary.md"
        GITHUB_STEP_SUMMARY="$ST_DIR/summary.md" st_run contained --skip-proved ci.yml pull_request \
            "$(git -C "$ST_DIR/contained" rev-parse HEAD^1)" refs/pull/1/merge
        [ ! -e "$ST_DIR/summary.md" ] || both=yes
        ! grep -q 'proof' "$ST_DIR/log" || both=yes
    fi
    st_verdict "a pull request with the option writes no page and no line about the proof" no "$both"
}

# The workflow of a repository that uses --skip-proved: the job changes may read what the runs did, names the base of
# its run in a step, which the proof reads back, and gives the command the token.
st_proof_workflow() {
    local needs="which --skip-proved needs" passes="is in one group"
    cat > "$ST_DIR/jobs/good-proof.yml" << 'YAML'
name: CI
on: [push, pull_request]
concurrency:
  group: ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
jobs:
  changes:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      actions: read
    outputs:
      light: ${{ steps.filter.outputs.light }}
      heavy: ${{ steps.filter.outputs.heavy }}
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - name: "Base branch: ${{ github.base_ref }}"
        run: "true"
      - name: Decide
        id: filter
        env:
          GH_TOKEN: ${{ github.token }}
        run: run.sh ci-changes --skip-proved ci.yml "$EVENT" "$BASE" "$REF"
  lint:
    needs: changes
    if: ${{ !cancelled() && needs.changes.outputs.light != 'skip' }}
    runs-on: ubuntu-24.04
  test:
    needs: changes
    if: ${{ !cancelled() && needs.changes.outputs.heavy != 'skip' }}
    runs-on: ubuntu-24.04
YAML
    # shellcheck disable=SC2016 # the scripts of sed hold the text of a workflow
    {
        st_variant "a workflow that holds what --skip-proved needs passes" 0 "$passes" 's#^$#&#' good-proof.yml
        st_variant "a workflow with no step that names the base is found" 1 "$needs" \
            '/^      - name: "Base branch/,/^        run: "true"$/ d' good-proof.yml
        st_variant "a step that names another base is found" 1 'Base branch: ${{ github.base_ref }}' \
            's#github.base_ref#github.ref_name#' good-proof.yml
        st_variant "a step that names the base and does nothing else is found when it runs something" 1 \
            "right after its step that names the base" 's#^        run: "true"$#        run: "false"#' good-proof.yml
        st_variant "a job changes that cannot read the runs is found" 1 '      actions: read' \
            '/^      actions: read$/ d' good-proof.yml
        st_variant "a job changes that cannot read the repository is found" 1 '      contents: read' \
            '/^      contents: read$/ d' good-proof.yml
        st_variant "a checkout of the job changes that is shallow is found" 1 '          fetch-depth: 0' \
            '/^          fetch-depth: 0$/ d' good-proof.yml
        st_variant "a command with no token is found" 1 'GH_TOKEN: ${{ github.token }}' '/GH_TOKEN/ d' good-proof.yml
        st_variant "the option in a comment asks for nothing" 0 "$passes" \
            's|^name: CI$|name: CI\
# run.sh ci-changes --skip-proved ci.yml|'
        st_variant "the option in a workflow that has none of it is found" 1 "$needs" \
            's#run: echo decide#run: run.sh ci-changes --skip-proved ci.yml x#' good.yml
    }
}

# st_caller <case> <status> <text> <workflow of the caller> [<second caller>]: a workflow of the same folder calls the one that
# runs the option.
st_caller() {
    st_case "$1"
    cp "$ST_DIR/jobs/good-proof.yml" "$ST_DIR/jobs/faulty.yml"
    printf '%s\n' "$4" > "$ST_DIR/jobs/release.yml"
    [ -z "${5:-}" ] || printf '%s\n' "$5" > "$ST_DIR/jobs/second.yaml"
    st_check "$1" "$2" "$3"
    rm -f "$ST_DIR/jobs/release.yml" "$ST_DIR/jobs/second.yaml"
}

# A called workflow cannot hold more rights than the job that calls it, so each caller gives the two rights the proof reads.
st_proof_callers() {
    local passes="is in one group" call="    uses: ./.github/workflows/faulty.yml"
    local head=$'name: Release\non: [push]\njobs:\n  release:\n' rights=$'      contents: read\n      actions: read'
    local top=$'permissions:\n  contents: read\n  actions: read\n'
    st_caller "a caller that does not give the right to read the runs is found" 1 \
        "the job 'release' of release.yml calls faulty.yml and does not give it 'actions: read'" \
        "$head"$'    permissions:\n      contents: read\n'"$call"
    st_caller "a caller that gives both rights on the job passes" 0 "$passes" "$head"$'    permissions:\n'"$rights"$'\n'"$call"
    st_caller "a caller that gives both rights at the top passes" 0 "$passes" "$top$head$call"
    st_caller "a job block of a caller hides the rights at the top" 1 "does not give it 'actions: read'" \
        "$top$head"$'    permissions:\n      contents: read\n'"$call"
    st_caller "a second caller that gives nothing is found" 1 "the job 'other' of second.yaml" "$top$head$call" \
        $'on: [push]\njobs:\n  other:\n'"$call"
    st_caller "a workflow that calls no such file passes" 0 "$passes" $'on: [push]\njobs:\n  release:\n    uses: ./.github/workflows/else.yml'
    st_caller "a caller that may read everything passes" 0 "$passes" "$head"$'    permissions: read-all\n'"$call"
    st_caller "a call that is written in another shape is not passed over" 1 "cannot be read as the job of a call" \
        $'on: [push]\njobs:\n    release:\n        uses: ./.github/workflows/faulty.yml'
}

# st_proof_cases: the cases of the proof, with the `gh` of the self-test in front of the real one.
st_proof_cases() {
    local before_path="$PATH"
    st_gh_install
    export ST_GH_DIR GITHUB_REPOSITORY=owner/repo
    PATH="$ST_DIR/gh-shim:$PATH"
    st_proof_usage
    st_proof_git
    st_proof_api
    st_proof_runs
    st_proof_failures
    st_proof_base
    st_proof_callers
    st_proof_names
    st_proof_report
    PATH="$before_path"
    unset GITHUB_REPOSITORY
}
