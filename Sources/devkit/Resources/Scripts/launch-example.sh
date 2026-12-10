#!/bin/bash
#
# Starts the example app of a repository on a booted simulator, in the state its launch arguments ask for.
#
#   devkit launch-example --udid <udid> [--app <path.app>] [--screenshot <file.png>]
#                         [--settle <frames>:<seconds>] [--timeout <seconds>]
#                         [--appearance light|dark] [--terminate] [-- <app arguments>...]
#
# Exit codes: 0 launched. 2 the call or the machine is wrong.

set -euo pipefail

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_WORK:-}" ]; then
    echo "launch-example: run it through devkit: devkit launch-example ..." >&2
    exit 2
fi
if [ -n "${DEVKIT_RESULT:-}" ]; then
    # shellcheck source=SCRIPTDIR/lib/devkit-result.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
fi
readonly ROOT="$DEVKIT_REPO_ROOT"

# A failure of the call or of the machine, never a finding about the example: status 2, with the kind that devkit reports.
fail() {
    local kind="$1"
    shift
    echo "launch-example: $*" >&2
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_error "$kind" "$*"
    fi
    exit 2
}

usage_error() {
    fail usage "$1. See: devkit launch-example --help"
}

# Digits only, so that a sign, a blank or a fraction is refused. The caller reads the number in base ten ($((10#$n))), so that
# 08 is eight and not an invalid octal number.
is_number() {
    case "$1" in
        '' | *[!0123456789]*) return 1 ;;
    esac
    return 0
}

UDID=""
APP=""
SCREENSHOT=""
SETTLE=""
TIMEOUT=""
APPEARANCE=""
TERMINATE=0
APP_ARGUMENTS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --udid | --app | --screenshot | --settle | --timeout | --appearance)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$1" in
                --udid) UDID="$2" ;;
                --app) APP="$2" ;;
                --screenshot) SCREENSHOT="$2" ;;
                --settle) SETTLE="$2" ;;
                --timeout) TIMEOUT="$2" ;;
                --appearance) APPEARANCE="$2" ;;
            esac
            shift 2
            ;;
        --terminate)
            TERMINATE=1
            shift
            ;;
        --)
            shift
            APP_ARGUMENTS=("$@")
            break
            ;;
        *) usage_error "unknown argument '$1'" ;;
    esac
done

[ -n "$UDID" ] || usage_error "--udid is required"
case "$APPEARANCE" in
    '' | light | dark) ;;
    *) usage_error "--appearance is light or dark, not '$APPEARANCE'" ;;
esac

SETTLE_FRAMES=3
SETTLE_SECONDS=1
TIMEOUT_SECONDS=30
if [ -n "$SETTLE" ] || [ -n "$TIMEOUT" ]; then
    [ -n "$SCREENSHOT" ] || usage_error "--settle and --timeout belong to --screenshot"
fi
if [ -n "$SETTLE" ]; then
    case "$SETTLE" in
        *:*) ;;
        *) usage_error "--settle is <frames>:<seconds>, such as 3:1" ;;
    esac
    frames="${SETTLE%%:*}"
    seconds="${SETTLE#*:}"
    if ! is_number "$frames" || ! is_number "$seconds"; then
        usage_error "--settle is <frames>:<seconds> of whole numbers, such as 3:1"
    fi
    SETTLE_FRAMES=$((10#$frames))
    SETTLE_SECONDS=$((10#$seconds))
    [ "$SETTLE_FRAMES" -ge 2 ] || usage_error "--settle needs at least 2 frames: one frame cannot show that the screen stands still"
fi
if [ -n "$TIMEOUT" ]; then
    is_number "$TIMEOUT" || usage_error "--timeout is a whole number of seconds"
    TIMEOUT_SECONDS=$((10#$TIMEOUT))
fi
if [ -n "$SCREENSHOT" ] && [ "$TIMEOUT_SECONDS" -le "$SETTLE_SECONDS" ]; then
    usage_error "--timeout ($TIMEOUT_SECONDS seconds) has to be longer than the $SETTLE_SECONDS seconds that the screen has to stand still"
fi
if [ -n "$SCREENSHOT" ] && [ ! -d "$(dirname -- "$SCREENSHOT")" ]; then
    usage_error "the folder of --screenshot, $(dirname -- "$SCREENSHOT"), does not exist"
fi

if [ -n "$APP" ]; then
    if [ ! -f "$APP/Info.plist" ]; then
        usage_error "--app $APP is not an app: it has no Info.plist"
    fi
fi

for tool in xcrun python3 /usr/libexec/PlistBuddy; do
    command -v "$tool" >/dev/null 2>&1 || fail environment "$tool is not available on this machine"
done
if [ -z "$APP" ]; then
    command -v xcodebuild >/dev/null 2>&1 || fail environment "xcodebuild is not available on this machine"
fi

# The command never boots a simulator: a job boots one with prepare-simulator and gives its udid.
if ! devices_json="$(xcrun simctl list devices -j)"; then
    fail environment "simctl could not list the simulators"
fi
device_state="$(printf '%s' "$devices_json" | python3 -I -B -c '
import json, sys
udid = sys.argv[1]
state = "unknown"
for devices in json.load(sys.stdin).get("devices", {}).values():
    for device in devices:
        if device.get("udid") == udid:
            state = device.get("state", "unknown")
print(state)
' "$UDID")" || fail environment "the list of the simulators could not be read"
if [ "$device_state" != "Booted" ]; then
    fail environment "the simulator $UDID is not booted (state: $device_state). Boot one with: devkit prepare-simulator <device type name> <version>"
fi

if [ -z "$APP" ]; then
    # shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
    conf_status=0
    devkit_conf_load || conf_status=$?
    if [ "$conf_status" -ne 0 ]; then
        fail configuration "devkit.conf could not be loaded (status $conf_status)"
    fi
    [ -n "${EXAMPLE_PROJECT-}" ] || fail configuration "devkit.conf sets no EXAMPLE_PROJECT, so the example cannot be built; pass --app"
    [ -n "${EXAMPLE_SCHEME-}" ] || fail configuration "devkit.conf sets no EXAMPLE_SCHEME, so the example cannot be built; pass --app"
    [ -e "$ROOT/$EXAMPLE_PROJECT" ] || fail configuration "EXAMPLE_PROJECT $EXAMPLE_PROJECT does not exist in $ROOT"
fi
