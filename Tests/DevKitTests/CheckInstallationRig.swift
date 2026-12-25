import XCTest
import Foundation

/// A scratch library for `devkit check-installation`, with a stand-in `swift` and `xcrun`: the manifest of the package is
/// the JSON a test gives (the form of `swift package dump-package`), and a build writes the pins a test gives.
struct InstallationRig {
    let fixture: EndToEndFixture
    let repository: URL
    let devkit: URL

    static let url = "https://example.com/Lib.git"
    static let dependencyURL = "https://example.com/Dep.git"
    static let dependency = "dep|\(dependencyURL)|1.0.0|2.0.0|runtime"

    static func readme(url: String = InstallationRig.url, version: String = "1.2.0", platform: String = ".iOS(.v18)") -> String {
        "```swift\n// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\", "
            + "platforms: [\(platform)], dependencies: [.package(url: \"\(url)\", from: \"\(version)\")], targets: [])\n```\n"
    }

    static func remote(_ identity: String, _ url: String, _ requirement: [String: Any]) -> [String: Any] {
        ["sourceControl": [["identity": identity, "location": ["remote": [["urlString": url]]], "requirement": requirement]]]
    }

    static var range: [String: Any] { ["range": [["lowerBound": "1.0.0", "upperBound": "2.0.0"]]] }

    static var approved: [String: Any] { remote("dep", dependencyURL, range) }

    static func dump(
        dependencies: [[String: Any]] = [approved],
        targets: [[String: Any]] = [["name": "Lib", "type": "regular", "settings": [Any](), "pluginUsages": NSNull()]],
        platforms: [String: String] = ["ios": "18.0"]
    ) -> [String: Any] {
        ["dependencies": dependencies, "targets": targets,
         "platforms": platforms.map { ["platformName": $0.key, "version": $0.value] }]
    }

    static func consumerDump(_ targets: [String] = ["App"]) -> [String: Any] {
        ["dependencies": [Any](), "targets": targets.map { ["name": $0, "type": $0.hasSuffix("Tests") ? "test" : "regular"] },
         "platforms": [Any]()]
    }

    static func pin(_ identity: String, _ location: String, version: String? = "1.2.0") -> [String: Any] {
        var state: [String: Any] = ["revision": "abc"]
        if let version { state["version"] = version } else { state["branch"] = "main" }
        return ["identity": identity, "kind": "remoteSourceControl", "location": location, "state": state]
    }

    static var pins: [[String: Any]] {
        [pin("lib", "file:///copy"), pin("dep", dependencyURL)]
    }

    init(
        testCase: XCTestCase,
        files: [String: String] = [:],
        conf: String? = nil,
        dumps: [String: [String: Any]] = [:],
        pins: [[String: Any]] = InstallationRig.pins
    ) throws {
        fixture = try EndToEndFixture()
        let directory = fixture.directory
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        repository = try fixture.makeRepository()
        devkit = EndToEndFixture.devkitURL(for: type(of: testCase))
        var all = [
            "Package.swift": "// swift-tools-version: 6.0\n",
            "README.md": Self.readme(),
            "CHANGELOG.md": "## [Unreleased]\n\n## [1.2.0] - 2026-01-01\n",
            "Sources/Lib/Lib.swift": "public let answer = 1\n",
            "devkit.conf": conf ?? "DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\nINSTALL_URL=\"\(Self.url)\"\n"
                + "INSTALL_DEPENDENCIES=(\"\(Self.dependency)\")\n"
        ]
        all.merge(files) { _, new in new }
        for (path, text) in all where !text.isEmpty {
            let file = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        _ = try fixture.capture("/usr/bin/env", ["git", "add", "-A"], in: repository)
        var answers: [String: Any] = ["Package.swift": Self.dump(), "consumer": Self.consumerDump()]
        for (name, dump) in dumps { answers[name] = dump }
        answers["resolved"] = ["version": 3, "pins": pins]
        for (name, value) in answers {
            try JSONSerialization.data(withJSONObject: value).write(to: directory.appendingPathComponent("\(name).json"))
        }
        let fake = directory.appendingPathComponent("fake.py")
        try Self.fake.write(to: fake, atomically: true, encoding: .utf8)
        try fixture.writeShim(named: "swift", body: "exec /usr/bin/python3 '\(fake.path)' '\(directory.path)' \"$@\"\n")
        try fixture.writeShim(named: "xcrun", body: "[ -z \"${FAKE_NO_SDK:-}\" ] || exit 1\necho /SDK\n")
    }

    func run(_ arguments: [String] = [], flags: [String] = [], environment: [String: String] = [:]) throws -> Captured {
        try fixture.capture(devkit.path, flags + ["check-installation"] + arguments, in: repository,
            environment: fixture.shimmedEnvironment(adding: environment))
    }

    func probes() throws -> [String] {
        let work = repository.appendingPathComponent(".build/devkit/check-installation")
        return try FileManager.default.contentsOfDirectory(atPath: work.path).filter { $0.hasPrefix("probe.") }
    }

    func objectCount() throws -> String {
        try fixture.capture("/usr/bin/env", ["git", "count-objects"], in: repository).standardOutput
    }

    func calls() throws -> String {
        try String(contentsOf: fixture.directory.appendingPathComponent("calls"), encoding: .utf8)
    }

    private static let fake = """
    import json, os, shutil, sys
    folder, args = sys.argv[1], sys.argv[2:]
    open(os.path.join(folder, "calls"), "a").write("swift " + " ".join(args) + "\\n")

    def option(flag):
        return args[args.index(flag) + 1] if flag in args else None

    if "--version" in args:
        print("Swift Package Manager - Swift 6.2.0"); sys.exit(0)
    where = option("--package-path")
    if "dump-package" in args:
        if os.environ.get("FAKE_DUMP_FAILS"):
            sys.stderr.write("error: unable to create a cache directory: No space left on device\\n"); sys.exit(1)
        name = os.path.basename(where)
        if "BROKEN" in open(where + "/Package.swift").read():
            sys.stderr.write("error: the manifest is wrong\\n"); sys.exit(1)
        name = name[:-2] if name.endswith(".d") else name
        print(open(os.path.join(folder, name + ".json")).read()); sys.exit(0)
    if args[0] == "build":
        slow = os.environ.get("FAKE_SLOW_BUILD")
        if slow:
            import time
            open(slow, "w").write("")
            time.sleep(2)
            os.makedirs(option("--scratch-path"), exist_ok=True)
            open(slow + ".done", "w").write("")
        probe = os.path.dirname(where)
        with open(os.path.join(folder, "calls"), "a") as log:
            log.write("NO_COLOR=" + os.environ.get("NO_COLOR", "") + "\\n")
            for root, _, names in os.walk(os.path.join(probe, "Lib", "Sources")):
                for name in names:
                    path = os.path.join(root, name)
                    if os.path.islink(path):
                        log.write("link " + os.path.relpath(path, os.path.join(probe, "Lib")) + "\\n")
        for target in json.load(open(os.path.join(folder, "consumer.json")))["targets"]:
            name = target["name"]
            if target["type"] == "test" and not os.path.exists(os.path.join(where, "Tests", name, name + ".swift")):
                print("error: a test target without a source"); sys.exit(1)
        if os.environ.get("FAKE_BUILD_FAIL"):
            print("Fetching\\n/x/App.swift:1:8: error: no such module 'Lib'"); sys.exit(1)
        shutil.copy(os.path.join(folder, "resolved.json"), where + "/Package.resolved")
        sys.exit(0)
    sys.exit(3)

    """
}
