# shellcheck shell=bash
#
# The proof of `ci-changes --skip-proved`, which Scripts/ci-changes.sh reads in when that option is given. A push to
# main may skip a group of jobs when the pull request that it merges has already run them on the same tree.
# Nothing here raises an answer: a group that the paths decided to skip stays skipped, and any doubt leaves the
# answer as the paths gave it. Needs Bash, git (2.38 or later for merge-tree --write-tree) and `gh`: no Swift, no
# Python, no jq.
#
# What the proof holds, for the merge commit M that HEAD is, its parents B0 (main before the push) and H (the head
# of the pull request):
#   1. M has these two parents, and B0 is the base that the push names. A squash, a rebase and a direct push have one.
#   2. The tree of M is the tree of H, and for B0 and each earlier commit of main that H does not hold, the merge
#      of that commit with H has the tree of H. Then whatever main was when the run of the pull request began, that
#      run tested the tree that main has now.
#   3. The newest finished run of the workflow for the event pull_request with H as its head, made in this
#      repository and not in a fork, has every job of the group succeeded in its latest attempt. The jobs of a group
#      are the jobs that the group names in devkit.conf, and a matrix job is named `<job> (<cell>)`.
# Each group is proved on its own. What became of it is PROOF_LIGHT or PROOF_HEAVY: `proved`, `not-needed` (the
# paths skipped it), `not-applicable` (not a push to main) or `unproved-<kind>`.

# The most commits of main that the walk of the second point computes a merge for.
PROOF_MAX_WALK=50
# PROOF_RUN, PROOF_LIGHT and PROOF_HEAVY are read by report in Scripts/ci-changes.sh.
# shellcheck disable=SC2034
PROOF_FAULT="" PROOF_HEAD="" PROOF_JOBS="" PROOF_GROUP="" PROOF_RUN="" PROOF_LIGHT="" PROOF_HEAVY=""

# proof_git <base>: sets PROOF_HEAD to H, or PROOF_FAULT to the kind of doubt and returns 1.
proof_git() {
    local base="$1" parents="" fields=() tree="" head_tree="" commits="" commit="" merged="" computed=0 status=0
    if [ "$(git -C "$DEVKIT_REPO_ROOT" rev-parse --is-shallow-repository 2> /dev/null)" != false ]; then
        PROOF_FAULT="shallow-clone"
        return 1
    fi
    if ! parents="$(git -C "$DEVKIT_REPO_ROOT" rev-list --parents -n 1 HEAD 2> /dev/null)"; then
        PROOF_FAULT="history-unreadable"
        return 1
    fi
    read -r -a fields <<< "$parents"
    if [ "${#fields[@]}" -ne 3 ]; then
        PROOF_FAULT="no-merge-commit"
        return 1
    fi
    if [ "${fields[1]}" != "$base" ]; then
        PROOF_FAULT="base-not-first-parent"
        return 1
    fi
    PROOF_HEAD="${fields[2]}"
    if ! tree="$(git -C "$DEVKIT_REPO_ROOT" rev-parse --verify --quiet 'HEAD^{tree}')" ||
        ! head_tree="$(git -C "$DEVKIT_REPO_ROOT" rev-parse --verify --quiet "$PROOF_HEAD^{tree}")"; then
        PROOF_FAULT="history-unreadable"
        return 1
    fi
    if [ "$tree" != "$head_tree" ]; then
        PROOF_FAULT="tree-differs"
        return 1
    fi
    # The list is cut where the walk would give up, so a long history is not read to its end.
    if ! commits="$(git -C "$DEVKIT_REPO_ROOT" rev-list --first-parent -n $((PROOF_MAX_WALK + 1)) "$base" 2> /dev/null)" ||
        [ -z "$commits" ]; then
        PROOF_FAULT="history-unreadable"
        return 1
    fi
    while IFS= read -r commit; do
        if git -C "$DEVKIT_REPO_ROOT" merge-base --is-ancestor "$commit" "$PROOF_HEAD" 2> /dev/null; then
            # Whatever lies under a commit that H holds, H holds as well.
            return 0
        else
            status=$?
        fi
        if [ "$status" -ne 1 ]; then
            PROOF_FAULT="history-unreadable"
            return 1
        fi
        if [ "$computed" -ge "$PROOF_MAX_WALK" ]; then
            PROOF_FAULT="too-many-commits"
            return 1
        fi
        computed=$((computed + 1))
        if merged="$(git -C "$DEVKIT_REPO_ROOT" merge-tree --write-tree "$commit" "$PROOF_HEAD" 2> /dev/null)"; then
            status=0
        else
            status=$?
        fi
        case "$status" in
            0) [ "${merged%%$'\n'*}" = "$head_tree" ] || { PROOF_FAULT="merge-differs"; return 1; } ;;
            1) PROOF_FAULT="merge-differs"; return 1 ;;
            129) PROOF_FAULT="git-too-old"; return 1 ;;
            *) PROOF_FAULT="history-unreadable"; return 1 ;;
        esac
    done <<< "$commits"
    return 0
}

# proof_run <workflow> <rows>: sets PROOF_RUN to the newest run of the workflow that the rows list for the event
# pull_request and that was made in this repository, not in a fork, or sets PROOF_FAULT. A row is the id, the event, the
# status, the time of its creation, the id of its head repository, the id of its repository and the path of its file.
# Of two runs made in the same second the higher number counts. A row that cannot be read is no proof, because
# the run it describes could be the newer one.
proof_run() {
    local workflow="$1" rows="$2" row="" id="" event="" status="" created="" head_repo="" repo="" path="" extra=""
    local best="" best_created="" best_status=""
    while IFS= read -r row; do
        [ -n "$row" ] || continue
        IFS=$'\t' read -r id event status created head_repo repo path extra <<< "$row"
        if [ -z "$path" ] || [ -n "$extra" ]; then
            PROOF_FAULT="api-error"
            return 1
        fi
        case "$id" in
            *[!0123456789]*)
                PROOF_FAULT="api-error"
                return 1
                ;;
        esac
        [ "$event" = pull_request ] && [ "$path" = ".github/workflows/$workflow" ] || continue
        [ "$head_repo" != null ] && [ "$head_repo" = "$repo" ] || continue
        if [ -z "$best" ] || [[ "$created" > "$best_created" ]] ||
            { [ "$created" = "$best_created" ] && [ "$id" -gt "$best" ]; }; then
            best="$id"
            best_created="$created"
            best_status="$status"
        fi
    done <<< "$rows"
    if [ -z "$best" ]; then
        PROOF_FAULT="no-run"
        return 1
    fi
    PROOF_RUN="$best"
    if [ "$best_status" != completed ]; then
        PROOF_FAULT="run-not-finished"
        return 1
    fi
}

# proof_api <workflow>: reads the run of the pull request and its jobs; sets PROOF_RUN and PROOF_JOBS, or PROOF_FAULT.
proof_api() {
    local workflow="$1" rows="" kind="" rest="" repository_pattern='^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
    if [[ ! "$GITHUB_REPOSITORY" =~ $repository_pattern ]]; then
        PROOF_FAULT="no-repository"
        return 1
    fi
    if ! rows="$(gh api --paginate \
        "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?event=pull_request&head_sha=$PROOF_HEAD&per_page=100" \
        --jq '.workflow_runs[] | [.id, .event, .status, .created_at, (.head_repository.id // "null"), .repository.id, .path] | @tsv' \
        2> /dev/null)"; then
        PROOF_FAULT="api-error"
        return 1
    fi
    proof_run "$workflow" "$rows" || return 1
    # The expressions are for jq, not for the shell.
    # shellcheck disable=SC2016
    if ! PROOF_JOBS="$(gh api --paginate \
        "repos/$GITHUB_REPOSITORY/actions/runs/$PROOF_RUN/jobs?filter=latest&per_page=100" \
        --jq '.jobs[] | (["J", .name, .status, (.conclusion // "null")] | @tsv), (.name as $job | (.steps // [])[] | ["S", $job, .name] | @tsv)' \
        2> /dev/null)"; then
        PROOF_FAULT="api-error"
        return 1
    fi
    while IFS=$'\t' read -r kind rest; do
        case "$kind" in
            J | S | "") ;;
            *)
                PROOF_FAULT="api-error"
                return 1
                ;;
        esac
    done <<< "$PROOF_JOBS"
    proof_base
}

# proof_base: the run of a pull request names its base in one step of the job changes, `Base branch: <name>`, which the
# answer for the jobs gives with the results of the jobs, so both belong to one attempt. Only main proves: a pull request
# that was opened against another branch and moved to main later ran against that branch, and a run does not begin
# again when the base changes. It does not see a main that was forced back, which the second point of the proof
# does not either.
proof_base() {
    local kind="" job="" step="" count=0 name=""
    while IFS=$'\t' read -r kind job step; do
        [ "$kind" = S ] && [ "$job" = changes ] || continue
        case "$step" in
            "Base branch:"*)
                count=$((count + 1))
                name="$step"
                ;;
        esac
    done <<< "$PROOF_JOBS"
    if [ "$count" -eq 0 ]; then
        PROOF_FAULT="base-step-missing"
        return 1
    fi
    if [ "$count" -gt 1 ]; then
        PROOF_FAULT="base-step-twice"
        return 1
    fi
    if [ "$name" != "Base branch: main" ]; then
        PROOF_FAULT="base-not-main"
        return 1
    fi
}

# proof_group <job>...: sets PROOF_GROUP to `proved` when every job of the group ran in the run and succeeded.
proof_group() {
    local job="" kind="" name="" status="" conclusion="" found=0
    for job in "$@"; do
        found=0
        while IFS=$'\t' read -r kind name status conclusion; do
            [ "$kind" = J ] || continue
            case "$name" in
                "$job" | "$job ("*) ;;
                *) continue ;;
            esac
            found=$((found + 1))
            if [ "$status" != completed ] || [ "$conclusion" != success ]; then
                PROOF_GROUP=unproved-job-not-successful
                return
            fi
        done <<< "$PROOF_JOBS"
        if [ "$found" -eq 0 ]; then
            PROOF_GROUP=unproved-job-not-found
            return
        fi
    done
    PROOF_GROUP=proved
}

# proof_text <group> <what became of it>: the line that says it, none for a run that is not a push to main.
proof_text() {
    case "$2" in
        proved) printf '%s: skipped, run %s of the pull request proved it\n' "$1" "$PROOF_RUN" ;;
        not-needed) printf '%s: skipped by the paths of the change\n' "$1" ;;
        unproved-*) printf '%s: runs, not proved: %s\n' "$1" "${2#unproved-}" ;;
    esac
}

# proof_report: says what became of each group in the log and, when the runner names a page, on the page of the step
# summary, which the owner reads. The lines are fixed words and a run number, so no line is a workflow command. A page
# that cannot be written is said, and the answer stands.
proof_report() {
    local lines="" line="" page=""
    lines="$(proof_text light "$PROOF_LIGHT"; proof_text heavy "$PROOF_HEAVY")"
    [ -n "$lines" ] || return 0
    page="### ci-changes: what the pull request proved"$'\n'
    while IFS= read -r line; do
        echo "ci-changes: proof: $line" >&2
        page="$page- $line"$'\n'
    done <<< "$lines"
    [ -n "${GITHUB_STEP_SUMMARY:-}" ] || return 0
    if ! { printf '%s' "$page" >> "$GITHUB_STEP_SUMMARY"; } 2> /dev/null; then
        echo "ci-changes: proof: the page of the step summary could not be written" >&2
    fi
}

# proof_apply <workflow> <event> <ref> <base>: decides, then says what it decided.
proof_apply() {
    proof_decide "$@"
    proof_report
}

# proof_decide <workflow> <event> <ref> <base>: for a push to main, lowers LIGHT and HEAVY to skip where the proof holds.
proof_decide() {
    local workflow="$1" event="$2" ref="$3" base="$4"
    # shellcheck disable=SC2034
    PROOF_RUN="" PROOF_LIGHT=not-applicable PROOF_HEAVY=not-applicable
    [ "$event" = push ] && [ "$ref" = refs/heads/main ] && [ -z "$REASON" ] || return 0
    PROOF_LIGHT=not-needed
    PROOF_HEAVY=not-needed
    [ "$LIGHT" != run ] || PROOF_LIGHT=pending
    [ "$HEAVY" != run ] || PROOF_HEAVY=pending
    if [ "${#CI_LIGHT_JOBS[@]}" -eq 0 ] && [ "$PROOF_LIGHT" = pending ]; then
        PROOF_LIGHT=unproved-no-jobs
    fi
    if [ "${#CI_HEAVY_JOBS[@]}" -eq 0 ] && [ "$PROOF_HEAVY" = pending ]; then
        PROOF_HEAVY=unproved-no-jobs
    fi
    if [ "$PROOF_LIGHT" != pending ] && [ "$PROOF_HEAVY" != pending ]; then
        return 0
    fi
    if ! proof_git "$base" || ! proof_api "$workflow"; then
        [ "$PROOF_LIGHT" != pending ] || PROOF_LIGHT="unproved-$PROOF_FAULT"
        [ "$PROOF_HEAVY" != pending ] || PROOF_HEAVY="unproved-$PROOF_FAULT"
        return 0
    fi
    if [ "$PROOF_LIGHT" = pending ]; then
        proof_group "${CI_LIGHT_JOBS[@]}"
        PROOF_LIGHT="$PROOF_GROUP"
        [ "$PROOF_LIGHT" != proved ] || LIGHT=skip
    fi
    if [ "$PROOF_HEAVY" = pending ]; then
        proof_group "${CI_HEAVY_JOBS[@]}"
        PROOF_HEAVY="$PROOF_GROUP"
        [ "$PROOF_HEAVY" != proved ] || HEAVY=skip
    fi
}
