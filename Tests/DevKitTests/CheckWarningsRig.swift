import XCTest
import Foundation

/// A scratch checkout and the canned build logs that `check-warnings` reads. The checkout lies under the temporary
/// folder, which on macOS is behind a link (`/var` is `/private/var`), so a log can print the path the system gave
/// or the real one.
struct CheckWarningsRig {
    let fixture: EndToEndFixture
    /// The checkout by the path the system gave it.
    let checkout: String
    /// The same folder by its real path.
    let physical: String
    /// A link of our own to the checkout.
    let link: String
    let resources: URL
    let resultFile: URL

    init(fixture: EndToEndFixture, testCase: AnyClass) throws {
        self.fixture = fixture
        let repository = try fixture.makeRepository(named: "checkout")
        for folder in ["Sources/Lib", ".build/checkouts/Dep"] {
            try FileManager.default.createDirectory(
                at: repository.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try "let a = 1\n".write(to: repository.appendingPathComponent("Sources/Lib/A.swift"), atomically: true, encoding: .utf8)
        let linkURL = fixture.directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: repository)
        checkout = repository.path
        physical = EndToEndFixture.realPath(repository)
        link = linkURL.path
        resources = EndToEndFixture.resourceFolder(for: testCase)
        resultFile = fixture.directory.appendingPathComponent("result.json")
        XCTAssertTrue(
            FileManager.default.createFile(atPath: resultFile.path, contents: nil), "the result file exists, as devkit makes it")
    }

    var script: URL { resources.appendingPathComponent("Scripts/check-warnings.sh") }

    // MARK: Canned log lines

    func compileXcode(_ prefix: String) -> String {
        "SwiftCompile normal arm64 \(prefix)/Sources/Lib/A.swift (in target 'Lib' from project 'Lib')"
    }

    func compileSwiftPM(_ prefix: String) -> String {
        "/usr/bin/swift-frontend -frontend -c -primary-file \(prefix)/Sources/Lib/A.swift -module-name Lib"
    }

    func namesOnly(_ prefix: String) -> String {
        "cd \(prefix)/.swiftpm/xcode\n-I \(prefix)/.build/debug/Modules"
    }

    func warning(_ prefix: String) -> String {
        "\(prefix)/Sources/Lib/A.swift:3:5: warning: variable was never used"
    }

    // MARK: Running

    /// The script as devkit starts it, with `root` as the repository root, on a log with these lines.
    func run(
        log: String, root: String? = nil, extra: [String] = [], locale: String? = nil, environment: [String: String] = [:]
    ) throws -> Captured {
        try run(logBytes: Data(log.utf8), root: root, extra: extra, locale: locale, environment: environment)
    }

    func run(
        logBytes: Data, root: String? = nil, extra: [String] = [], locale: String? = nil, environment: [String: String] = [:]
    ) throws -> Captured {
        let log = fixture.directory.appendingPathComponent("log.txt")
        try logBytes.write(to: log)
        return try runScript([log.path] + extra, root: root, locale: locale, environment: environment)
    }

    /// `environment` is what the caller of devkit had set, for instance a variable of Git.
    func runScript(
        _ arguments: [String], root: String? = nil, locale: String? = nil, environment inherited: [String: String] = [:]
    ) throws -> Captured {
        let root = root ?? checkout
        var environment = fixture.shimmedEnvironment(adding: [
            "DEVKIT_REPO_ROOT": root, "DEVKIT_RESOURCES": resources.path, "DEVKIT_CONF": root + "/devkit.conf",
            "DEVKIT_WORK": root + "/.build/devkit", "DEVKIT_RESULT": resultFile.path
        ].merging(inherited) { _, added in added })
        if let locale { environment["LC_ALL"] = locale }
        try Data().write(to: resultFile)
        return try fixture.capture(
            "/bin/bash", [script.path] + arguments, in: URL(fileURLWithPath: checkout), environment: environment)
    }

    /// The result file as an object.
    func result() throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: resultFile))
        return try XCTUnwrap(object as? [String: Any], "the result is one JSON object")
    }

    func git(_ arguments: [String]) throws {
        let identity = ["git", "-c", "user.name=probe", "-c", "user.email=probe@example.invalid"]
        let result = try fixture.capture("/usr/bin/env", identity + arguments, in: URL(fileURLWithPath: checkout))
        XCTAssertEqual(result.status, 0, "git \(arguments) works: \(result.standardError)")
    }
}
