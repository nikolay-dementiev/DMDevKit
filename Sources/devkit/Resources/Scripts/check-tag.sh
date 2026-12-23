#!/bin/bash
#
# Checks a release tag before a release is drafted: the commit under test is a state that main has been at, and the tag
# on origin still points at it.
#
#   devkit check-tag --on-main <tag> --commit <rev> [--main <ref>]        history only, no network
#   devkit check-tag --unmoved <tag> --commit <rev> [--remote <name>]     asks the remote
#   devkit check-tag <tag> --commit <rev> [--main <ref>] [--remote <name>]   both, the first one first
#
# --commit has no default. With HEAD as the default, a call from a checkout of main would always pass: the commit that was
# tested is named by the caller, which takes it from the tag that started the run. --main is origin/main and --remote is
# origin unless they are given.
#
# --on-main reads the first-parent line of main: a commit that main has been at. A commit inside a merged branch is an
# ancestor of main too, but main was never at it, and a release must not be cut there. The message tells the two cases
# apart: "inside a merged branch, main was never at it" and "not on main at all". It needs the whole history, so a shallow
# clone is exit 2. It reads no devkit.conf: that file is shell code, and the tag may be on a commit nobody reviewed.
#
# --unmoved asks the remote for the tag and its peeled line (the commit of an annotated tag, which wins over the tag
# object). The tag gone, or pointing at another commit, is exit 1. A remote that cannot be asked is exit 2, never a pass.
#
# Exit codes: 0 the check holds; 1 it does not (the finding is on standard error); 2 a check could not be made (git failed,
# a shallow clone, a missing commit, tag or ref) or the usage is wrong. With --json the result is
# {"check": "on-main", "tag", "commit", "main"} or {"check": "unmoved", "tag", "tested", "now"}; for both checks it is the
# result of the last one.

set -euo pipefail

if [ -n "${DEVKIT_RESULT:-}" ]; then
    # shellcheck source=SCRIPTDIR/lib/devkit-result.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
fi

usage_error() {
    echo "check-tag: $*" >&2
    echo "usage: devkit check-tag [--on-main | --unmoved] <tag> --commit <rev> [--main <ref>] [--remote <name>]" >&2
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_error usage "$*"
    fi
    exit 2
}

# A comparison that could not be made: not a finding of the check.
cannot_check() {
    echo "check-tag: $*" >&2
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_error environment "$*"
    fi
    exit 2
}

MODE="both"
TAG=""
COMMIT=""
MAIN_REF="origin/main"
REMOTE="origin"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --on-main) MODE="on-main" ;;
        --unmoved) MODE="unmoved" ;;
        --commit | --main | --remote)
            [ "$#" -ge 2 ] || usage_error "$1 needs a value"
            case "$2" in -*) usage_error "$1 has the value $2, which starts with a dash: it would be read as an option of git" ;; esac
            case "$1" in
                --commit) COMMIT="$2" ;;
                --main) MAIN_REF="$2" ;;
                --remote) REMOTE="$2" ;;
            esac
            shift
            ;;
        -*) usage_error "unknown option $1" ;;
        *)
            [ -z "$TAG" ] || usage_error "only one tag can be checked, got $TAG and $1"
            TAG="$1"
            ;;
    esac
    shift
done
[ -n "$TAG" ] || usage_error "a tag is needed"
[ -n "$COMMIT" ] || usage_error "--commit is needed: the commit under test has no default"

TESTED="$(git rev-parse --verify --quiet "$COMMIT^{commit}")" \
    || cannot_check "$COMMIT is not a commit of this repository"

check_on_main() {
    local shallow history status
    shallow="$(git rev-parse --is-shallow-repository)" || cannot_check "git could not tell whether the clone is shallow"
    if [ "$shallow" = true ]; then
        cannot_check "the clone is shallow, so the history of $MAIN_REF cannot be read; check out with fetch-depth 0"
    fi
    git rev-parse --verify --quiet "$MAIN_REF^{commit}" > /dev/null || cannot_check "$MAIN_REF is not a ref of this repository"
    history="$(mktemp)" || cannot_check "no temporary file could be made"
    git rev-list --first-parent "$MAIN_REF" > "$history" || {
        rm -f "$history"
        cannot_check "git could not list the history of $MAIN_REF"
    }
    status=0
    grep -qxF "$TESTED" "$history" || status=$?
    if [ "$status" -gt 1 ]; then
        rm -f "$history"
        cannot_check "grep could not read the history of $MAIN_REF"
    fi
    if [ "$status" -eq 0 ]; then
        rm -f "$history"
        if [ -n "${DEVKIT_RESULT:-}" ]; then
            devkit_result_write --string check on-main --string tag "$TAG" --string commit "$TESTED" --string main "$MAIN_REF"
        fi
        return 0
    fi
    rm -f "$history"
    status=0
    git merge-base --is-ancestor "$TESTED" "$MAIN_REF" || status=$?
    case "$status" in
        0) echo "The tag $TAG is on $TESTED, a commit inside a merged branch, main was never at it." >&2 ;;
        1) echo "The tag $TAG is on $TESTED, which is not on main at all: $MAIN_REF does not contain it." >&2 ;;
        *) cannot_check "git could not compare $TESTED with $MAIN_REF (exit $status)" ;;
    esac
    return 1
}

check_unmoved() {
    local listed peeled plain now
    listed="$(git ls-remote -- "$REMOTE" "refs/tags/$TAG" "refs/tags/$TAG^{}")" \
        || cannot_check "git ls-remote could not read the tags of $REMOTE"
    peeled="$(awk -F'\t' '$2 ~ /\^\{\}$/ { print $1 }' <<< "$listed")"
    plain="$(awk -F'\t' '$2 !~ /\^\{\}$/ { print $1 }' <<< "$listed")"
    now="${peeled:-$plain}"
    if [ -z "$now" ]; then
        echo "The tag $TAG is not on $REMOTE now." >&2
        return 1
    fi
    if [ "$now" != "$TESTED" ]; then
        echo "The tag $TAG points at $now now, not at the tested commit $TESTED." >&2
        return 1
    fi
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_write --string check unmoved --string tag "$TAG" --string tested "$TESTED" --string now "$now"
    fi
    return 0
}

case "$MODE" in
    on-main) check_on_main ;;
    unmoved) check_unmoved ;;
    both)
        check_on_main
        check_unmoved
        ;;
esac
