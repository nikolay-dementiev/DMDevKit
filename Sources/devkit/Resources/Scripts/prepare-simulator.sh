#!/bin/bash
#
# Prepares the simulator that a CI job builds and tests on, and prints its udid.
#
#   devkit prepare-simulator <device type name> <version> [iOS|watchOS]
#   devkit prepare-simulator --start <folder> <device type name> <version> [iOS|watchOS]
#   devkit prepare-simulator --wait <folder> [--timeout <seconds>]
#
# Example:
#
#   udid="$(devkit prepare-simulator "iPhone 17" 26.5)"
#   udid="$(devkit prepare-simulator "Apple Watch Series 11 (46mm)" 26.5 watchOS)"
#
# --start does the same work in a process that outlives the step that started it, and returns at once with status 0 and nothing on
# standard output. It writes into <folder>: `started` (the mark that a start was made), `pid` (the process), then, as that process
# ends, `udid` and `log` (what standard error carried) and, last of all, `status` (its exit status). The files of an earlier start
# are removed first. --wait waits for `status` and ends as the synchronous form would: the log on standard error, the udid on
# standard output and status 0, or status 2 when the start failed. It also ends with status 2 when no start was made in the
# folder (a usage error), when the process is gone and left no status (its status is read once more before that is said, because
# it may have ended right after writing it), and when there is no status after --timeout seconds (default 600). A job starts the
# simulator in its first step and waits for the udid in the step that builds.
#
# The platform is iOS when it is left out, and then the script behaves as it did before the
# argument existed.
#
# The newest available runtime of that platform and version is used, or of a patch release of
# it: an image keeps its label when its runtime moves to 26.5.1. The available device of that
# name on that runtime is used; when the image has none, the script creates it from the device
# type. The device is booted, and the script waits until the boot completes. A job passes the
# udid to xcodebuild as id=<udid>, never a name and an OS: a hosted image can list a runtime
# with no device in it, and a destination that names a missing device fails before the build
# (xcodebuild ends with status 70).
#
# Standard output is the udid and nothing else. Standard error carries the progress, the runtime
# used and whether the device was created.
#
# Exit codes: 0 the simulator is booted. 2 no available runtime of that platform and version is
# listed within five minutes, the device type does not exist or the runtime does not support it,
# a step on the device failed, or the usage is wrong; under `devkit --json` the kind of the error
# is environment for the first four and usage for the last. The script never ends 1: it checks
# nothing, so it has no finding.

set -euo pipefail

# Under `devkit --json` the result is {"udid": ...}; run on its own, the script does not need devkit.
if [ -n "${DEVKIT_RESULT:-}" ]; then
    # shellcheck source=SCRIPTDIR/lib/devkit-result.sh
    . "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"
fi

# The wait for the runtime can be shortened by the caller that tests the script. It is whole seconds.
readonly WAIT_SECONDS="${PREPARE_SIMULATOR_WAIT_SECONDS:-300}"
case "$WAIT_SECONDS" in
    '' | *[!0123456789]*)
        echo "prepare-simulator: PREPARE_SIMULATOR_WAIT_SECONDS is $WAIT_SECONDS, which is not a whole number of seconds" >&2
        exit 2
        ;;
esac
readonly POLL_SECONDS=10

# What the job asked for is not on the image, or a step on the device failed: a failure, not a finding of a check.
environment_failure() {
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_error environment "$1"
    fi
    exit 2
}

fail() {
    echo "prepare-simulator: $*" >&2
    environment_failure "$*"
}

# A version is digits and dots: it starts and ends with a digit and has no doubled dot. A case
# pattern, because a regular-expression match is undefined in POSIX sh.
valid_version() {
    case "$1" in
        '' | .* | *. | *..* | *[!0123456789.]*) return 1 ;;
    esac
    return 0
}

usage() {
    echo "usage: Scripts/prepare-simulator.sh <device type name> <version> [iOS|watchOS], such as \"iPhone 17\" 26.5" >&2
    echo "       Scripts/prepare-simulator.sh --start <folder> <device type name> <version> [iOS|watchOS]" >&2
    echo "       Scripts/prepare-simulator.sh --wait <folder> [--timeout <seconds>]" >&2
    exit 2
}

# The request: a device type name, a version and a platform, the platform iOS when it is left out.
read_request() {
    if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || [ -z "$1" ] || ! valid_version "$2"; then
        usage
    fi
    DEVICE_NAME="$1"
    VERSION="$2"
    PLATFORM="${3-iOS}"
    case "$PLATFORM" in
        iOS | watchOS) ;;
        *) usage ;;
    esac
}

# The folder of --start and --wait, as an absolute path: the process that is left behind may run from anywhere.
state_folder() {
    if [ -z "${1:-}" ]; then
        usage
    fi
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$PWD/$1" ;;
    esac
}

# --start <folder> <device type name> <version> [iOS|watchOS]
start_in_background() {
    local folder
    folder="$(state_folder "${1:-}")"
    shift
    read_request "$@"
    if [ -z "${DEVKIT_RESOURCES:-}" ]; then
        echo "prepare-simulator: --start runs the script again in the background: run it as 'devkit prepare-simulator --start'" >&2
        exit 2
    fi
    mkdir -p "$folder" || fail "could not make the folder $folder"
    if [ -f "$folder/pid" ] && [ ! -f "$folder/status" ] && ps -p "$(cat "$folder/pid")" > /dev/null 2>&1; then
        echo "prepare-simulator: an earlier start in $folder is still running" >&2
        exit 2
    fi
    rm -f "$folder/started" "$folder/pid" "$folder/status" "$folder/udid" "$folder/log" "$folder/udid.partial" "$folder/status.partial"
    : > "$folder/started"
    # The process runs the synchronous form of this script. It has no result file of devkit (that one is the result of --start),
    # no input and no output of the step: a descriptor that it held would keep the step open until the boot ended.
    # shellcheck disable=SC2016 # the program of the process is meant to expand in that process, not here
    nohup env -u DEVKIT_RESULT bash -c '
        folder="$1"; shift
        status=0
        bash "$@" > "$folder/udid.partial" 2> "$folder/log" || status=$?
        [ "$status" -ne 0 ] || mv "$folder/udid.partial" "$folder/udid"
        printf "%s\n" "$status" > "$folder/status.partial"
        mv "$folder/status.partial" "$folder/status"
    ' prepare-simulator "$folder" "$DEVKIT_RESOURCES/Scripts/prepare-simulator.sh" \
        "$DEVICE_NAME" "$VERSION" "$PLATFORM" > /dev/null 2>&1 < /dev/null &
    printf '%s\n' "$!" > "$folder/pid"
    disown
    echo "prepare-simulator: started $DEVICE_NAME $VERSION ($PLATFORM) in the background, its state is in $folder" >&2
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_write --string folder "$folder"
    fi
}

# --wait <folder> [--timeout <seconds>]
wait_for_start() {
    local folder timeout=600 pid="" waited=$SECONDS status
    folder="$(state_folder "${1:-}")"
    shift
    if [ "${1:-}" = --timeout ]; then
        timeout="${2:-}"
        shift 2 || usage
    fi
    [ "$#" -eq 0 ] || usage
    case "$timeout" in
        '' | *[!0123456789]*) usage ;;
    esac
    if [ ! -f "$folder/started" ]; then
        echo "prepare-simulator: no start was made in $folder: run --start with that folder first" >&2
        exit 2
    fi
    while [ ! -f "$folder/status" ]; do
        pid="$(cat "$folder/pid" 2> /dev/null || true)"
        if [ -n "$pid" ] && ! ps -p "$pid" > /dev/null 2>&1; then
            # The process can end right after it wrote its status, between the look above and the answer of ps.
            if [ -f "$folder/status" ]; then
                break
            fi
            show_log "$folder"
            environment_failure_message "the start in $folder ended without a status"
        fi
        if [ $((SECONDS - waited)) -ge "$timeout" ]; then
            show_log "$folder"
            environment_failure_message "no answer after $timeout seconds from the start in $folder"
        fi
        sleep 1
    done
    show_log "$folder"
    status="$(cat "$folder/status")"
    if [ "$status" != 0 ]; then
        environment_failure_message "the start in $folder ended with status $status"
    fi
    if [ ! -s "$folder/udid" ]; then
        environment_failure_message "the start in $folder ended with status 0 and left no udid"
    fi
    UDID="$(cat "$folder/udid")"
    printf '%s\n' "$UDID"
    if [ -n "${DEVKIT_RESULT:-}" ]; then
        devkit_result_write --string udid "$UDID"
    fi
}

show_log() {
    if [ -f "$1/log" ]; then
        cat "$1/log" >&2
    fi
}

environment_failure_message() {
    echo "prepare-simulator: $1" >&2
    environment_failure "$1"
}

case "${1:-}" in
    --start) shift; start_in_background "$@"; exit 0 ;;
    --wait) shift; wait_for_start "$@"; exit 0 ;;
esac

read_request "$@"

# Prints the runtime identifier, the runtime version, the device type identifier and the udid of
# an existing device, tab-separated; the udid is empty when there is none. Exit 3: no available
# runtime of that platform and version is listed yet. Exit 4: no device type of that name. Exit 5:
# the runtime does not support that device type.
resolve() {
    xcrun simctl list -j | python3 -c '
import json
import sys

name, version, platform = sys.argv[1], sys.argv[2], sys.argv[3]
data = json.load(sys.stdin)
prefix = "com.apple.CoreSimulator.SimRuntime." + platform + "-"
runtimes = [runtime for runtime in data["runtimes"]
            if runtime["isAvailable"] and runtime["identifier"].startswith(prefix)
            and (runtime["version"] == version or runtime["version"].startswith(version + "."))]
if not runtimes:
    sys.exit(3)
runtime = max(runtimes, key=lambda item: [int(part) for part in item["version"].split(".")])
types = [device_type for device_type in data["devicetypes"] if device_type["name"] == name]
if not types:
    sys.exit(4)
supported = [device_type["identifier"] for device_type in runtime["supportedDeviceTypes"]]
if types[0]["identifier"] not in supported:
    sys.exit(5)
existing = [device["udid"] for device in data["devices"].get(runtime["identifier"], [])
            if device["name"] == name and device["isAvailable"]]
print("\t".join([runtime["identifier"], runtime["version"], types[0]["identifier"],
                 existing[0] if existing else ""]))
' "$DEVICE_NAME" "$VERSION" "$PLATFORM"
}

# CoreSimulator lists its runtimes some time after the image starts, so the runtime is polled for.
started=$SECONDS
announced=""
while :; do
    status=0
    resolution="$(resolve)" || status=$?
    if [ "$status" -ne 3 ]; then
        break
    fi
    if [ -z "$announced" ]; then
        echo "prepare-simulator: no available $PLATFORM $VERSION runtime yet, waiting up to $WAIT_SECONDS seconds" >&2
        announced=1
    fi
    if [ $((SECONDS - started)) -ge "$WAIT_SECONDS" ]; then
        echo "prepare-simulator: no available $PLATFORM $VERSION runtime after $WAIT_SECONDS seconds. The runtimes are:" >&2
        xcrun simctl list runtimes >&2 || true
        environment_failure "no available $PLATFORM $VERSION runtime after $WAIT_SECONDS seconds"
    fi
    sleep "$POLL_SECONDS"
done

case "$status" in
    0) ;;
    4)
        echo "prepare-simulator: there is no device type named $DEVICE_NAME. The device types are:" >&2
        xcrun simctl list devicetypes >&2 || true
        environment_failure "there is no device type named $DEVICE_NAME"
        ;;
    5)
        echo "prepare-simulator: $DEVICE_NAME is not supported by the $PLATFORM $VERSION runtime. The runtimes are:" >&2
        xcrun simctl list runtimes >&2 || true
        environment_failure "$DEVICE_NAME is not supported by the $PLATFORM $VERSION runtime"
        ;;
    *)
        fail "could not read the simulator list (exit $status)"
        ;;
esac

IFS=$'\t' read -r RUNTIME_ID RUNTIME_VERSION DEVICE_TYPE_ID UDID <<< "$resolution"
echo "prepare-simulator: using $PLATFORM $RUNTIME_VERSION ($RUNTIME_ID)" >&2
if [ -n "$UDID" ]; then
    echo "prepare-simulator: the image has $DEVICE_NAME on $PLATFORM $RUNTIME_VERSION: $UDID" >&2
else
    echo "prepare-simulator: the image has no $DEVICE_NAME on $PLATFORM $RUNTIME_VERSION, creating one" >&2
    UDID="$(xcrun simctl create "$DEVICE_NAME" "$DEVICE_TYPE_ID" "$RUNTIME_ID")" \
        || fail "could not create $DEVICE_NAME on $PLATFORM $RUNTIME_VERSION"
    echo "prepare-simulator: created $DEVICE_NAME: $UDID" >&2
fi
xcrun simctl bootstatus "$UDID" -b >&2 || fail "$DEVICE_NAME ($UDID) did not finish booting"
printf '%s\n' "$UDID"
if [ -n "${DEVKIT_RESULT:-}" ]; then
    devkit_result_write --string udid "$UDID"
fi
