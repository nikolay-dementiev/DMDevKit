#!/bin/bash
#
# Tells a CI workflow which jobs a change needs, so that a change of documents only does not use the
# runners of the jobs that build and test the code.
#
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
# A pull request and a push to refs/heads/main are filtered. Any other event runs every job: a push of
# another branch or of a tag, schedule, workflow_dispatch. So does a list with no path.
#
# Exit codes: 0 decided, whatever the answer; 2 wrong usage, or run outside devkit.

set -euo pipefail
export LC_ALL=C

# Functions imported from the caller's environment could replace a tool this script trusts (git, sed):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_CONF:-}" ]; then
    echo "ci-changes: run it as 'devkit ci-changes'" >&2
    exit 2
fi

usage() {
    echo "usage: devkit ci-changes --classify <event> <ref> < <changed paths>" >&2
    exit 2
}

# inert, document or code. A directory of code wins over the extension: a Markdown file under Sources
# is a DocC article, and .github holds the workflows.
classify() {
    case "$1" in
        .coderabbit.yaml) echo inert ;;
        Sources/* | Tests/* | Examples/* | Fixtures/* | Tools/* | Scripts/* | .github/*) echo code ;;
        *.md | LICENSE | Documentation/* | DocumentationAndBluePrints/* | .agents/*) echo document ;;
        *) echo code ;;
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

case "${1:-}" in
    --classify)
        [ "$#" -eq 3 ] || usage
        # An event that is not filtered reads no path.
        if is_filtered "$2" "$3"; then decide; else decide < /dev/null; fi
        ;;
    *) usage ;;
esac
