# shellcheck shell=bash
#
# Loads the settings of a repository. Scripts source this file; it is not run on its own.
#
#   devkit_conf_load [--errexit]     reads $DEVKIT_CONF into the shell of the caller
#
# devkit.conf is shell code that runs with the rights of the caller: review a change to it like any
# other code. Schema version 1 has these names, and no other:
#
#   DEVKIT_CONF_VERSION    must be 1
#   single values          MODULE SOURCE_DIR RULES FIXTURE_DIR LIBRARY_EVOLUTION PODSPEC FROZEN_POD_VERSION
#                          COCOAPODS EXAMPLE_PROJECT EXAMPLE_SCHEME COVERAGE_TARGET COVERAGE_FLOOR INSTALL_URL
#   arrays                 SWIFT_FLAGS DEPENDENCIES PREPARE WRAPPERS CI_LIGHT_JOBS CI_HEAVY_JOBS
#                          CI_DOCUMENT_PATHS CI_INERT_PATHS CLI_CATALOG COVERAGE_EXCLUDE_FILES COVERAGE_EXCLUDE_TYPES SNIPPET_SWIFT_MODES INSTALL_DEPENDENCIES
#
# A name the file does not set is unset, an array it does not set is empty, and a value in the
# environment is never a setting. PODSPEC defaults to $DEVKIT_REPO_ROOT/$MODULE.podspec, except with
# COCOAPODS="none", which says that the repository has no pod (check-release reads it); a relative
# PODSPEC is relative to $DEVKIT_REPO_ROOT. Status 2 and a line on standard error when the file is
# missing, has no DEVKIT_CONF_VERSION=1, sets another name, sets a name with the wrong kind, or
# changes one of the four DEVKIT_* paths that devkit gave. The same for a line with a blank beside
# the '=' of an assignment (MODULE = "x"): the shell reads it as a command, and what follows differs
# between versions of bash, so the line is named and the file is not run.
#
# Limits: a name that already exists in the caller's shell (PATH, a variable of the calling script) is
# not found by the snapshot of the names, so a file can change it without an error. The check for
# blanks reads lines, not shell syntax: a line of a multi-line string or here-document, or of an
# unquoted multi-line array, that looks like such an assignment is refused too. Any other command of
# the file that fails is not reliably reported: the bash of macOS ends the load of a caller under
# errexit with the status of that command, and newer versions can go on and run the checks above on
# what the file set. --errexit is for a caller that must not go on: it runs under errexit, calls this
# function as a plain command (after no `if`, `&&` or `||`) and turns the end of the shell into its own
# status with a trap on EXIT, which also catches a file that runs `exit`. errexit does not see a
# failing substitution behind `export`, `readonly` or `local`, nor a failing [[ ]] or (( )) in bash
# 3.2, and a file that sets its own EXIT trap replaces the one of the caller.

_DEVKIT_CONF_SCALARS="MODULE SOURCE_DIR RULES FIXTURE_DIR LIBRARY_EVOLUTION PODSPEC FROZEN_POD_VERSION COCOAPODS EXAMPLE_PROJECT EXAMPLE_SCHEME COVERAGE_TARGET COVERAGE_FLOOR INSTALL_URL"
_DEVKIT_CONF_ARRAYS="SWIFT_FLAGS DEPENDENCIES PREPARE WRAPPERS CI_LIGHT_JOBS CI_HEAVY_JOBS CI_DOCUMENT_PATHS CI_INERT_PATHS CLI_CATALOG COVERAGE_EXCLUDE_FILES COVERAGE_EXCLUDE_TYPES SNIPPET_SWIFT_MODES INSTALL_DEPENDENCIES"
# Names of the function below and the shell's own, which a snapshot of the variables can differ in.
_DEVKIT_CONF_INTERNAL=" conf name before after kind root0 res0 conf0 work0 _ OLDPWD PIPESTATUS LINENO RANDOM SECONDS FUNCNAME "

# $1 is the file. A line that starts with a name and has a blank before '=' or '+=', or a blank after
# it with a word behind, is not an assignment. An empty value before a comment or ';' is one.
_devkit_conf_refuse_spaced_assignment() {
    local match="" status=0
    match="$(LC_ALL=C grep -n -m 1 -E \
        '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*([[:space:]]+[+]?=|[+]?=[[:space:]]+[^[:space:]#;&|>])' -- "$1")" || status=$?
    case "$status" in
        1) return 0 ;;
        0) echo "devkit-conf: $1 line ${match%%:*}: no blank may stand beside the '=' of an assignment" >&2 ;;
        *) echo "devkit-conf: $1 could not be checked (grep status $status)" >&2 ;;
    esac
    return 2
}

devkit_conf_load() {
    # The loops below split on blanks whatever the caller set IFS to.
    local IFS=$' \t\n'
    local conf="${DEVKIT_CONF:-}" name="" before="" after="" kind="" root0="${DEVKIT_REPO_ROOT-}" res0="${DEVKIT_RESOURCES-}" conf0="${DEVKIT_CONF-}" work0="${DEVKIT_WORK-}"
    local _devkit_errexit="${1-}"
    if [ -z "$conf" ]; then
        echo "devkit-conf: DEVKIT_CONF is not set; run the script through devkit" >&2
        return 2
    fi
    if [ ! -r "$conf" ]; then
        echo "devkit-conf: $conf is missing or not readable" >&2
        return 2
    fi
    _devkit_conf_refuse_spaced_assignment "$conf" || return 2
    for name in $_DEVKIT_CONF_SCALARS $_DEVKIT_CONF_ARRAYS DEVKIT_CONF_VERSION; do
        unset "$name"
    done
    before=" $(compgen -v | tr '\n' ' ') "
    # With --errexit the file is a plain command: asked for its status, it would run on past a command
    # that fails.
    # shellcheck source=/dev/null
    if [ "$_devkit_errexit" = --errexit ]; then
        . "$conf"
    elif ! . "$conf"; then
        echo "devkit-conf: $conf failed to load" >&2
        return 2
    fi
    # The paths of the model are devkit's to give: a file that changes one of them would send the next script elsewhere.
    for name in DEVKIT_REPO_ROOT:"$root0" DEVKIT_RESOURCES:"$res0" DEVKIT_CONF:"$conf0" DEVKIT_WORK:"$work0"; do
        if [ "$(eval "printf '%s' \"\${${name%%:*}-}\"")" != "${name#*:}" ]; then
            echo "devkit-conf: $conf must not set ${name%%:*}; devkit gives the scripts that path" >&2
            return 2
        fi
    done
    if [ "${DEVKIT_CONF_VERSION-}" != "1" ]; then
        echo "devkit-conf: $conf must set DEVKIT_CONF_VERSION=1 (found '${DEVKIT_CONF_VERSION-}')" >&2
        return 2
    fi
    after=" $(compgen -v | tr '\n' ' ') "
    for name in $after; do
        case "$before" in *" $name "*) continue ;; esac
        case "$_DEVKIT_CONF_INTERNAL" in *" $name "*) continue ;; esac
        case " DEVKIT_CONF_VERSION $_DEVKIT_CONF_SCALARS $_DEVKIT_CONF_ARRAYS " in
            *" $name "*) ;;
            *)
                echo "devkit-conf: $conf sets '$name', which is not a setting of schema version 1" >&2
                return 2
                ;;
        esac
    done
    for name in DEVKIT_CONF_VERSION $_DEVKIT_CONF_SCALARS; do
        kind="$(declare -p "$name" 2>/dev/null || true)"
        case "$kind" in
            "declare -a "*)
                echo "devkit-conf: $name must be a single value, not an array" >&2
                return 2
                ;;
        esac
    done
    for name in $_DEVKIT_CONF_ARRAYS; do
        kind="$(declare -p "$name" 2>/dev/null || true)"
        case "$kind" in
            "declare -a "*) ;;
            "") eval "$name=()" ;;
            *)
                echo "devkit-conf: $name must be an array, as in $name=(a b)" >&2
                return 2
                ;;
        esac
    done
    _devkit_conf_resolve_podspec
}

_devkit_conf_resolve_podspec() {
    if [ -z "${PODSPEC-}" ]; then
        [ -n "${MODULE-}" ] || return 0
        # A repository without a pod names no podspec, and none is made up from MODULE.
        [ "${COCOAPODS-}" != "none" ] || return 0
    fi
    case "${PODSPEC-}" in
        /*) return 0 ;;
    esac
    if [ -z "${DEVKIT_REPO_ROOT-}" ]; then
        echo "devkit-conf: DEVKIT_REPO_ROOT is not set, so PODSPEC cannot be resolved" >&2
        return 2
    fi
    PODSPEC="$DEVKIT_REPO_ROOT/${PODSPEC:-$MODULE.podspec}"
}
