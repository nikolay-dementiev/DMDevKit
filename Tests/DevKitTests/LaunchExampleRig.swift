import XCTest
import Foundation

/// A repository, a built example app and shims of `xcrun` and `xcodebuild` that keep their state in files, so that a test
/// can read what the script asked for and decide what the simulator answers.
///
/// The shim of `xcrun` imitates the `simctl` calls of `launch-example` with the answers measured on Xcode 27.2: `list devices -j`
/// has the device and its state, `uninstall` ends 0 for an app that is not there, `install` reads the bundle id of the app,
/// `launch` prints `<bundle id>: <pid>`, `spawn <udid> launchctl list` has one line per app that runs, `ui <udid> appearance`
/// prints light or dark, `io <udid> screenshot --type=png <file>` writes the next frame of the scenario and `status_bar`
/// sets and clears an override.
struct LaunchExampleRig {
    static let udid = "A1B2C3D4-0000-1111-2222-333344445555"
    static let bundleId = "com.example.demo"

    let fixture: EndToEndFixture
    let repository: URL
    let devkit: URL
    let script: URL
    let environment: [String: String]
    let state: URL
    let app: URL

    init(testCase: XCTestCase, conf: String? = nil, config: [String: String] = [:]) throws {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        self.fixture = fixture
        repository = try fixture.makeRepository()
        devkit = EndToEndFixture.devkitURL(for: type(of: testCase))
        let resources = EndToEndFixture.resourceFolder(for: type(of: testCase))
        script = resources.appendingPathComponent("Scripts/launch-example.sh")
        state = fixture.directory.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state.appendingPathComponent("config"), withIntermediateDirectories: true)
        let project = repository.appendingPathComponent("Example.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try (conf ?? "DEVKIT_CONF_VERSION=1\nEXAMPLE_PROJECT=\"Example.xcodeproj\"\nEXAMPLE_SCHEME=\"Example\"\n")
            .write(to: repository.appendingPathComponent("devkit.conf"), atomically: true, encoding: .utf8)
        app = fixture.directory.appendingPathComponent("prebuilt/Example.app", isDirectory: true)
        try Self.makeApp(at: app, bundleId: Self.bundleId)
        try fixture.writeShim(named: "xcrun", body: Self.xcrunShim(state: state.path))
        try fixture.writeShim(named: "xcodebuild", body: Self.xcodebuildShim(state: state.path))
        environment = fixture.shimmedEnvironment(adding: [
            "LAUNCH_EXAMPLE_POLL_MILLISECONDS": "5",
            "DEVKIT_REPO_ROOT": EndToEndFixture.realPath(repository),
            "DEVKIT_RESOURCES": resources.path,
            "DEVKIT_CONF": EndToEndFixture.realPath(repository) + "/devkit.conf",
            "DEVKIT_WORK": EndToEndFixture.realPath(repository) + "/.build/devkit"
        ])
        for (name, value) in config { try set(name, value) }
    }

    // MARK: - Scenario

    /// Sets what a shim answers: see the `cfg` names in the shims.
    func set(_ name: String, _ value: String) throws {
        try value.write(to: state.appendingPathComponent("config/\(name)"), atomically: true, encoding: .utf8)
    }

    /// The frames that the screen shows after the example was launched, one name per screenshot; the last one repeats.
    func setFrames(_ names: [String]) throws {
        try set("frames", names.joined(separator: "\n") + "\n")
    }

    // MARK: - Runs

    /// Through the built `devkit`, as a library wrapper does.
    func run(_ arguments: [String], json: Bool = false, in directory: URL? = nil,
             extra: [String: String] = [:]) throws -> Captured {
        try fixture.capture(devkit.path, (json ? ["--json"] : []) + ["launch-example"] + arguments, in: directory ?? repository,
            environment: environment.merging(extra) { $1 })
    }

    /// The script on its own, with the variables that devkit would give it.
    func runScript(_ arguments: [String], extra: [String: String] = [:]) throws -> Captured {
        try fixture.capture("/bin/bash", [script.path] + arguments, in: repository,
            environment: environment.merging(extra) { $1 })
    }

    /// The arguments of the common case: the booted device and the app that exists.
    var baseArguments: [String] { ["--udid", Self.udid, "--app", app.path] }

    // MARK: - What the shims saw

    /// Each call of `xcrun` as its list of arguments, in order.
    func xcrunCalls() -> [[String]] { calls(in: "xcrun.log") }

    /// Each call of `xcodebuild` as its list of arguments, in order.
    func xcodebuildCalls() -> [[String]] { calls(in: "xcodebuild.log") }

    /// The arguments of each launch of the example, in order.
    func launchArguments() -> [[String]] { calls(in: "launch-args.log") }

    /// The `simctl` calls as one string each (`simctl launch <udid> ...`), for an order check.
    func simctlSummary() -> [String] {
        xcrunCalls().map { $0.joined(separator: " ").replacingOccurrences(of: Self.udid, with: "<udid>") }
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: state.appendingPathComponent(name).path)
    }

    func read(_ name: String) -> String {
        (try? String(contentsOf: state.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    private func calls(in log: String) -> [[String]] {
        var result: [[String]] = []
        for line in read(log).split(separator: "\n", omittingEmptySubsequences: false) {
            if line == "call" {
                result.append([])
            } else if line.hasPrefix("arg:["), line.hasSuffix("]"), !result.isEmpty {
                result[result.count - 1].append(String(line.dropFirst(5).dropLast()))
            } else if !result.isEmpty, !line.isEmpty, !result[result.count - 1].isEmpty {
                // An argument that holds a line break continues the last one.
                result[result.count - 1][result[result.count - 1].count - 1] += "\n" + line
            }
        }
        return result
    }

    // MARK: - Apps

    static func makeApp(at url: URL, bundleId: String) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>\(bundleId)</string></dict></plist>
        """
        try plist.write(to: url.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
    }

    // MARK: - Shims

    // The shim is one script in one literal, so the body is long by its nature; splitting it would hide its order.
    // swiftlint:disable:next function_body_length
    private static func xcrunShim(state: String) -> String {
        #"""
        S='\#(state)'
        { echo call; for a in "$@"; do printf 'arg:[%s]\n' "$a"; done; } >> "$S/xcrun.log"
        cfg() { if [ -f "$S/config/$1" ]; then cat "$S/config/$1"; else printf '%s' "$2"; fi; }
        block() {
            if [ "$(cfg blockIn none)" = "$1" ]; then : > "$S/blocked-$1"; sleep "$(cfg blockSeconds 2)"; fi
        }
        [ "$1" = simctl ] || { echo "unexpected xcrun call: $*" >&2; exit 64; }
        shift
        sub="$1"; shift
        case "$sub" in
        list)
            if [ "$1 $2" = "devices -j" ]; then
                printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"name":"iPhone 17","udid":"%s",' \
                    '\#(LaunchExampleRig.udid)'
                printf '"state":"%s","isAvailable":true}]}}\n' "$(cfg deviceState Booted)"
                exit "$(cfg listStatus 0)"
            fi
            ;;
        uninstall)
            grep -v -x -F -- "$2" "$S/installed" > "$S/installed.new" 2>/dev/null || true
            mv "$S/installed.new" "$S/installed" 2>/dev/null || true
            grep -v -x -F -- "$2" "$S/running" > "$S/running.new" 2>/dev/null || true
            mv "$S/running.new" "$S/running" 2>/dev/null || true
            exit "$(cfg uninstallStatus 0)"
            ;;
        install)
            st="$(cfg installStatus 0)"
            [ "$st" = 0 ] || { echo "install failed" >&2; exit "$st"; }
            /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$2/Info.plist" >> "$S/installed"
            exit 0
            ;;
        launch)
            bundle="$2"; shift 2
            if [ "$bundle" = com.apple.springboard ]; then echo home > "$S/screen"; echo "$bundle: 1"; exit 0; fi
            block launch
            st="$(cfg launchStatus 0)"
            [ "$st" = 0 ] || { echo "launch failed" >&2; exit "$st"; }
            { echo call; for a in "$@"; do printf 'arg:[%s]\n' "$a"; done; } >> "$S/launch-args.log"
            echo app > "$S/screen"; echo "$bundle" >> "$S/running"; : > "$S/listings"; : > "$S/frames-taken"
            echo "$bundle: $(cfg pid 4242)"
            exit 0
            ;;
        spawn)
            n=$(( $(wc -l < "$S/listings" 2>/dev/null || echo 0) + 1 )); echo x >> "$S/listings"
            printf 'PID\tStatus\tLabel\n'
            printf '%s\t0\tUIKitApplication:%s2[ffff][rb-legacy]\n' 4343 "$(head -1 "$S/running" 2>/dev/null)"
            if [ "$n" -le "$(cfg aliveListings 1000000)" ]; then
                while read -r b; do
                    printf '%s\t0\tUIKitApplication:%s[ab12][rb-legacy]\n' "$(cfg listedPid "$(cfg pid 4242)")" "$b"
                done < "$S/running"
            fi
            exit 0
            ;;
        ui)
            if [ "$2" = appearance ]; then
                if [ -n "$3" ]; then
                    echo "ui appearance $3" >> "$S/events.log"; block appearance
                    echo "$3" > "$S/appearance"; exit "$(cfg appearanceStatus 0)"
                fi
                cat "$S/appearance" 2>/dev/null || echo light
                exit 0
            fi
            ;;
        status_bar)
            if [ "$2" = override ]; then
                echo "override" >> "$S/events.log"; block override
                st="$(cfg overrideStatus 0)"; [ "$st" = 0 ] || exit "$st"
                : > "$S/override-set"; exit 0
            fi
            if [ "$2" = clear ]; then echo "clear" >> "$S/events.log"; rm -f "$S/override-set"; exit 0; fi
            ;;
        io)
            if [ "$2" = screenshot ]; then
                st="$(cfg screenshotStatus 0)"; [ "$st" = 0 ] || { echo "screenshot failed" >&2; exit "$st"; }
                file="$4"
                if [ "$(cat "$S/screen" 2>/dev/null)" != app ]; then printf 'frame:home\n' > "$file"; exit 0; fi
                echo x >> "$S/frames-taken"; n=$(wc -l < "$S/frames-taken" | tr -d ' ')
                total=$(grep -c . "$S/config/frames" 2>/dev/null || echo 0)
                if [ "$total" = 0 ]; then printf 'frame:app\n' > "$file"; exit 0; fi
                [ "$n" -le "$total" ] || n="$total"
                printf 'frame:%s\n' "$(sed -n "${n}p" "$S/config/frames")" > "$file"
                exit 0
            fi
            ;;
        terminate)
            echo "terminate $2" >> "$S/events.log"
            st="$(cfg terminateStatus 0)"; [ "$st" = 0 ] || exit "$st"
            grep -v -x -F -- "$2" "$S/running" > "$S/running.new" 2>/dev/null || true
            mv "$S/running.new" "$S/running" 2>/dev/null || true
            exit 0
            ;;
        esac
        echo "unexpected xcrun call: simctl $sub $*" >&2; exit 64
        """#
    }

    private static func xcodebuildShim(state: String) -> String {
        #"""
        S='\#(state)'
        { echo call; for a in "$@"; do printf 'arg:[%s]\n' "$a"; done; } >> "$S/xcodebuild.log"
        cfg() { if [ -f "$S/config/$1" ]; then cat "$S/config/$1"; else printf '%s' "$2"; fi; }
        derived=""
        while [ $# -gt 0 ]; do
            if [ "$1" = -derivedDataPath ]; then derived="$2"; fi
            shift
        done
        echo "Build log line one"
        st="$(cfg xcodebuildStatus 0)"
        if [ "$st" != 0 ]; then echo "error: the example does not build"; exit "$st"; fi
        products="$derived/Build/Products/Debug-iphonesimulator"
        for name in $(cfg builtApps Example); do
            mkdir -p "$products/$name.app"
            printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key>' \
                > "$products/$name.app/Info.plist"
            printf '<string>%s</string></dict></plist>\n' "$(cfg builtBundleId '\#(LaunchExampleRig.bundleId)')" \
                >> "$products/$name.app/Info.plist"
        done
        exit 0
        """#
    }
}
