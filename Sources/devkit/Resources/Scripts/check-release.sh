#!/bin/bash
#
# Checks a release version against the changelog, and, in a repository with a pod, that the podspec
# names the frozen version.
#
#   devkit check-release <version>           check; exit 1 if not ready, 2 if it cannot compare
#   devkit check-release --notes <version>   print the changelog section of that version
#   devkit check-release --latest [<file>]   print the newest release heading of the changelog: version and date
#   devkit check-release --releases [<file>] print every release heading of the changelog, newest first
#   devkit check-release --self-test [<case name>]   run the decisions of this script in scratch repositories, or the one case
#                                            of that exact name
#
# A release starts from a tag that is the version itself, such as 1.1.0. The newest heading of
# CHANGELOG.md must be `## [1.1.0] - YYYY-MM-DD`, with the date of the release. The release notes
# are the section under that heading. The release workflow runs this script on the tag; run it before
# you push one.
#
# --latest and --releases read nothing but the changelog (CHANGELOG.md, or the file that is named), no devkit.conf and no git,
# with one strict rule (lib/changelog-headings.sh): a heading with nothing after its bracket, such as '## [Unreleased]', is passed
# over; any other heading that opens with '## [' must read '## [x.y.z] - YYYY-MM-DD' or it is named and the command ends with 1,
# so that no older release stands in for a newest one that is written wrongly. The text output is one line, 'version date', for
# --latest, and one line for each release for --releases. A changelog without a release heading is exit 1, a file that is not
# there is exit 2.
#
# A pod is frozen: the podspec stays at the last version published to the trunk, FROZEN_POD_VERSION of
# devkit.conf, whatever the release version is. A repository without a pod says so with
# COCOAPODS="none" in devkit.conf, and no podspec is read. Setting FROZEN_POD_VERSION or PODSPEC beside
# it, a *.podspec or *.podspec.json in the repository root (a hidden one too; a subfolder is not
# searched), and any other value of COCOAPODS are exit 2. Without that line a pod is expected, and a missing
# FROZEN_POD_VERSION or podspec is exit 2.
#
# The release is also compared with the one before it. That release comes from the tags: it is the
# highest release tag (three groups of digits) below the version that the commit reaches, and the
# heading right below the newest one in the changelog has to name it. A heading of another form, one
# that is not lower than the version, one that skips a reachable release tag, and a changelog with
# no heading below although a release tag is reachable are each a problem. The release must raise
# the major version when the baseline lost or changed a line since the tag of that release
# (devkit check-api --since), or when its notes have a heading of breaking changes, where a
# change of behaviour is declared because no script can see one: a heading of any level, or a line
# that opens with bold text, whose first word is "breaking", in any letter case, with blanks,
# punctuation or an emoji in front of it. A heading that says there are none ("No breaking
# changes") does not count. Only headings written with # are seen. Lines that were only added pass
# with a reminder to review them, which is also a warning annotation under GitHub Actions, in the
# log of the run. The first release has none before it and is not compared, and neither is a
# release that holds no baseline; the script says so. A clone with no tags and a changelog with a
# single release heading is read as the first release; a heading below the newest that looks like
# a release but is not of a form read here ('## Version 1.0.0', '### [1.0.0]') is a problem. A
# tag that is not in the repository, or a comparison that cannot run, is exit 2, never a pass, and
# so is a CHANGELOG.md that is not there. Run devkit check-api first: the baseline is the
# interface of the library only while that check passes. The tag of the release before it must
# also be an ancestor of the commit being released: a tag on a side branch is a problem. When the
# newest heading is for the version, a shallow clone, which cannot say which release is below the
# version, is exit 2. A version has no group of ten digits or more: the groups are compared as
# integers. The reminder for added lines names an added case of a public enum, a protocol
# requirement without a default implementation and an overload that makes an existing call
# ambiguous as breaking; it cannot see which of them an added line is.
#
# --self-test builds a scratch repository for each decision and runs a copy of this script in it,
# with the real check-api --since, a python3 that is missing or fails, and a digester
# that finds a break or cannot run. It needs git and python3, and no compiler. With a case name only that case runs, with the
# same line and status as in the full run; a name that no case has, or that two cases have, is status 2.
#
# Where Scripts/check-api-digester.sh exists, a release that keeps its major version is also
# compared with the previous one by swift-api-digester, which classifies what lines cannot, such as
# a protocol requirement added without a default: a break it reports needs a new major version too.
# The script is called with the previous version. It ends with status 0 for no break; with status 1
# for a break, and then prints a line of the form 'N breaking change(s) detected in <module>' (behind
# the name of the script or not) and what broke, which is printed here; any other status, or
# status 1 without that line, is a comparison that could not be made and is exit 2.
# In a repository without that script this does nothing.
#
# When the repository has a SECURITY.md, its table of supported versions must cover the release: a row
# '| 1.2.x | yes |' for the major and the minor of the version (also 1.2.*, 1.x and 1.*, in any letter case).
# No covering row, or one that says no, is a problem; a file with no row that has a version and a yes or
# no is exit 2, because the table cannot be read. A repository without SECURITY.md is not asked.
#
# A changelog that uses link references ('[1.1.0]: url') has to say the release in them: a '[<version>]:' line,
# and an '[Unreleased]:' line, when there is one, that compares from the version ('.../compare/<version>...HEAD').
# A '## [Unreleased]' heading with no such line is a problem too. A changelog without link lines is not asked for any.
#
# Settings: FROZEN_POD_VERSION and MODULE (or PODSPEC, relative to the repository root) for a repository with a
# pod; COCOAPODS="none" for one without. --notes reads no devkit.conf.
#
# Output is the verdict on standard output and each problem on standard error. Under GitHub Actions the added
# public lines are also a warning annotation. Needs git and python3.
#
# Example:
#
#   devkit check-release 1.2.0
#
# Exit codes: 0 ready, 1 not ready, 2 wrong usage or the comparison could not run.

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts (git, python3, sed):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_WORK:-}" ]; then
    echo "check-release: run it as 'devkit check-release'" >&2
    exit 2
fi
# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
ROOT="$DEVKIT_REPO_ROOT"
CHANGELOG="$ROOT/CHANGELOG.md"
# PODSPEC, FROZEN_POD_VERSION and COCOAPODS come from devkit.conf, which is read after --notes and
# --self-test: the notes need the changelog alone, and the self-test writes settings of its own.

# Runs the decisions of this script in scratch repositories, and exits. A case builds a repository
# with a changelog, a podspec or none, tags and baselines, runs a copy of this script in it, and compares
# the exit status and a line of the output with what the case expects. The comparison of the
# interface is the real Scripts/check-api.sh --since on baselines committed at the tags, which needs
# git and python3 and no compiler; a stub takes its place only for a status that the real script
# cannot be made to give.
SELF_TEST_WORK=""
SELF_TEST_CASE="" SELF_TEST_FILTER=0
self_test() {
    local total=0 failures=0 number=0 variable absent_note tool tool_path no_python broken_python
    local real_git no_merge_base old_git no_tag_list seen_names=""
    local git_local=()
    # The settings every scenario writes into its own devkit.conf: the repository under test is never read.
    FROZEN_POD_VERSION="1.1.0"
    local podspec_name="Lib.podspec"
    # A scenario runs the real check-api and the loader of devkit.conf from a scratch copy of the resource folder.
    for tool in Scripts/check-api.sh Scripts/lib/devkit-conf.sh Scripts/lib/devkit-result.sh; do
        if [ ! -f "$DEVKIT_RESOURCES/$tool" ]; then
            echo "check-release: self-test: $DEVKIT_RESOURCES/$tool does not exist" >&2
            exit 2
        fi
    done
    if ! command -v python3 > /dev/null 2>&1 || ! python3 -c 'import datetime' > /dev/null 2>&1; then
        echo "check-release: self-test: python3 is needed, and it does not run on this machine" >&2
        exit 2
    fi
    SELF_TEST_WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-release-self-test.XXXXXX")" || exit 2
    trap 'rm -rf "$SELF_TEST_WORK"' EXIT
    # The scratch repositories are kept apart from the environment of the caller: GIT_DIR and the
    # other variables that git lists with rev-parse --local-env-vars would point git at the
    # repository of the caller, and a global setting of hooks or signing would stop the commits.
    for variable in $(git rev-parse --local-env-vars); do
        git_local+=(-u "$variable")
    done
    # Two interpreters that are not the one of the machine: a PATH that holds the tools of the script
    # and no python3, and a python3 that starts and then fails at everything but the import that is
    # tried first.
    no_python="$SELF_TEST_WORK/no-python"
    broken_python="$SELF_TEST_WORK/broken-python"
    mkdir -p "$no_python" "$broken_python"
    for tool in git sed awk grep head tail tr cut wc cat dirname basename mktemp rm mkdir env date sort uniq xargs find; do
        tool_path="$(command -v "$tool")" || continue
        ln -s "$tool_path" "$no_python/$tool"
    done
    cat > "$broken_python/python3" <<'SHIM'
#!/bin/sh
if [ "$2" = "import datetime" ]; then
    exit 0
fi
echo "python3: cannot run this program" >&2
exit 1
SHIM
    chmod +x "$broken_python/python3"
    # Two gits that answer wrongly where the script asks them something: one cannot tell whether a
    # commit is an ancestor (status 128), the other is older than the flag that tells a shallow clone
    # (git before 2.15 prints the flag back and succeeds).
    real_git="$(command -v git)"
    no_merge_base="$SELF_TEST_WORK/git-without-merge-base"
    old_git="$SELF_TEST_WORK/git-before-2-15"
    no_tag_list="$SELF_TEST_WORK/git-without-tag-list"
    mkdir -p "$no_merge_base" "$old_git" "$no_tag_list"
    # The single quotes write the shims as they are; their $@ and $argument are for the shim.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nfor argument in "$@"; do\n    if [ "$argument" = merge-base ]; then\n        echo "fatal: merge-base is out of order" >&2\n        exit 128\n    fi\ndone\nexec "%s" "$@"\n' "$real_git" > "$no_merge_base/git"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nfor argument in "$@"; do\n    if [ "$argument" = --is-shallow-repository ]; then\n        echo "--is-shallow-repository"\n        exit 0\n    fi\ndone\nexec "%s" "$@"\n' "$real_git" > "$old_git/git"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nfor argument in "$@"; do\n    if [ "$argument" = --merged ]; then\n        echo "fatal: the tags are out of order" >&2\n        exit 128\n    fi\ndone\nexec "%s" "$@"\n' "$real_git" > "$no_tag_list/git"
    chmod +x "$no_merge_base/git" "$old_git/git" "$no_tag_list/git"
    scratch_git() {  # <directory> <git arguments>
        local directory="$1"
        shift
        env ${git_local[@]+"${git_local[@]}"} GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
            git -C "$directory" -c init.defaultBranch=main -c user.name=check-release \
            -c user.email=check-release@example.invalid -c commit.gpgsign=false -c tag.gpgSign=false \
            -c core.hooksPath=/dev/null "$@"
    }
    baseline_text() {  # <name>: the text of a baseline
        case "$1" in
            keep) printf 'public struct First {\n  public func keep()\n}\n' ;;
            added) printf 'public struct First {\n  public func keep()\n  public func more()\n}\n' ;;
            removed) printf 'public struct First {\n}\n' ;;
            gone) printf 'public struct Other {\n}\n' ;;
            *)
                echo "check-release: self-test: no baseline named '$1'" >&2
                exit 2
                ;;
        esac
    }
    reset_case() {
        S_VERSION="1.1.0" S_NEWEST="" S_PREVIOUS="1.0.0" S_DATE="2026-10-03" S_SUBSECTION=""
        S_PODSPEC="$FROZEN_POD_VERSION" S_OLD="keep" S_NEW="keep" S_TAG="main" S_TAG_BASELINE="yes"
        S_API="real" S_STUB_STATUS="" S_STUB_TEXT="" S_NOTES="no" S_ABSENT="" S_PYTHON="real" S_DIGESTER="none" S_SHALLOW="no" S_GIT="real"
        S_NODATE="no" S_EMPTY="no" S_NOPODSPEC="no" S_TAGS="" S_BELOW="" S_HEADTAG="no" S_ACTIONS="no" S_SIDETAG="" S_NOCHANGELOG="no"
        S_SECURITY="" S_LINKS=""
        S_COCOAPODS="unset" S_FROZEN="yes" S_EXTRA="" S_STRAY="" S_LINK=""
    }
    apply() {  # <setting>=<value> ...
        local setting
        for setting in "$@"; do
            case "$setting" in
                version=*) S_VERSION="${setting#version=}" ;;
                newest=*) S_NEWEST="${setting#newest=}" ;;
                previous=*) S_PREVIOUS="${setting#previous=}" ;;
                date=*) S_DATE="${setting#date=}" ;;
                subsection=*) S_SUBSECTION="${setting#subsection=}" ;;
                podspec=*) S_PODSPEC="${setting#podspec=}" ;;
                old=*) S_OLD="${setting#old=}" ;;
                new=*) S_NEW="${setting#new=}" ;;
                tag=*) S_TAG="${setting#tag=}" ;;
                tagbaseline=*) S_TAG_BASELINE="${setting#tagbaseline=}" ;;
                api=*) S_API="${setting#api=}" ;;
                status=*) S_STUB_STATUS="${setting#status=}" ;;
                text=*) S_STUB_TEXT="${setting#text=}" ;;
                notes=*) S_NOTES="${setting#notes=}" ;;
                absent=*) S_ABSENT="${setting#absent=}" ;;
                python=*) S_PYTHON="${setting#python=}" ;;
                digester=*) S_DIGESTER="${setting#digester=}" ;;
                shallow=*) S_SHALLOW="${setting#shallow=}" ;;
                git=*) S_GIT="${setting#git=}" ;;
                nodate=*) S_NODATE="${setting#nodate=}" ;;
                empty=*) S_EMPTY="${setting#empty=}" ;;
                nopodspec=*) S_NOPODSPEC="${setting#nopodspec=}" ;;
                tags=*) S_TAGS="${setting#tags=}" ;;
                below=*) S_BELOW="${setting#below=}" ;;
                headtag=*) S_HEADTAG="${setting#headtag=}" ;;
                actions=*) S_ACTIONS="${setting#actions=}" ;;
                sidetag=*) S_SIDETAG="${setting#sidetag=}" ;;
                nochangelog=*) S_NOCHANGELOG="${setting#nochangelog=}" ;;
                security=*) S_SECURITY="${setting#security=}" ;;
                links=*) S_LINKS="${setting#links=}" ;;
                # A repository without a pod: it says so, sets no frozen version and holds no podspec.
                pod=none) S_COCOAPODS="none" S_FROZEN="no" S_NOPODSPEC="yes" ;;
                cocoapods=*) S_COCOAPODS="${setting#cocoapods=}" ;;
                frozen=*) S_FROZEN="${setting#frozen=}" ;;
                extra=*) S_EXTRA="${setting#extra=}" ;;
                stray=*) S_STRAY="${setting#stray=}" ;;
                link=*) S_LINK="${setting#link=}" ;;
                *)
                    echo "check-release: self-test: unknown setting '$setting'" >&2
                    exit 2
                    ;;
            esac
        done
    }
    # The repository a case describes. The release before this one is committed, with its baseline,
    # and tagged: on the line of main, on a side branch that main does not contain, or not at all.
    build_repo() {  # <directory>
        local directory="$1" tag_spec tag_name tag_baseline resources="$SELF_TEST_WORK/resources-$number"
        local tag_specs=()
        mkdir -p "$directory/Scripts" "$directory/Fixtures/API"
        scratch_git "$directory" init -q
        printf 'base\n' > "$directory/README"
        scratch_git "$directory" add README
        scratch_git "$directory" commit -q -m base
        # Several release tags in order, each with its baseline: tags=1.0.0:keep,2.0.0:removed. They take
        # the place of the one tag of the previous release below.
        if [ -n "$S_TAGS" ]; then
            IFS=, read -r -a tag_specs <<< "$S_TAGS"
            for tag_spec in "${tag_specs[@]}"; do
                tag_name="${tag_spec%%:*}"
                tag_baseline="${tag_spec#*:}"
                baseline_text "$tag_baseline" > "$directory/Fixtures/API/public-interface.txt"
                scratch_git "$directory" add -f Fixtures/API/public-interface.txt
                printf '%s\n' "$tag_name" > "$directory/marker"
                scratch_git "$directory" add marker
                scratch_git "$directory" commit -q -m "release $tag_name"
                scratch_git "$directory" tag "$tag_name"
            done
        fi
        # A release tag on a branch that main does not contain, such as a release that was never merged.
        if [ -n "$S_SIDETAG" ]; then
            scratch_git "$directory" switch -q -c unmerged
            printf 'unmerged\n' > "$directory/unmerged"
            scratch_git "$directory" add unmerged
            scratch_git "$directory" commit -q -m "a release that was not merged"
            scratch_git "$directory" tag "$S_SIDETAG"
            scratch_git "$directory" switch -q main
        fi
        if [ -n "$S_PREVIOUS" ] && [ -z "$S_TAGS" ]; then
            if [ "$S_TAG" = "side" ]; then
                scratch_git "$directory" switch -q -c side
            fi
            if [ "$S_TAG_BASELINE" = "yes" ]; then
                baseline_text "$S_OLD" > "$directory/Fixtures/API/public-interface.txt"
                scratch_git "$directory" add -f Fixtures/API/public-interface.txt
            else
                printf 'earlier\n' > "$directory/earlier"
                scratch_git "$directory" add earlier
            fi
            scratch_git "$directory" commit -q -m "the previous release"
            if [ "$S_TAG" != "missing" ]; then
                scratch_git "$directory" tag "$S_PREVIOUS"
            fi
            if [ "$S_TAG" = "side" ]; then
                scratch_git "$directory" switch -q main
            fi
        fi
        {
            if [ "$S_NODATE" = "yes" ]; then
                printf '## [%s]\n\n' "${S_NEWEST:-$S_VERSION}"
            else
                printf '## [%s] - %s\n\n' "${S_NEWEST:-$S_VERSION}" "$S_DATE"
            fi
            if [ -n "$S_SUBSECTION" ]; then
                printf '%s\n\n- a behaviour changed\n\n' "$S_SUBSECTION"
            fi
            if [ "$S_EMPTY" != "yes" ]; then
                printf -- '- a change\n'
            fi
            # What lies below the newest section: the heading of the previous release, the text of the
            # case with its escapes (below=), or nothing at all (below=none).
            if [ "$S_BELOW" = "none" ]; then
                :
            elif [ -n "$S_BELOW" ]; then
                printf '\n%b\n' "$S_BELOW"
            elif [ -n "$S_PREVIOUS" ]; then
                printf '\n## [%s] - 2025-10-11\n\n- earlier\n' "$S_PREVIOUS"
            fi
        } > "$directory/CHANGELOG.md"
        # The link lines of the case, with the escapes turned into line feeds.
        if [ -n "$S_LINKS" ]; then
            printf '\n%b\n' "$S_LINKS" >> "$directory/CHANGELOG.md"
        fi
        printf "Pod::Spec.new do |s|\n  s.version = '%s'\nend\n" "$S_PODSPEC" > "$directory/$podspec_name"
        {
            printf 'DEVKIT_CONF_VERSION=1\nMODULE="Lib"\n'
            if [ "$S_FROZEN" = "yes" ]; then
                printf 'FROZEN_POD_VERSION="%s"\n' "$FROZEN_POD_VERSION"
            fi
            if [ "$S_COCOAPODS" != "unset" ]; then
                printf 'COCOAPODS="%s"\n' "$S_COCOAPODS"
            fi
            if [ -n "$S_EXTRA" ]; then
                printf '%s\n' "$S_EXTRA"
            fi
        } > "$directory/devkit.conf"
        mkdir -p "$directory/Fixtures/API"
        baseline_text "$S_NEW" > "$directory/Fixtures/API/public-interface.txt"
        scratch_git "$directory" add -f CHANGELOG.md "$podspec_name" devkit.conf Fixtures/API/public-interface.txt
        # The supported-versions table of SECURITY.md, with the escapes of the case turned into line feeds.
        if [ -n "$S_SECURITY" ]; then
            printf '%b\n' "$S_SECURITY" > "$directory/SECURITY.md"
            scratch_git "$directory" add SECURITY.md
        fi
        scratch_git "$directory" commit -q -m "the release"
        # The release job runs on the tag of the release itself.
        if [ "$S_HEADTAG" = "yes" ]; then
            scratch_git "$directory" tag "$S_VERSION"
        fi
        if [ "$S_NOPODSPEC" = "yes" ]; then
            rm -f "$directory/$podspec_name"
        fi
        if [ -n "$S_STRAY" ]; then
            mkdir -p "$(dirname "$directory/$S_STRAY")"
            printf 'left over\n' > "$directory/$S_STRAY"
        fi
        # A link in the root to a file that is not there.
        if [ -n "$S_LINK" ]; then
            ln -s no-such-file "$directory/$S_LINK"
        fi
        if [ "$S_NOCHANGELOG" = "yes" ]; then
            rm -f "$directory/CHANGELOG.md"
        fi
        # The resource folder of the scenario: this script as it is run, the loader of devkit.conf, and
        # the real check-api or a stub in its place.
        mkdir -p "$resources/Scripts/lib"
        cp "$DEVKIT_RESOURCES/Scripts/check-release.sh" "$resources/Scripts/check-release.sh"
        cp "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh" "$resources/Scripts/lib/devkit-conf.sh"
        cp "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh" "$resources/Scripts/lib/devkit-result.sh"
        if [ "$S_API" = "stub" ]; then
            printf '#!/bin/bash\necho "%s"\nexit %s\n' "$S_STUB_TEXT" "$S_STUB_STATUS" > "$resources/Scripts/check-api.sh"
        else
            cp "$DEVKIT_RESOURCES/Scripts/check-api.sh" "$resources/Scripts/check-api.sh"
        fi
        chmod +x "$resources/Scripts/check-release.sh" "$resources/Scripts/check-api.sh"
        if [ "$S_DIGESTER" != "none" ]; then
            # shellcheck disable=SC2016
            case "$S_DIGESTER" in
                ok) printf '#!/bin/bash\necho "no break"\nexit 0\n' ;;
                break) printf '#!/bin/bash\necho "check-api-digester: 1 breaking change detected in Lib since $1"\necho "  - removed func keep()"\nexit 1\n' ;;
                breaksingular) printf '#!/bin/bash\necho "1 breaking change detected in Lib:"\necho "  - removed func keep()"\nexit 1\n' ;;
                breakplural) printf '#!/bin/bash\necho "2 breaking changes detected in Lib:"\necho "  - removed func keep()"\nexit 1\n' ;;
                breakbare) printf '#!/bin/bash\necho "swift: command not found"\nexit 1\n' ;;
                breakstatus2) printf '#!/bin/bash\necho "check-api-digester: 1 breaking change detected in Lib since $1"\nexit 2\n' ;;
                breakmid) printf '#!/bin/bash\necho "note: 1 breaking change detected in Lib"\nexit 1\n' ;;
                fail) printf '#!/bin/bash\necho "cannot run for $1"\nexit 3\n' ;;
                noexec) printf '#!/bin/bash\necho "a break"\nexit 1\n' ;;
                *)
                    echo "check-release: self-test: no digester named '$S_DIGESTER'" >&2
                    exit 2
                    ;;
            esac > "$directory/Scripts/check-api-digester.sh"
            if [ "$S_DIGESTER" != "noexec" ]; then
                chmod +x "$directory/Scripts/check-api-digester.sh"
            fi
        fi
        # A clone that holds the last commit and the tag of the previous release, and nothing between.
        if [ "$S_SHALLOW" = "yes" ]; then
            env ${git_local[@]+"${git_local[@]}"} GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
                git clone -q --depth 1 --no-tags "file://$directory" "$directory-shallow"
            if [ -n "$S_PREVIOUS" ]; then
                scratch_git "$directory-shallow" fetch -q --depth 1 origin "refs/tags/$S_PREVIOUS:refs/tags/$S_PREVIOUS"
            fi
            cp -R "$directory/Scripts" "$directory-shallow/Scripts"
        fi
    }
    judge() {  # <name> <expected status> <expected text> <status> <output> <text that must be absent>
        if [ -z "$3" ]; then
            echo "check-release: self-test: the case '$1' names no text to look for, and every output holds the empty text" >&2
            exit 2
        fi
        total=$((total + 1))
        if [ "$4" -eq "$2" ] && grep -q -F -- "$3" <<< "$5" && { [ -z "$6" ] || ! grep -q -F -- "$6" <<< "$5"; }; then
            echo "check-release: self-test ok   $1"
        else
            failures=$((failures + 1))
            absent_note=""
            if [ -n "$6" ]; then
                absent_note=" without \"$6\""
            fi
            echo "check-release: self-test FAIL $1: expected status $2 and \"$3\"$absent_note, got status $4:" >&2
            sed -n '1,6p' <<< "$5" | sed 's/^/    /' >&2
        fi
    }
    run_case() {  # <name> <expected status> <expected text> [<setting>=<value> ...]
        local name="$1" expected_status="$2" expected_text="$3" directory output status=0 run_path="$PATH"
        local arguments=() actions_env=()
        shift 3
        # A name two cases have would let a named run stand for one of them, so the names are checked in every run.
        if grep -q -x -F -- "$name" <<< "$seen_names"; then
            echo "check-release: self-test: two cases are named '$name'" >&2
            exit 2
        fi
        seen_names="$seen_names$name"$'\n'
        if [ "$SELF_TEST_FILTER" -eq 1 ] && [ "$name" != "$SELF_TEST_CASE" ]; then
            return 0
        fi
        number=$((number + 1))
        reset_case
        apply "$@"
        case "$S_PYTHON" in
            real) ;;
            none) run_path="$no_python" ;;
            broken) run_path="$broken_python:$PATH" ;;
            *)
                echo "check-release: self-test: no python named '$S_PYTHON'" >&2
                exit 2
                ;;
        esac
        case "$S_GIT" in
            real) ;;
            nomergebase) run_path="$no_merge_base:$run_path" ;;
            oldgit) run_path="$old_git:$run_path" ;;
            notags) run_path="$no_tag_list:$run_path" ;;
            *)
                echo "check-release: self-test: no git named '$S_GIT'" >&2
                exit 2
                ;;
        esac
        directory="$SELF_TEST_WORK/case-$number"
        build_repo "$directory"
        if [ "$S_SHALLOW" = "yes" ]; then
            directory="$directory-shallow"
        fi
        if [ "$S_NOTES" = "yes" ]; then
            arguments=(--notes "$S_VERSION")
        else
            arguments=("$S_VERSION")
        fi
        # The self-test may itself run under GitHub Actions, and a case that does not ask for the
        # annotations must not get them.
        if [ "$S_ACTIONS" = "yes" ]; then
            actions_env=(GITHUB_ACTIONS=true)
        fi
        output="$(env ${git_local[@]+"${git_local[@]}"} -u GITHUB_ACTIONS ${actions_env[@]+"${actions_env[@]}"} \
            DEVKIT_REPO_ROOT="$directory" DEVKIT_RESOURCES="$SELF_TEST_WORK/resources-$number" DEVKIT_CONF="$directory/devkit.conf" \
            DEVKIT_WORK="$directory/.build/devkit" \
            PATH="$run_path" /bin/bash "$SELF_TEST_WORK/resources-$number/Scripts/check-release.sh" "${arguments[@]}" 2>&1)" || status=$?
        judge "$name" "$expected_status" "$expected_text" "$status" "$output" "$S_ABSENT"
    }

    run_case "an additive release passes with the reminder" 0 "lines were added to the interface" new=added
    run_case "the reminder is also an annotation under GitHub Actions" 0 "::warning::check-release: lines were added to the interface" new=added actions=yes
    run_case "the reminder is no annotation outside GitHub Actions" 0 "lines were added to the interface" new=added absent=::warning::
    run_case "no annotation is made under GitHub Actions when no line was added" 0 "agrees on 1.1.0" actions=yes absent=::warning::
    run_case "the reminder names an added case of a public enum" 0 "Review each one: a new case of a public enum" new=added
    run_case "the reminder names a protocol requirement added without a default" 0 "without a default implementation" new=added
    run_case "the reminder says when a requirement with a default is additive" 0 "its name is new to the protocol" new=added
    run_case "a removed line under the same major fails" 1 "needs a new major version" new=removed
    run_case "a removed line under a new major passes" 0 "agrees on 2.0.0" version=2.0.0 new=removed
    run_case "a breaking subsection in lower case under the same major fails" 1 "'### Breaking changes' subsection" "subsection=### breaking changes"
    run_case "a breaking subsection in title case under the same major fails" 1 "'### Breaking changes' subsection" "subsection=### Breaking Changes"
    run_case "a breaking subsection in upper case under the same major fails" 1 "'### Breaking changes' subsection" "subsection=### BREAKING CHANGES"
    run_case "a breaking subsection with blanks after it still fails" 1 "'### Breaking changes' subsection" "subsection=### Breaking changes   "
    run_case "a breaking subsection under a new major passes" 0 "agrees on 2.0.0" version=2.0.0 "subsection=### Breaking changes"
    # A declaration of breaking changes is a heading of any level, or a line that opens with bold text,
    # whose first word is "breaking": the rule refuses more than the one literal heading.
    run_case "a breaking heading with a colon fails and is quoted" 1 "the heading found: '### Breaking Changes:'" "subsection=### Breaking Changes:"
    run_case "a singular breaking heading fails" 1 "'### Breaking changes' subsection" "subsection=### Breaking change"
    run_case "a bare breaking heading fails" 1 "'### Breaking changes' subsection" "subsection=### Breaking"
    run_case "a deeper breaking heading fails" 1 "'### Breaking changes' subsection" "subsection=#### Breaking changes"
    run_case "a shallower breaking heading fails" 1 "'### Breaking changes' subsection" "subsection=## Breaking changes"
    run_case "a bold breaking line fails" 1 "'### Breaking changes' subsection" "subsection=**Breaking changes**"
    run_case "a breaking heading with a note fails" 1 "'### Breaking changes' subsection" "subsection=### Breaking changes (API)"
    run_case "a breaking heading with two blanks after the hashes fails" 1 "'### Breaking changes' subsection" "subsection=###  Breaking changes"
    run_case "a breaking heading with two blanks inside fails" 1 "'### Breaking changes' subsection" "subsection=### Breaking  changes"
    run_case "a breaking heading with an emoji in front fails" 1 "'### Breaking changes' subsection" "subsection=### $(printf '\360\237\222\245') Breaking changes"
    run_case "a heading that says there are no breaking changes passes" 0 "agrees on 1.1.0" "subsection=### No breaking changes"
    run_case "a heading about changes that do not break passes" 0 "agrees on 1.1.0" "subsection=### Non-breaking changes"
    run_case "a list item that names breaking changes passes" 0 "agrees on 1.1.0" "subsection=- Breaking changes"
    run_case "a bold line with underscores fails" 1 "'### Breaking changes' subsection" "subsection=__Breaking changes__"
    run_case "a heading indented by three blanks fails" 1 "'### Breaking changes' subsection" "subsection=   ### Breaking changes"
    run_case "a heading whose first word only starts like breaking passes" 0 "agrees on 1.1.0" "subsection=### Breakingnews"
    run_case "a line that mentions a breaking heading in a list item passes" 0 "agrees on 1.1.0" "subsection=- Fixed the ### Breaking changes heading of the docs"
    run_case "a heading indented by four blanks is code and passes" 0 "agrees on 1.1.0" "subsection=    ### Breaking changes"
    run_case "a heading with no date" 1 "has no heading of the form" nodate=yes
    run_case "a heading with nothing under it" 1 "has no notes under a heading for 1.1.0" empty=yes
    run_case "a version with two groups of digits" 2 "usage: devkit check-release" version=1.1
    run_case "a version with four groups of digits" 2 "usage: devkit check-release" version=1.1.0.1
    run_case "a version that starts with a dot" 2 "usage: devkit check-release" version=.1.0
    run_case "a version with a group of ten digits" 2 "usage: devkit check-release" version=1.1234567890.0
    run_case "a tag with a group that overflows a comparison is not a release tag" 1 "the changelog skips 1.5.0" version=1.6.1 tags=1.4.0:keep,1.5.0:keep,1.10000000000000000000.0:keep "below=## [1.4.0] - 2025-10-11\n\n- earlier"
    run_case "a podspec that is not there is exit 2, not a release that is not ready" 2 "does not exist" nopodspec=yes
    run_case "a changelog that is not there is exit 2" 2 "CHANGELOG.md does not exist" nochangelog=yes
    run_case "the notes of a changelog that is not there are exit 2" 2 "CHANGELOG.md does not exist" notes=yes nochangelog=yes
    run_case "the first release is not compared" 0 "no release below" previous=
    run_case "the newest heading is for another version" 1 "the newest changelog heading is for 1.2.0, not 1.1.0" newest=1.2.0
    run_case "an impossible date" 1 "not a day of the calendar" date=2026-02-30
    run_case "a date of the wrong form" 1 "where the release date belongs" date=soon
    run_case "a podspec at another version" 1 "the pod is frozen at" podspec=1.0.0
    run_case "the heading below is not a release version" 1 "is not a release version" previous=Unreleased
    run_case "the tag of the previous release is missing" 2 "is not in this repository" tag=missing
    run_case "a previous release that holds no baseline" 0 "holds no baseline" tagbaseline=no
    run_case "a status of the comparison that is not known" 2 "could not be compared" api=stub status=5 text=boom
    run_case "a crash of the comparison" 2 "could not be compared" api=stub status=1 text=boom
    run_case "the notes of a version" 0 "a change" notes=yes
    run_case "the notes of a version that has none" 1 "has no notes under a heading for 9.9.9" notes=yes newest=1.1.0 version=9.9.9
    run_case "no digester script: nothing is said about it" 0 "agrees on 1.1.0" absent=digester
    run_case "no python3: the problems found so far are listed" 2 "the pod is frozen at" python=none podspec=1.0.0 "absent=not a day of the calendar"
    run_case "no python3: the script says that it needs it" 2 "python3 is needed to read the release date" python=none
    run_case "a python3 that fails: the problems found so far are listed" 2 "the pod is frozen at" python=broken podspec=1.0.0 "absent=not a day of the calendar"
    run_case "a python3 that fails: the script says what it said" 2 "python3 could not check the release date" python=broken
    run_case "the digester finds a break under the same major" 1 "the digester reports a break" digester=break
    run_case "the digester finds no break" 0 "the digester finds no break" digester=ok
    # The digester is believed on status 1 only with the line that reports a break, which the tool
    # prints in the singular and in the plural, with the name of the script in front of it or not.
    run_case "the break line of the tool in the singular is a break" 1 "the digester reports a break" digester=breaksingular
    run_case "the break line of the tool in the plural is a break" 1 "the digester reports a break" digester=breakplural
    run_case "the output of the digester is printed with a break" 1 "removed func keep()" digester=break
    run_case "a digester that ends with status 1 and no break line could not compare" 2 "the digester could not compare with 1.0.0" digester=breakbare "absent=reports a break"
    run_case "the output of a digester that could not compare is quoted" 2 "swift: command not found" digester=breakbare
    run_case "a break line with status 2 is not a break" 2 "the digester could not compare with 1.0.0" digester=breakstatus2 "absent=reports a break"
    run_case "a break line in the middle of a line is not a break" 2 "the digester could not compare with 1.0.0" digester=breakmid "absent=reports a break"
    run_case "the digester is not asked under a new major" 0 "agrees on 2.0.0" version=2.0.0 digester=break absent=digester
    run_case "the digester cannot compare, and is told the previous release" 2 "cannot run for 1.0.0" digester=fail
    run_case "a digester that is there and is not executable" 2 "is not executable" digester=noexec
    run_case "the digester is not asked after a comparison that could not run" 2 "could not be compared" api=stub status=5 text=boom digester=break absent=digester
    run_case "the digester is told that the previous release holds no baseline" 0 "the digester was not run against 1.0.0" tagbaseline=no digester=ok
    run_case "the previous release on a side branch is not an ancestor" 1 "is not an ancestor of the commit being released" tag=side
    run_case "the previous release on a side branch fails under a new major too" 1 "is not an ancestor of the commit being released" tag=side version=2.0.0
    run_case "a shallow clone cannot be checked" 2 "git fetch --unshallow" shallow=yes
    run_case "a git that cannot say whether the tag is an ancestor" 2 "it could not be checked whether the tag 1.0.0 is an ancestor" git=nomergebase
    run_case "a git that does not know whether the clone is shallow" 2 "whether this clone is shallow" git=oldgit
    # The release before this one comes from the tags: the highest release tag below the version that
    # this commit reaches, and the heading below the newest one has to name it.
    run_case "a heading below that is not a release heading is named" 1 "is not a release version" "below=## 1.0.0 - 2025-10-11\n\n- earlier" new=removed
    run_case "a heading below with a v in front is named" 1 "is not a release version" "below=## v1.0.0 - 2025-10-11\n\n- earlier" new=removed
    run_case "a release tag that the changelog skips is named" 1 "the changelog skips 2.0.0" version=2.1.0 tags=1.0.0:keep,2.0.0:removed "below=## [1.0.0] - 2025-10-11\n\n- earlier" new=gone
    run_case "a duplicate heading is not lower than the version" 1 "which is not lower than 1.1.0" headtag=yes "below=## [1.1.0] - 2026-10-03\n\n- a change\n\n## [1.0.0] - 2025-10-11\n\n- earlier" new=removed
    run_case "a heading below that is higher than the version" 1 "which is not lower than 1.1.0" "below=## [1.2.0] - 2026-11-01\n\n- later"
    run_case "a reachable release tag and no heading below" 1 "has no heading below 1.1.0, and the release tag 1.0.0 is reachable" below=none
    run_case "a heading that looks like a release but is of another form is named" 1 "looks like a release heading" previous= "below=## Version 1.0.0 - 2025-10-11\n\n- earlier"
    run_case "a release heading with two blanks after the hashes is named" 1 "looks like a release heading" previous= "below=##  [1.0.0] - 2025-10-11\n\n- earlier"
    run_case "a release heading one level deeper is named" 1 "looks like a release heading" previous= "below=### [1.0.0] - 2025-10-11\n\n- earlier"
    run_case "a release heading with a capital V is named" 1 "looks like a release heading" previous= "below=## V1.0.0 - 2025-10-11\n\n- earlier"
    run_case "a level-2 heading that names no version is not a release" 0 "no release below" previous= "below=## Notes\n\n- x"
    run_case "a shallow clone of the first release cannot be checked" 2 "git fetch --unshallow" previous= shallow=yes
    run_case "a release tag above the version is not the previous release" 0 "agrees on 1.1.0" tags=1.0.0:keep,1.5.0:keep
    run_case "a release tag on a branch that main does not contain does not count" 0 "agrees on 1.2.0" version=1.2.0 sidetag=1.1.0 "below=## [1.0.0] - 2025-10-11\n\n- earlier"
    run_case "the tags are compared as numbers across a major version" 0 "agrees on 2.0.0" version=2.0.0 tags=1.2.0:keep,1.10.0:keep "below=## [1.10.0] - 2025-10-11\n\n- earlier"
    run_case "a major version of two digits is above one of one digit" 0 "agrees on 2.0.0" version=2.0.0 tags=1.0.0:keep,10.0.0:keep
    run_case "a patch version of two digits is above one of one digit" 0 "agrees on 1.0.3" version=1.0.3 tags=1.0.1:keep,1.0.10:keep "below=## [1.0.1] - 2025-10-11\n\n- earlier"
    run_case "a higher minor with a lower patch is above" 0 "agrees on 1.1.5" version=1.1.5 tags=1.0.0:keep,1.2.0:keep
    run_case "a higher major with a lower minor is above" 0 "agrees on 1.5.0" version=1.5.0 tags=1.0.0:keep,2.0.0:keep
    run_case "tags that are no release tags are ignored" 0 "no release below" tags=v1.0.0:keep,1.5.0-rc.1:keep,latest:keep,1.0:keep,1.0.0.1:keep below=none
    run_case "a git that cannot list the tags is exit 2" 2 "could not be listed" git=notags
    run_case "the tags are compared as numbers" 0 "agrees on 1.11.0" version=1.11.0 tags=1.2.0:keep,1.10.0:keep "below=## [1.10.0] - 2025-10-11\n\n- earlier"
    # The table of supported versions of SECURITY.md covers the release, or the release is not ready.
    run_case "a SECURITY.md row for the release passes" 0 "agrees on 1.1.0" "security=| Version | Supported |\n|---|---|\n| 1.1.x | yes |\n| earlier | no |"
    run_case "a SECURITY.md row for the release beside the older one passes" 0 "agrees on 1.2.0" version=1.2.0 "security=| 1.1.x | yes |\n| 1.2.x | yes |"
    run_case "a SECURITY.md table that stops at the older line fails" 1 "SECURITY.md has no row for 1.2.x" version=1.2.0 "security=| Version | Supported |\n|---|---|\n| 1.1.x | yes |"
    run_case "a SECURITY.md row for the release that says no fails" 1 "SECURITY.md lists 1.2.x as not supported" version=1.2.0 "security=| 1.2.x | no |\n| 1.1.x | yes |"
    run_case "a SECURITY.md row of the form M.x in capitals covers the release" 0 "agrees on 1.1.0" "security=| 1.X | YES |"
    run_case "a SECURITY.md that holds no table is exit 2" 2 "no supported-versions table that check-release can read" "security=# Security policy\n\nWrite to us."
    # A changelog that uses link references says the release in them.
    run_case "the link lines of the release and of Unreleased pass" 0 "agrees on 1.1.0" "links=[Unreleased]: https://example.invalid/compare/1.1.0...HEAD\n[1.1.0]: https://example.invalid/compare/1.0.0...1.1.0"
    run_case "a footer without the line of the release fails" 1 "has no '[1.1.0]:' line" "links=[Unreleased]: https://example.invalid/compare/1.1.0...HEAD\n[1.0.0]: https://example.invalid/tree/1.0.0"
    run_case "an Unreleased link that compares from an older release fails" 1 "the [Unreleased] link of CHANGELOG.md is" "links=[Unreleased]: https://example.invalid/compare/1.0.0...HEAD\n[1.1.0]: https://example.invalid/compare/1.0.0...1.1.0"
    # A repository without a pod says so in devkit.conf with COCOAPODS="none". Nothing of a pod is checked
    # then, and everything else is. Silence is not that statement: without it a pod is expected.
    run_case "a repository without a pod and without a podspec passes" 0 "agrees on 1.1.0, released 2026-10-03." pod=none absent=pod
    run_case "without a pod a removed line still needs a new major" 1 "needs a new major version" pod=none new=removed
    run_case "without a pod the SECURITY.md table is still read" 1 "SECURITY.md has no row for 1.1.x" pod=none "security=| 1.0.x | yes |"
    run_case "no pod declared beside the podspec of the module is exit 2" 2 "Lib.podspec is in the repository root" pod=none nopodspec=no
    run_case "no pod declared beside a podspec of another name is exit 2" 2 "Other.podspec is in the repository root" pod=none stray=Other.podspec
    run_case "no pod declared beside a JSON podspec is exit 2" 2 "Other.podspec.json is in the repository root" pod=none stray=Other.podspec.json
    run_case "no pod declared beside a podspec link that leads nowhere is exit 2" 2 "Other.podspec is in the repository root" pod=none link=Other.podspec
    run_case "no pod declared with a podspec in a subfolder passes" 0 "agrees on 1.1.0" pod=none stray=Examples/Demo.podspec
    run_case "no pod declared beside a hidden podspec is exit 2" 2 ".Hidden.podspec is in the repository root" pod=none stray=.Hidden.podspec
    run_case "no pod declared beside a hidden JSON podspec is exit 2" 2 ".Hidden.podspec.json is in the repository root" pod=none stray=.Hidden.podspec.json
    run_case "no pod declared beside a hidden podspec link that leads nowhere is exit 2" 2 ".Hidden.podspec is in the repository root" pod=none link=.Hidden.podspec
    run_case "no pod declared beside a file named only .podspec is exit 2" 2 ".podspec is in the repository root" pod=none stray=.podspec
    run_case "no pod declared with a hidden podspec in a subfolder passes" 0 "agrees on 1.1.0" pod=none stray=Examples/.Demo.podspec
    run_case "no pod declared with a frozen version is exit 2" 2 "also sets FROZEN_POD_VERSION" pod=none frozen=yes
    run_case "no pod declared with a named podspec is exit 2" 2 "also sets PODSPEC" pod=none 'extra=PODSPEC="Lib.podspec"'
    run_case "a COCOAPODS value other than none is exit 2" 2 'must be "none" or not set' pod=none cocoapods=no
    run_case "an empty COCOAPODS value is exit 2" 2 'must be "none" or not set' pod=none cocoapods=
    run_case "no pod declared with an empty frozen version is exit 2" 2 "also sets FROZEN_POD_VERSION" pod=none 'extra=FROZEN_POD_VERSION=""'
    run_case "no pod declared with an empty podspec name is exit 2" 2 "also sets PODSPEC" pod=none 'extra=PODSPEC=""'
    run_case "a repository with a pod and no frozen version is exit 2" 2 "must set FROZEN_POD_VERSION" frozen=no
    run_case "silence about the pod is exit 2 even with no podspec" 2 "must set FROZEN_POD_VERSION" frozen=no nopodspec=yes

    if [ "$total" -eq 0 ]; then
        if [ "$SELF_TEST_FILTER" -eq 1 ]; then
            echo "check-release: self-test: no case named '$SELF_TEST_CASE'" >&2
        else
            echo "check-release: self-test: no case ran" >&2
        fi
        exit 2
    fi
    if [ "$failures" -gt 0 ]; then
        echo "check-release: self-test: $failures of $total cases failed" >&2
        exit 1
    fi
    echo "check-release: self-test: $total cases of the decisions of this script, all ok."
    exit 0
}

if [ "${1:-}" = "--self-test" ]; then
    if [ "$#" -gt 2 ]; then
        echo "usage: devkit check-release --self-test [<case name>]" >&2
        exit 2
    fi
    if [ "$#" -eq 2 ]; then
        SELF_TEST_CASE="$2"
        SELF_TEST_FILTER=1
    fi
    self_test
fi

# The release headings of the changelog, for a caller that needs the newest version or every release (a CI step, a README check).
if [ "${1:-}" = "--latest" ] || [ "${1:-}" = "--releases" ]; then
    READ_MODE="${1#--}"
    if [ "$#" -gt 2 ]; then
        echo "usage: devkit check-release --latest|--releases [<changelog file>]" >&2
        exit 2
    fi
    case "${2:-}" in
        "") READ_FILE="$CHANGELOG" ;;
        /*) READ_FILE="$2" ;;
        *) READ_FILE="$ROOT/$2" ;;
    esac
    if [ ! -f "$READ_FILE" ]; then
        echo "check-release: ${READ_FILE#"$ROOT"/} does not exist" >&2
        exit 2
    fi
    # shellcheck source=SCRIPTDIR/lib/changelog-headings.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/changelog-headings.sh"
    READ_ROWS="$(mktemp "${TMPDIR:-/tmp}/check-release-rows.XXXXXX")" || exit 2
    READ_STATUS=0
    if [ "$READ_MODE" = latest ]; then
        changelog_read "$READ_FILE" 1 "$READ_ROWS" || READ_STATUS=$?
    else
        changelog_read "$READ_FILE" 0 "$READ_ROWS" || READ_STATUS=$?
    fi
    if [ "$READ_STATUS" -eq 0 ] || [ "$READ_MODE" = releases ]; then
        tr '\t' ' ' < "$READ_ROWS"
    fi
    if [ "$READ_STATUS" -eq 0 ]; then
        if [ "$READ_MODE" = latest ]; then
            devkit_result_write --string version "$(cut -f1 "$READ_ROWS")" --string date "$(cut -f2 "$READ_ROWS")"
        else
            devkit_result_write --rows releases version:str,date:str "$READ_ROWS"
        fi
    fi
    rm -f "$READ_ROWS"
    exit "$READ_STATUS"
fi

NOTES=0
if [ "${1:-}" = "--notes" ]; then
    NOTES=1
    shift
fi
VERSION="${1:-}"

# The checks of this script are case patterns, because a regular-expression match is undefined
# in POSIX sh. A version is three groups of digits joined by dots, such as 1.1.0: nothing but
# digits and dots, no leading, trailing or doubled dot, and exactly two dots.
valid_version() {
    case "$1" in
        '' | .* | *. | *..* | *[!0123456789.]* | *.*.*.*) return 1 ;;
        # Ten digits in a row: a group too long for the integer test that compares versions, which
        # fails with a status of its own and lets the comparison go on to the next group.
        *[0123456789][0123456789][0123456789][0123456789][0123456789][0123456789][0123456789][0123456789][0123456789][0123456789]*) return 1 ;;
        *.*.*) return 0 ;;
    esac
    return 1
}

if ! valid_version "$VERSION"; then
    echo "usage: devkit check-release [--notes] <version>, a version such as 1.1.0" >&2
    exit 2
fi

# A file that is not there says nothing about the release: the comparison could not be made.
if [ ! -f "$CHANGELOG" ]; then
    echo "check-release: ${CHANGELOG#"$ROOT"/} does not exist" >&2
    exit 2
fi

# The lines between the version's heading and the next release heading, without the blank lines
# at either end. Empty when the version has no heading or nothing under it.
notes() {
    awk -v heading="## [$VERSION]" '
        index($0, heading) == 1 { inside = 1; next }
        inside && /^## \[/ { exit }
        inside { lines[++count] = $0 }
        END {
            first = 1; while (first <= count && lines[first] == "") first++
            last = count; while (last >= first && lines[last] == "") last--
            for (line = first; line <= last; line++) print lines[line]
        }
    ' "$CHANGELOG"
}

if [ "$NOTES" -eq 1 ]; then
    TEXT="$(notes)"
    if [ -z "$TEXT" ]; then
        echo "check-release: CHANGELOG.md has no notes under a heading for $VERSION" >&2
        exit 1
    fi
    printf '%s\n' "$TEXT"
    exit 0
fi

# The settings of the repository. With a pod: the version it is frozen at, and the podspec, which is
# named after MODULE unless PODSPEC names it. A name that is wrong makes the script read a file that is
# not there, which is not a release that is not ready. Without a pod: COCOAPODS="none", and nothing
# that speaks of a pod beside it.
# shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
devkit_conf_load || exit $?

# COCOAPODS="none" and something that speaks of a pod: what to check cannot be told.
contradiction() {  # <the rest of the sentence>
    echo "check-release: devkit.conf sets COCOAPODS=\"none\"$1" >&2
    exit 2
}

HAS_POD=1
if [ -n "${COCOAPODS+set}" ]; then
    if [ "$COCOAPODS" != "none" ]; then
        echo "check-release: COCOAPODS in devkit.conf must be \"none\" or not set (found '$COCOAPODS')" >&2
        exit 2
    fi
    HAS_POD=0
    if [ -n "${FROZEN_POD_VERSION+set}" ]; then
        contradiction " and also sets FROZEN_POD_VERSION: a repository without a pod has no frozen version"
    fi
    if [ -n "${PODSPEC+set}" ]; then
        contradiction " and also sets PODSPEC: a repository without a pod names no podspec"
    fi
    # Any name counts: a podspec that no setting names is the one that would go unnoticed. A hidden
    # name counts too, and a pattern matches one only under dotglob, which is on for this search alone.
    shopt -s dotglob
    for LEFTOVER in "$ROOT"/*.podspec "$ROOT"/*.podspec.json; do
        # A link that leads nowhere is still a name in the root, and -e alone does not see it.
        if [ -e "$LEFTOVER" ] || [ -L "$LEFTOVER" ]; then
            contradiction ", but ${LEFTOVER#"$ROOT"/} is in the repository root: remove the file or the setting"
        fi
    done
    shopt -u dotglob
else
    if [ -z "${FROZEN_POD_VERSION-}" ]; then
        echo "check-release: devkit.conf must set FROZEN_POD_VERSION (or COCOAPODS=\"none\" in a repository without a pod)" >&2
        exit 2
    fi
    if [ -z "${PODSPEC-}" ]; then
        echo "check-release: devkit.conf must set MODULE or PODSPEC, which name the podspec" >&2
        exit 2
    fi
    if [ ! -f "$PODSPEC" ]; then
        echo "check-release: the podspec ${PODSPEC#"$ROOT"/} does not exist; PODSPEC in devkit.conf names it" >&2
        exit 2
    fi
fi

PROBLEMS=()

# The problems found so far, as the final report prints them. A script that has to stop before the
# end prints them first, so that the reason it stops is not the only thing the releaser learns.
report_problems() {
    if [ "${#PROBLEMS[@]}" -gt 0 ]; then
        echo "check-release: $VERSION is not ready to release:" >&2
        printf '  - %s\n' "${PROBLEMS[@]}" >&2
    fi
    # What the digester printed when it found a break, so that the break is read here and not looked
    # up in another run.
    if [ -n "${DIGEST_DETAIL:-}" ]; then
        echo "check-release: the digester said:" >&2
        printf '%s\n' "$DIGEST_DETAIL" | sed -n '1,20p' | sed 's/^/    /' >&2
    fi
}

if [ -z "$(notes)" ]; then
    PROBLEMS+=("CHANGELOG.md has no notes under a heading for $VERSION")
fi

if [ "$HAS_POD" -eq 1 ]; then
    PODSPEC_VERSION="$(sed -n "s/^ *s\.version *= *'\([^']*\)'.*/\1/p" "$PODSPEC")"
    if [ "$PODSPEC_VERSION" != "$FROZEN_POD_VERSION" ]; then
        PROBLEMS+=("the podspec names version '$PODSPEC_VERSION'; the pod is frozen at $FROZEN_POD_VERSION")
    fi
fi

# Whether a day exists is asked of python3, and a machine without it must say so: a missing
# interpreter is not a bad date.
if ! python3 -c 'import datetime' > /dev/null 2>&1; then
    report_problems
    echo "check-release: python3 is needed to read the release date, and it does not run on this machine" >&2
    exit 2
fi

# A release date is four digits, a dash, two digits, a dash and two digits, such as 2026-10-03.
# Whether that day exists is asked of python3 below.
valid_date_form() {
    case "$1" in
        [0123456789][0123456789][0123456789][0123456789]-[0123456789][0123456789]-[0123456789][0123456789]) return 0 ;;
    esac
    return 1
}

# The version and the date of the newest release heading, '## [version] - date'. sed prints them
# only when the whole heading has that form, and it reads the heading as bytes, so that no locale
# stops it on a character of the heading. A heading with an empty version does not have the form.
NEWEST="$(grep -m 1 -E '^## \[' "$CHANGELOG" || true)"
HEADING_VERSION="$(printf '%s\n' "$NEWEST" | LC_ALL=C sed -n 's/^## \[\([^]]*\)\] - \(.*\)$/\1/p')"
HEADING_DATE="$(printf '%s\n' "$NEWEST" | LC_ALL=C sed -n 's/^## \[\([^]]*\)\] - \(.*\)$/\2/p')"
if [ -n "$HEADING_VERSION" ]; then
    if [ "$HEADING_VERSION" != "$VERSION" ]; then
        PROBLEMS+=("the newest changelog heading is for $HEADING_VERSION, not $VERSION")
    elif ! valid_date_form "$HEADING_DATE"; then
        PROBLEMS+=("the changelog heading of $VERSION has '$HEADING_DATE' where the release date belongs")
    elif ! DATE_CHECK="$(python3 -c 'import datetime, sys; datetime.date.fromisoformat(sys.argv[1])' "$HEADING_DATE" 2>&1)"; then
        case "$DATE_CHECK" in
            *ValueError*)
                PROBLEMS+=("the changelog heading of $VERSION has '$HEADING_DATE', which is not a day of the calendar")
                ;;
            *)
                report_problems
                echo "check-release: python3 could not check the release date: $DATE_CHECK" >&2
                exit 2
                ;;
        esac
    fi
else
    PROBLEMS+=("CHANGELOG.md has no heading of the form '## [version] - date'")
fi

# SECURITY.md, when the repository has one, must cover the release in its table of supported versions.
# A row of the table is '| 1.2.x | yes |': a version cell that opens with a digit and a cell that says yes or no, in
# any letter case. The cell covers the release when it is M.m.x, M.m.*, M.x or M.* for the major and the minor
# of the version; a covering row that says no wins over one that says yes. The header, the rule under it
# and the rows of an older line that still say yes are not a problem. A file with no such row is not a table this
# script can read, and that is exit 2, never a pass. Read as bytes, so that a locale cannot stop awk on a byte.
SECURITY_FILE="$ROOT/SECURITY.md"
if [ -f "$SECURITY_FILE" ]; then
    SECURITY_LINE="${VERSION%.*}"
    SECURITY_ROW="$SECURITY_LINE.x"
    if ! SECURITY_READ="$(LC_ALL=C awk -v major="${VERSION%%.*}" -v minor="${SECURITY_LINE#*.}" '
        function trim(text) { gsub(/^[ \t]+|[ \t]+$/, "", text); return text }
        BEGIN { FS = "|"; readable = 0; state = "none" }
        /^[ \t]*\|/ {
            version = trim($2); supported = tolower(trim($3))
            if (version ~ /^[0123456789]/ && (supported == "yes" || supported == "no")) {
                readable = 1
                count = split(version, part, ".")
                last = tolower(part[count])
                covers = 0
                if (count == 3 && part[1] == major && part[2] == minor && (last == "x" || last == "*")) covers = 1
                if (count == 2 && part[1] == major && (last == "x" || last == "*")) covers = 1
                if (covers && supported == "no") state = "no"
                else if (covers && state != "no") state = "yes"
            }
        }
        END { print readable, state }
    ' "$SECURITY_FILE")"; then
        report_problems
        echo "check-release: SECURITY.md could not be read" >&2
        exit 2
    fi
    case "$SECURITY_READ" in
        "0 "*)
            report_problems
            echo "check-release: SECURITY.md has no supported-versions table that check-release can read (rows like '| $SECURITY_ROW | yes |')" >&2
            exit 2
            ;;
        "1 none") PROBLEMS+=("SECURITY.md has no row for $SECURITY_ROW in its supported-versions table (add '| $SECURITY_ROW | yes |')") ;;
        "1 no") PROBLEMS+=("SECURITY.md lists $SECURITY_ROW as not supported") ;;
    esac
fi

# A changelog that uses link references, lines of the form '[label]: url', has to say the release in them: a
# '[<version>]:' line, and a '[Unreleased]:' line, when it has one, that compares from this version
# ('.../compare/<version>...HEAD'). A '## [Unreleased]' heading whose line is missing would render as plain
# text. A changelog with no link line is not asked for any. Read as bytes, like the headings above.
if ! LINK_READ="$(LC_ALL=C awk -v version="$VERSION" '
    BEGIN { links = 0; has_version = 0; heading = 0; unreleased = "-" }
    /^## \[Unreleased\]/ { heading = 1 }
    /^\[[^]]+\]:[ \t]+[^ \t]/ {
        links++
        label = $0; sub(/^\[/, "", label); sub(/\].*$/, "", label)
        url = $0; sub(/^\[[^]]+\]:[ \t]+/, "", url); sub(/[ \t].*$/, "", url)
        if (label == version) has_version = 1
        if (label == "Unreleased") unreleased = url
    }
    END { print links, has_version, heading, unreleased }
' "$CHANGELOG")"; then
    report_problems
    echo "check-release: the link lines of CHANGELOG.md could not be read" >&2
    exit 2
fi
read -r LINK_COUNT LINK_HAS_VERSION LINK_HEADING LINK_UNRELEASED <<< "$LINK_READ"
if [ "$LINK_COUNT" -gt 0 ]; then
    if [ "$LINK_HAS_VERSION" -eq 0 ]; then
        PROBLEMS+=("CHANGELOG.md uses link references and has no '[$VERSION]:' line")
    fi
    if [ "$LINK_UNRELEASED" != "-" ]; then
        if [ "${LINK_UNRELEASED##*/compare/}" != "$VERSION...HEAD" ] || [ "$LINK_UNRELEASED" = "${LINK_UNRELEASED##*/compare/}" ]; then
            PROBLEMS+=("the [Unreleased] link of CHANGELOG.md is '$LINK_UNRELEASED': it must compare from $VERSION, '.../compare/$VERSION...HEAD'")
        fi
    elif [ "$LINK_HEADING" -eq 1 ]; then
        PROBLEMS+=("CHANGELOG.md has a '## [Unreleased]' heading and no '[Unreleased]:' link line, while it uses link references")
    fi
fi

# The release before this one. It has no meaning when the newest heading is for another version,
# which is a problem already. It comes from the tags: the highest release tag below the version that
# this commit reaches, and the heading below the newest one has to name it. A history that is cut
# short cannot say which tags are below the version, so a shallow clone is never a pass.
version_less() {  # <a> <b>: whether version a is lower than version b, group by group
    local a_major a_minor a_patch b_major b_minor b_patch
    IFS=. read -r a_major a_minor a_patch <<< "$1"
    IFS=. read -r b_major b_minor b_patch <<< "$2"
    [ "$a_major" -lt "$b_major" ] && return 0
    [ "$a_major" -gt "$b_major" ] && return 1
    [ "$a_minor" -lt "$b_minor" ] && return 0
    [ "$a_minor" -gt "$b_minor" ] && return 1
    [ "$a_patch" -lt "$b_patch" ]
}

# The forms of a release heading that this script reads: '## [1.0.0]', '## v1.0.0' and '## 1.0.0'.
release_heading_form() {
    case "$1" in
        "## ["* | "## v"[0123456789]* | "## "[0123456789]*) return 0 ;;
    esac
    return 1
}

COULD_NOT_COMPARE=0
PREVIOUS=""
if [ "$HEADING_VERSION" = "$VERSION" ]; then
    # Only true and false are answers. Whatever else git prints, its error included, is kept for
    # the message below, so the status of the command is not needed. A git before 2.15 does not
    # know the flag and prints it back: that is no answer.
    SHALLOW="$(git -C "$ROOT" rev-parse --is-shallow-repository 2>&1)" || true
    if [ "$SHALLOW" = "true" ]; then
        PROBLEMS+=("this clone is shallow, so it cannot be told from the tags which release is below $VERSION, nor checked that it is an ancestor of the commit being released: git fetch --unshallow --tags")
        COULD_NOT_COMPARE=1
    elif [ "$SHALLOW" != "false" ]; then
        PROBLEMS+=("it could not be asked whether this clone is shallow, so it cannot be told from the tags which release is below $VERSION (git said '$SHALLOW'; git 2.15 or later is needed)")
        COULD_NOT_COMPARE=1
    elif ! MERGED_TAGS="$(git -C "$ROOT" tag --merged HEAD 2>&1)"; then
        PROBLEMS+=("the tags that this commit reaches could not be listed (git said '$(printf '%s\n' "$MERGED_TAGS" | sed -n '1p')')")
        COULD_NOT_COMPARE=1
    else
        TAG_BELOW=""
        while IFS= read -r TAG; do
            if valid_version "$TAG" && version_less "$TAG" "$VERSION"; then
                if [ -z "$TAG_BELOW" ] || version_less "$TAG_BELOW" "$TAG"; then
                    TAG_BELOW="$TAG"
                fi
            fi
        done <<< "$MERGED_TAGS"
        # The heading right below the newest release heading, if it is one or looks like one: any
        # '## [' heading, or a heading of level 2 or more that opens with a version, in brackets or not
        # and with or without a v, or with the word Version or Release in front of it. Another heading
        # is part of the notes. Only '## [', '## v1' and '## 1' are forms that this script reads, and a
        # heading of the others is named below instead of being taken for the notes of a first release.
        PREVIOUS_HEADING="$(LC_ALL=C awk '/^## \[/ && !seen { seen = 1; next } seen && (/^## \[/ || /^##+[ \t]*(\[|[vV])?[0-9]+\.[0-9]/ || /^##+[ \t]+([Vv]ersion|[Rr]elease)[ \t]+[vV]?[0-9]/) { print; exit }' "$CHANGELOG")"
        if [ -z "$PREVIOUS_HEADING" ]; then
            if [ -z "$TAG_BELOW" ]; then
                echo "check-release: CHANGELOG.md has no release below $VERSION, so the interface was not compared."
            else
                PROBLEMS+=("CHANGELOG.md has no heading below $VERSION, and the release tag $TAG_BELOW is reachable: the changelog skips $TAG_BELOW")
            fi
        elif ! release_heading_form "$PREVIOUS_HEADING"; then
            PROBLEMS+=("the changelog has a heading below $VERSION that looks like a release heading and is not of a form this script reads, '## [x.y.z] - date': '$PREVIOUS_HEADING'")
        else
            HEADING_BELOW="$(printf '%s\n' "$PREVIOUS_HEADING" | LC_ALL=C sed -n 's/^## \[\([^]]*\)\].*$/\1/p')"
            if ! valid_version "$HEADING_BELOW"; then
                PROBLEMS+=("the changelog heading below $VERSION is not a release version: '$PREVIOUS_HEADING'")
            elif ! version_less "$HEADING_BELOW" "$VERSION"; then
                PROBLEMS+=("the changelog heading below $VERSION is for $HEADING_BELOW, which is not lower than $VERSION")
            elif [ -n "$TAG_BELOW" ] && version_less "$HEADING_BELOW" "$TAG_BELOW"; then
                PROBLEMS+=("the highest release tag below $VERSION that this commit reaches is $TAG_BELOW, but the heading below is for $HEADING_BELOW: the changelog skips $TAG_BELOW")
            else
                PREVIOUS="$HEADING_BELOW"
            fi
        fi
    fi
fi

if [ -n "$PREVIOUS" ]; then
    RAISES_MAJOR=0
    if [ "${VERSION%%.*}" -gt "${PREVIOUS%%.*}" ]; then
        RAISES_MAJOR=1
    fi
    # A declaration of breaking changes is a heading of any level, or a line that opens with bold text,
    # whose first word is "breaking": blanks, punctuation and an emoji may stand before it, and
    # whatever follows is free. A heading that says there are none, such as "No breaking changes", and
    # a list item do not open with that word. A rule that refuses more is the safe direction here.
    BREAKING_LINE="$(LC_ALL=C grep -i -E -m 1 '^ {0,3}(#{1,6}|\*\*|__)[^[:alnum:]]*breaking([^[:alnum:]]|$)' <<< "$(notes)" || true)"
    if [ -n "$BREAKING_LINE" ] && [ "$RAISES_MAJOR" -eq 0 ]; then
        PROBLEMS+=("the notes of $VERSION have a '### Breaking changes' subsection (the heading found: '$BREAKING_LINE'): that needs a new major version, and $VERSION does not raise the major version of $PREVIOUS")
    fi
    if ! git -C "$ROOT" rev-parse --verify --quiet "refs/tags/$PREVIOUS^{commit}" > /dev/null; then
        PROBLEMS+=("the tag $PREVIOUS of the release below $VERSION is not in this repository, so the interface cannot be compared: git fetch --tags")
        COULD_NOT_COMPARE=1
    else
        # The release before this one has to be part of the history of this one. A tag on a side
        # branch compares the interface with a release that this commit does not follow. The clone is
        # known to be whole at this point, which git merge-base --is-ancestor needs: in a shallow clone
        # it says no for a tag that is an ancestor.
        ANCESTOR_STATUS=0
        git -C "$ROOT" merge-base --is-ancestor "refs/tags/$PREVIOUS^{commit}" HEAD || ANCESTOR_STATUS=$?
        case "$ANCESTOR_STATUS" in
            0) ;;
            1)
                PROBLEMS+=("the tag $PREVIOUS of the release below $VERSION is not an ancestor of the commit being released: $VERSION does not follow $PREVIOUS, so the comparison of the interface does not say what changed since it")
                ;;
            *)
                PROBLEMS+=("it could not be checked whether the tag $PREVIOUS is an ancestor of the commit being released (git merge-base exit status $ANCESTOR_STATUS)")
                COULD_NOT_COMPARE=1
                ;;
        esac
        DELTA_STATUS=0
        # Whether a line of the text of the comparison starts with a prefix. Plain pattern matching: no pipe that a reader can close
        # early, so a long delta cannot change the answer.
        delta_has_line_starting() {
            case "$DELTA" in
                "$1"* | *$'\n'"$1"*) return 0 ;;
            esac
            return 1
        }
        # The comparison has a result of its own, which is not the result of this command.
        DELTA="$(env -u DEVKIT_RESULT "$DEVKIT_RESOURCES/Scripts/check-api.sh" --since "$PREVIOUS" 2>&1)" || DELTA_STATUS=$?
        case "$DELTA_STATUS" in
            0)
                # Lines that were only added, and a release that holds no baseline, end with 0 as well: the text says which.
                if delta_has_line_starting "Added"; then
                    REMINDER="check-release: lines were added to the interface since $PREVIOUS. Review each one: a new case of a public enum, a protocol requirement added without a default implementation and an overload that makes an existing call ambiguous are breaking and need a new major version; a requirement with a default implementation is additive only when its name is new to the protocol and to its extensions."
                    echo "$REMINDER"
                    if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
                        echo "::warning::$REMINDER"
                    fi
                elif delta_has_line_starting "check-api: $PREVIOUS holds no baseline at "; then
                    echo "check-release: the interface was not compared with $PREVIOUS: that release holds no baseline."
                fi
                ;;
            1)
                # A script that stops on an error exits with 1 as well, so the exit code
                # counts only with the heading of the lines that were removed or changed.
                case "$DELTA" in
                    *"Removed or changed"*)
                        if [ "$RAISES_MAJOR" -eq 0 ]; then
                            PROBLEMS+=("the interface lost or changed lines since $PREVIOUS (devkit check-api --since $PREVIOUS lists them): that needs a new major version, and $VERSION does not raise the major version of $PREVIOUS")
                        fi
                        ;;
                    *)
                        PROBLEMS+=("the interface could not be compared with $PREVIOUS: $(printf '%s\n' "$DELTA" | sed -n '1p')")
                        COULD_NOT_COMPARE=1
                        ;;
                esac
                ;;
            *)
                PROBLEMS+=("the interface could not be compared with $PREVIOUS: $(printf '%s\n' "$DELTA" | sed -n '1p')")
                COULD_NOT_COMPARE=1
                ;;
        esac
        if [ -e "$ROOT/Scripts/check-api-digester.sh" ] && [ ! -x "$ROOT/Scripts/check-api-digester.sh" ]; then
            # A digester that cannot start is not a reason to pass: the hook would be dead and
            # the release would say nothing about it.
            PROBLEMS+=("Scripts/check-api-digester.sh is there and is not executable, so the digester did not run: chmod +x Scripts/check-api-digester.sh")
            COULD_NOT_COMPARE=1
        elif [ -x "$ROOT/Scripts/check-api-digester.sh" ]; then
            if [ "$DELTA_STATUS" -eq 0 ] && delta_has_line_starting "check-api: $PREVIOUS holds no baseline at "; then
                echo "check-release: the digester was not run against $PREVIOUS: that release holds no baseline."
            elif [ "$RAISES_MAJOR" -eq 0 ] && [ "$COULD_NOT_COMPARE" -eq 0 ]; then
                DIGEST_STATUS=0
                DIGEST="$("$ROOT/Scripts/check-api-digester.sh" "$PREVIOUS" 2>&1)" || DIGEST_STATUS=$?
                # The contract of the digester: status 0 is no break, and status 1 is a break only with a
                # line 'N breaking change(s) detected in <module>', which the wrapper in DMAction prints
                # behind the name of the script and the tool prints without it. Anything else, such as a
                # tool that is missing and ends with status 1 too, is a comparison that could not be made.
                DIGEST_BREAK="$(LC_ALL=C grep -E -m 1 '^(check-api-digester: )?[0-9]+ breaking changes? detected in ' <<< "$DIGEST" || true)"
                if [ "$DIGEST_STATUS" -eq 0 ]; then
                    echo "check-release: the digester finds no break since $PREVIOUS."
                elif [ "$DIGEST_STATUS" -eq 1 ] && [ -n "$DIGEST_BREAK" ]; then
                    PROBLEMS+=("the digester reports a break since $PREVIOUS (Scripts/check-api-digester.sh $PREVIOUS lists it): that needs a new major version, and $VERSION does not raise the major version of $PREVIOUS")
                    DIGEST_DETAIL="$DIGEST"
                else
                    PROBLEMS+=("the digester could not compare with $PREVIOUS (it ended with status $DIGEST_STATUS; a break is status 1 and a line 'N breaking changes detected in <module>'): $(printf '%s\n' "$DIGEST" | sed -n '1,2p' | tr '\n' ' ')")
                    COULD_NOT_COMPARE=1
                fi
            fi
        fi
    fi
fi

if [ "${#PROBLEMS[@]}" -gt 0 ]; then
    report_problems
    if [ "$COULD_NOT_COMPARE" -eq 1 ]; then
        exit 2
    fi
    exit 1
fi
POD_CLAUSE=""
if [ "$HAS_POD" -eq 1 ]; then
    POD_CLAUSE="; the pod stays at $FROZEN_POD_VERSION"
fi
echo "check-release: the changelog agrees on $VERSION, released $HEADING_DATE$POD_CLAUSE."
if [ "$HAS_POD" -eq 1 ]; then
    devkit_result_write --string version "$VERSION" --string released "$HEADING_DATE" --string pod "$FROZEN_POD_VERSION"
else
    devkit_result_write --string version "$VERSION" --string released "$HEADING_DATE"
fi
