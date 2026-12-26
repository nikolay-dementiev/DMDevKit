# shellcheck shell=bash
# The release headings of a changelog, read with one strict rule. Source this file.
#
# A heading with nothing after its bracket, such as `## [Unreleased]`, is not a release heading: it is a normal state between two
# releases and is passed over. Any other heading that opens with `## [` (up to three blanks of indent are allowed there) is a
# release heading, and it must read exactly `## [x.y.z] - YYYY-MM-DD`. One that does not is named and is never passed over for an
# older release, because a heading skipped for a blank or a note after its date would let an older release stand in for the newest.
#
#   changelog_release_headings FILE          print each release heading as it is written, newest first; return 0 when there is
#                                            one, 1 when there is none, 2 when the file could not be read
#   changelog_parse_heading HEADING          set CHANGELOG_VERSION and CHANGELOG_DATE and return 0 when the heading is of the
#                                            strict form; return 1 and set both empty otherwise
#   changelog_read FILE FIRST_ONLY ROWS [PREFIX]   write the well-formed headings to ROWS, one `version<TAB>date` a line, newest first;
#                                            FIRST_ONLY=1 reads the newest heading alone. Each problem is a line on standard error
#                                            that starts with PREFIX (`check-release` when not given) and `: `. Return 0 when every heading read is well formed
#                                            and at least one exists, 1 when one is malformed or none exists, 2 when the file
#                                            could not be read.

changelog_release_headings() {
    # A heading with nothing after its bracket is passed over unless the bracket holds a version: `## [1.4.0]` is a release
    # whose date was forgotten, and it is named.
    LC_ALL=C grep -E -e '^ {0,3}## \[[^]]*\][[:blank:]]*[^[:blank:]].*$' -e '^ {0,3}## \[[0-9][0-9.]*\][[:blank:]]*$' "$1"
}

changelog_parse_heading() {
    local heading="$1"
    CHANGELOG_VERSION="" CHANGELOG_DATE=""
    if [[ "$heading" =~ ^##\ \[([0-9]+\.[0-9]+\.[0-9]+)\]\ -\ ([0-9]{4}-[0-9]{2}-[0-9]{2})$ ]]; then
        CHANGELOG_VERSION="${BASH_REMATCH[1]}"
        CHANGELOG_DATE="${BASH_REMATCH[2]}"
        return 0
    fi
    return 1
}

changelog_read() {
    local file="$1" first_only="$2" rows="$3" prefix="${4:-check-release}" heading="" count=0 bad=0 which="the newest"
    : > "$rows"
    local headings read_status=0
    headings="$(changelog_release_headings "$file")" || read_status=$?
    if [ "$read_status" -gt 1 ]; then
        echo "$prefix: ${file##*/} could not be read" >&2
        return 2
    fi
    while IFS= read -r heading; do
        count=$((count + 1))
        if [ "$count" -gt 1 ]; then
            which="a"
        fi
        if changelog_parse_heading "$heading"; then
            printf '%s\t%s\n' "$CHANGELOG_VERSION" "$CHANGELOG_DATE" >> "$rows"
        else
            echo "$prefix: $which release heading of ${file##*/} is not of the form '## [x.y.z] - YYYY-MM-DD': '$heading'" >&2
            bad=1
        fi
        if [ "$first_only" = 1 ]; then
            break
        fi
    done < <([ -z "$headings" ] || printf '%s\n' "$headings")
    if [ "$count" -eq 0 ]; then
        echo "$prefix: ${file##*/} has no release heading of the form '## [x.y.z] - YYYY-MM-DD'" >&2
        return 1
    fi
    return "$bad"
}
