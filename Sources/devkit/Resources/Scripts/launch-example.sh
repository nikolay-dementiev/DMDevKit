#!/bin/bash
#
# Starts the example app of a repository on a booted simulator, in the state its launch arguments ask for, and takes a
# screenshot of it once the screen stands still.
#
#   devkit launch-example --udid <udid> [--app <path.app>] [--screenshot <file.png>]
#                         [--settle <frames>:<seconds>] [--timeout <seconds>]
#                         [--appearance light|dark] [--terminate] [-- <app arguments>...]
#
# Example:
#
#   udid="$(devkit prepare-simulator "iPhone 17" 26.5)"
#   devkit launch-example --udid "$udid" --screenshot docs/example.png --appearance dark -- --scene gallery
#
# Without --app the example is built first, from EXAMPLE_PROJECT (a .xcodeproj or a .xcworkspace) and EXAMPLE_SCHEME of
# devkit.conf, for the simulator that --udid names, with -onlyUsePackageVersionsFromResolvedFile, into
# .build/devkit/launch-example. One build at a time per repository: a second run shares that folder, so give it --app. The
# build must leave exactly one .app; with more, the script names them and asks for --app. The bundle id is read from the
# app. A copy of the example that an earlier run installed is uninstalled first, so that the new build is what runs; no other
# app is removed. The script boots, creates, erases and shuts down no simulator: it needs one that is booted, and
# prepare-simulator makes it.
#
# Everything after -- reaches the app unchanged, one word each, empty words and a second -- included.
#
# With --screenshot the home screen is shown first, so that the status bar carries no link back to another app, and the status
# bar is set to 9:41, a full battery and full signal. A frame of the home screen is taken. Then the example is launched and
# frames are taken until <frames> of them in a row are equal byte for byte and the first and the last are at least
# <seconds> apart on a monotonic clock (--settle, default 3:1; at least 2 frames). A frame equal to the home screen never
# counts. --timeout is the whole wait after the launch, 30 seconds by default, and has to be longer than <seconds>; the build is
# not under it. The screenshot is written beside its place and moved onto it, so a reader never finds half of it. The
# screen that never stands still ends 1 and keeps its last frame as <file>.unsettled.png; a file of that name from an earlier
# run is removed when the run starts. --settle and --timeout need --screenshot.
#
# What the settle rule cannot see: an animation that repeats exactly, a spinner that is in the same position at every frame,
# a screen that is still while the app waits for something, and a change in a part of the screen that the pixels of two frames
# do not show. A job that needs such a screen passes an argument that stops the animation.
#
# The app is checked after every frame, and once after the launch without --screenshot: the pid that simctl launch printed
# has to be listed by launchctl under UIKitApplication:<bundle id>[. An app that crashed after it drew its first frame is seen
# by the last check, which comes after the last frame, as far as launchctl still lists it.
#
# --appearance sets the interface style for the run and puts back the one that was set before. The status bar and the
# appearance are put back on every path, a signal included, and only when this run set them; an override that somebody set
# before the run is replaced by ours and then cleared. --terminate ends the example when the run ends, also after a finding
# that came after the launch.
#
# Relative paths of --app and --screenshot start at the root of the repository. The folder of --screenshot has to exist.
#
# Standard output is the line "launched <bundle id> (pid <n>) on <udid>", and with --screenshot a second line with the
# absolute path of the picture. Everything else goes to standard error; a build that failed prints the path of its log and
# the last lines of it. Under --json the result is {"udid", "app", "bundleId", "built", "pid", "screenshot", "settledAfterMs",
# "terminated"}: app and screenshot are absolute paths, settledAfterMs is the time from the launch to the settled frame, and
# screenshot and settledAfterMs are null without --screenshot.
#
# Exit codes: 0 launched. 1 a finding about the example: it does not build (xcodebuild status 65, which is a compile error and
# also a scheme that does not exist; the log says which), it is not running after the launch, or the screen never stood still.
# 2 the call or the machine is wrong: a usage error, a missing EXAMPLE_PROJECT or EXAMPLE_SCHEME (kind configuration), no booted
# simulator with that udid, --app that is no app, simctl or xcodebuild missing or refusing, or any other status of xcodebuild
# (66 a project that is not there, 70 an unknown device, 74 packages that do not resolve), with that status in the message.
# A signal ends it with 128 + n (129, 130, 143), after the cleanup.
# With --terminate the example is ended before the result is written; the result says "terminated": true only when simctl
# terminate ended 0. A terminate that failed is a warning on standard error and the status stays 0.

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
# Relative paths of --app and --screenshot start at the root of the repository, wherever devkit was started.
cd -- "$ROOT" || { echo "launch-example: cannot enter $ROOT" >&2; exit 2; }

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

WORK="$DEVKIT_WORK/launch-example"
mkdir -p "$WORK" || fail environment "cannot create the work folder $WORK"
# The frames of this run; the folder is made after the traps are set, so that a failed build leaves none.
FRAMES=""

BUILT=0
if [ -z "$APP" ]; then
    BUILT=1
    DERIVED="$WORK/derived"
    BUILD_LOG="$WORK/build.log"
    case "$EXAMPLE_PROJECT" in
        *.xcworkspace) container=-workspace ;;
        *) container=-project ;;
    esac
    # An app that an earlier run left would count as a second example.
    rm -rf "$DERIVED/Build/Products"
    build_status=0
    xcodebuild build "$container" "$ROOT/$EXAMPLE_PROJECT" -scheme "$EXAMPLE_SCHEME" -destination "id=$UDID" \
        -derivedDataPath "$DERIVED" -onlyUsePackageVersionsFromResolvedFile >"$BUILD_LOG" 2>&1 || build_status=$?
    if [ "$build_status" -ne 0 ]; then
        echo "launch-example: xcodebuild ended with status $build_status. The log is $BUILD_LOG, its last lines:" >&2
        tail -n 20 "$BUILD_LOG" >&2
        # 65 is what xcodebuild ends with for a compile error and for a scheme that does not exist: both are about the example.
        # Every other status is about the call or the machine (66 a project that is not there, 70 a device that is unknown,
        # 74 packages that do not resolve).
        if [ "$build_status" -eq 65 ]; then
            exit 1
        fi
        fail environment "xcodebuild ended with status $build_status, which says nothing about the example; see the log $BUILD_LOG"
    fi
    found=()
    while IFS= read -r line; do
        found+=("$line")
    done < <(find "$DERIVED/Build/Products" -maxdepth 2 -name '*.app' -type d 2>/dev/null | sort)
    if [ "${#found[@]}" -eq 0 ]; then
        fail environment "the build left no .app under $DERIVED/Build/Products; see the log $BUILD_LOG"
    fi
    if [ "${#found[@]}" -gt 1 ]; then
        names=""
        for path in "${found[@]}"; do
            names="$names $(basename -- "$path")"
        done
        fail environment "the build left more than one app, which one is the example is not decided here:$names. Pass --app"
    fi
    APP="${found[0]}"
fi

BUNDLE_ID=""
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist" 2>/dev/null)" || BUNDLE_ID=""
[ -n "$BUNDLE_ID" ] || fail environment "$APP has no CFBundleIdentifier"

# What this run changed on the simulator is put back on every path: the end of the script, a failure, a finding and a signal. The traps
# come after the build, which changes nothing on the simulator. Each flag is set BEFORE the call that changes the setting, so that a
# signal that comes while the call runs still cleans up (putting back what was not changed is harmless). An override that somebody
# set before the run is replaced by ours and then cleared; the run does not try to remember it.
OVERRIDE_SET=0
APPEARANCE_SET=0
ORIGINAL_APPEARANCE=""
LAUNCHED=0
# Set once simctl terminate was called, so that a run calls it once and the result says only what happened.
TERMINATED=0
TERMINATE_TRIED=0

# Ends the example when --terminate was given. It runs before the result is written, so that the result is right, and once.
terminate_example() {
    [ "$TERMINATE" -eq 1 ] && [ "$LAUNCHED" -eq 1 ] && [ "$TERMINATE_TRIED" -eq 0 ] || return 0
    TERMINATE_TRIED=1
    if xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1; then
        TERMINATED=1
    else
        echo "launch-example: could not terminate $BUNDLE_ID on $UDID" >&2
    fi
}

cleanup() {
    local status=$?
    # A second signal must not cut the cleanup short.
    trap '' HUP INT TERM
    if [ "$OVERRIDE_SET" -eq 1 ]; then
        xcrun simctl status_bar "$UDID" clear >/dev/null 2>&1 || echo "launch-example: could not clear the status bar override of $UDID" >&2
    fi
    if [ "$APPEARANCE_SET" -eq 1 ]; then
        xcrun simctl ui "$UDID" appearance "$ORIGINAL_APPEARANCE" >/dev/null 2>&1 ||
            echo "launch-example: could not put the appearance of $UDID back to $ORIGINAL_APPEARANCE" >&2
    fi
    terminate_example
    [ -z "$SCREENSHOT" ] || rm -f -- "$SCREENSHOT.tmp.$$"
    [ -z "$FRAMES" ] || rm -rf "$FRAMES" || echo "launch-example: could not remove $FRAMES" >&2
    exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# A folder of its own per run, so that two runs on different simulators never delete each other's frames.
FRAMES="$(mktemp -d "$WORK/frames.XXXXXX")" || fail environment "cannot create a frames folder in $WORK"

# A copy of an earlier run would be started instead of the new one, and an install over it keeps its data. Only the example is removed.
xcrun simctl uninstall "$UDID" "$BUNDLE_ID" >/dev/null || fail environment "simctl could not uninstall $BUNDLE_ID from $UDID"
xcrun simctl install "$UDID" "$APP" >/dev/null || fail environment "simctl could not install $APP on $UDID"

if [ -n "$SCREENSHOT" ]; then
    SCREENSHOT_FOLDER="$(cd -- "$(dirname -- "$SCREENSHOT")" && pwd -P)" || fail environment "cannot enter the folder of $SCREENSHOT"
    SCREENSHOT="$SCREENSHOT_FOLDER/$(basename -- "$SCREENSHOT")"
    UNSETTLED="$SCREENSHOT.unsettled.png"
fi

POLL_MILLISECONDS="${LAUNCH_EXAMPLE_POLL_MILLISECONDS:-250}"
is_number "$POLL_MILLISECONDS" || POLL_MILLISECONDS=250
POLL_MILLISECONDS=$((10#$POLL_MILLISECONDS))
[ "$POLL_MILLISECONDS" -ge 1 ] || POLL_MILLISECONDS=1

# The monotonic clock, so that a change of the wall clock cannot stretch or shorten the time that the screen stood still.
now_milliseconds() {
    python3 -I -B -c 'import time; print(int(time.clock_gettime(time.CLOCK_MONOTONIC) * 1000))'
}

poll_sleep() {
    sleep "$((POLL_MILLISECONDS / 1000)).$(printf '%03d' $((POLL_MILLISECONDS % 1000)))"
}

take_frame() {
    local output
    output="$(xcrun simctl io "$UDID" screenshot --type=png "$1" 2>&1)" || fail environment "simctl could not take a screenshot of $UDID: $output"
}

# The pid that simctl launch printed, and the label that launchctl gives an app (UIKitApplication:<id>[...]), as fixed text: an
# app whose id only starts like ours, or the same id under another pid, is not the example.
app_is_running() {
    local listing
    listing="$(xcrun simctl spawn "$UDID" launchctl list)" || fail environment "simctl could not list what runs on $UDID"
    printf '%s\n' "$listing" |
        awk -v pid="$PID" -v label="UIKitApplication:${BUNDLE_ID}[" '$1 == pid && index($3, label) == 1 { found = 1 } END { exit !found }'
}

not_running() {
    echo "launch-example: $BUNDLE_ID (pid $PID) is not running after the launch: it exited or crashed" >&2
    exit 1
}

# The result of devkit --json: what was launched, with null for what was not measured (no screenshot, no settling).
write_result() {
    [ -n "${DEVKIT_RESULT:-}" ] || return 0
    local file="$FRAMES/result.json" app_folder absolute_app
    app_folder="$(cd -- "$(dirname -- "$APP")" && pwd -P)" || fail environment "cannot enter the folder of $APP"
    absolute_app="$app_folder/$(basename -- "$APP")"
    python3 -I -B -c '
import json, sys
udid, app, bundle_id, built, pid, settled, screenshot, terminated = sys.argv[1:9]
print(json.dumps({
    "udid": udid,
    "app": app,
    "bundleId": bundle_id,
    "built": built == "1",
    "pid": int(pid),
    "screenshot": screenshot or None,
    "settledAfterMs": int(settled) if settled else None,
    "terminated": terminated == "1",
}))
' "$UDID" "$absolute_app" "$BUNDLE_ID" "$BUILT" "$PID" "$1" "$2" "$TERMINATED" >"$file" || fail internal "the result could not be built"
    devkit_result_write --raw "$file"
}

if [ -n "$APPEARANCE" ]; then
    ORIGINAL_APPEARANCE="$(xcrun simctl ui "$UDID" appearance)" || fail environment "simctl could not read the appearance of $UDID"
    case "$ORIGINAL_APPEARANCE" in
        light | dark) ;;
        *) fail environment "simctl printed '$ORIGINAL_APPEARANCE' for the appearance of $UDID, not light or dark" ;;
    esac
    APPEARANCE_SET=1
    xcrun simctl ui "$UDID" appearance "$APPEARANCE" >/dev/null || fail environment "simctl could not set the appearance of $UDID"
fi

if [ -n "$SCREENSHOT" ]; then
    rm -f "$UNSETTLED" || fail environment "cannot remove $UNSETTLED"
    # The home screen first: the app is then launched from it and the status bar shows no link back to the app that ran before.
    xcrun simctl launch "$UDID" com.apple.springboard >/dev/null || fail environment "simctl could not show the home screen on $UDID"
    OVERRIDE_SET=1
    xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 >/dev/null ||
        fail environment "simctl could not set the status bar of $UDID"
    HOME_FRAME="$FRAMES/home.png"
    take_frame "$HOME_FRAME"
fi

launch_output=""
LAUNCHED=1
launch_output="$(xcrun simctl launch "$UDID" "$BUNDLE_ID" ${APP_ARGUMENTS[@]+"${APP_ARGUMENTS[@]}"})" ||
    fail environment "simctl could not launch $BUNDLE_ID on $UDID"
PID="${launch_output##*: }"
is_number "$PID" || fail environment "simctl launch printed no pid: $launch_output"

if [ -z "$SCREENSHOT" ]; then
    app_is_running || not_running
    terminate_example
    write_result "" ""
    printf 'launched %s (pid %s) on %s\n' "$BUNDLE_ID" "$PID" "$UDID"
    exit 0
fi

# Settled: SETTLE_FRAMES frames in a row that are equal byte for byte, from the first to the last at least SETTLE_SECONDS apart.
# A frame that equals the home screen never counts: it is the app that has not drawn anything yet.
launched_at="$(now_milliseconds)"
deadline=$((launched_at + TIMEOUT_SECONDS * 1000))
previous=""
run=0
run_start=0
count=0
while :; do
    count=$((count + 1))
    frame="$FRAMES/frame-$((count % 2)).png"
    take_frame "$frame"
    taken_at="$(now_milliseconds)"
    app_is_running || not_running
    if cmp -s "$frame" "$HOME_FRAME"; then
        run=0
    elif [ "$run" -gt 0 ] && cmp -s "$frame" "$previous"; then
        run=$((run + 1))
    else
        run=1
        run_start="$taken_at"
    fi
    previous="$frame"
    if [ "$run" -ge "$SETTLE_FRAMES" ] && [ $((taken_at - run_start)) -ge $((SETTLE_SECONDS * 1000)) ]; then
        break
    fi
    if [ "$taken_at" -ge "$deadline" ]; then
        cp -- "$frame" "$UNSETTLED" || fail environment "cannot write $UNSETTLED"
        echo "launch-example: the screen did not stand still for $SETTLE_FRAMES frames over $SETTLE_SECONDS seconds within $TIMEOUT_SECONDS seconds. The last frame is $UNSETTLED" >&2
        exit 1
    fi
    poll_sleep
done

# Written beside the target and moved, so that a reader never finds half a picture.
if ! cp -- "$frame" "$SCREENSHOT.tmp.$$" || ! mv -f -- "$SCREENSHOT.tmp.$$" "$SCREENSHOT"; then
    fail environment "cannot write $SCREENSHOT"
fi
terminate_example
write_result "$((taken_at - launched_at))" "$SCREENSHOT"
printf 'launched %s (pid %s) on %s\n' "$BUNDLE_ID" "$PID" "$UDID"
printf '%s\n' "$SCREENSHOT"
