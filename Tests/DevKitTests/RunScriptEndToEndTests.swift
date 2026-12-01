import XCTest
import Foundation

/// `Resources/run.sh`: runs one Bash command script without building devkit, in the environment devkit would give it.
final class RunScriptEndToEndTests: XCTestCase {
    func test_aScript_seesTheSameEnvironment_asUnderDevkit() throws {
        let sut = try makeSUT()
        try sut.replaceScript("ci-changes.sh", with: "#!/bin/bash\nexec /usr/bin/env -0 > \"$DUMP_FILE\"\n")
        let startFile = sut.fixture.directory.appendingPathComponent("start.sh")
        try "echo read-at-start >&2\n".write(to: startFile, atomically: true, encoding: .utf8)
        let hostile = [
            "BASH_ENV": startFile.path, "ENV": startFile.path, "SHELLOPTS": "xtrace", "BASHOPTS": "extdebug",
            "PS4": "$(echo expanded >&2)", "BASH_FUNC_git%%": "() { echo hijacked; }", "BASH_FUNC_awk%%": "() { exit 9; }",
            "GIT_DIR": sut.fixture.directory.appendingPathComponent("elsewhere").path, "DEVKIT_REPO_ROOT": "/elsewhere",
            "DEVKIT_EXTRA": "kept", "A VALUE": "with\ntwo lines"
        ]

        let swift = try sut.environmentSeen(by: sut.devkit.path, ["ci-changes"], adding: hostile)
        let shell = try sut.environmentSeen(by: sut.runScript.path, ["ci-changes"], adding: hostile)

        // Names only: the values of a runner's environment do not belong in the log of a failed test.
        let differing = Set(swift.keys).union(shell.keys).filter { swift[$0] != shell[$0] }.sorted()
        XCTAssertEqual(differing, [], "the same variables with the same values")
        XCTAssertEqual(shell["DEVKIT_EXTRA"], "kept", "what devkit hands on is handed on")
        XCTAssertEqual(shell["DEVKIT_REPO_ROOT"], EndToEndFixture.realPath(sut.repository), "the repository of the folder")
        XCTAssertEqual(shell["DEVKIT_WORK"], EndToEndFixture.realPath(sut.repository) + "/.build/devkit", "the work folder")
        XCTAssertNil(shell["BASH_ENV"], "nothing that runs code at the start of a shell is handed on")
        XCTAssertEqual(shell.keys.filter { $0.hasPrefix("BASH_FUNC_") }, [], "no exported function is handed on")
    }

    func test_argumentsStandardInputOutputAndStatus_passThrough() throws {
        let sut = try makeSUT()
        try sut.replaceScript("ci-changes.sh", with: """
            #!/bin/bash
            printf '[%s]' "$@"; echo; cat; echo to-the-log >&2; exit 7
            """)

        let result = try sut.fixture.capture("/bin/bash",
            ["-c", "echo from-input | \"$0\" ci-changes \"$@\"", sut.runScript.path, "a b", "", "*", "two\nlines", "--x"],
            in: sut.repository, environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.status, 7, "the status of the script")
        XCTAssertEqual(result.standardOutput, "[a b][][*][two\nlines][--x]\nfrom-input\n", "arguments and input as given")
        XCTAssertEqual(result.standardError, "to-the-log\n", "standard error of the script alone")
    }

    func test_aRealCommand_answersAsUnderDevkit_fromAFolderBelowTheRoot() throws {
        let sut = try makeSUT()
        let below = sut.repository.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: below, withIntermediateDirectories: true)

        let result = try sut.fixture.capture("/bin/bash",
            ["-c", "echo README.md | \"$0\" ci-changes --classify pull_request ref", sut.runScript.path],
            in: below, environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.status, 0, "the command runs: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "light=run\nheavy=skip\n", "its own answer")
    }

    func test_whatCannotBeRunThisWay_isStatus64() throws {
        let sut = try makeSUT()
        let cases: [([String], String)] = [
            ([], "usage:"), ([""], "usage:"), (["no-such-command"], "unknown command"), (["../run"], "unknown command"),
            (["lib/devkit-conf"], "unknown command"), (["Lint"], "unknown command"), (["--help"], "unknown command"),
            (["export-coverage"], "needs devkit")
        ]

        for (arguments, named) in cases {
            let result = try sut.run(arguments)

            XCTAssertEqual(result.status, 64, "\(arguments): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(named),
                "\(arguments): the message says '\(named)': \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "\(arguments): nothing on standard output")
        }
    }

    func test_aFolderOutsideARepository_isStatus64_withTheLineOfGit() throws {
        let sut = try makeSUT()

        let result = try sut.fixture.capture(sut.runScript.path, ["ci-changes"], in: sut.fixture.directory,
            environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.status, 64, "no repository, no command: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("not a git repository"), "git says why: \(result.standardError)")
    }

    func test_aCommandThatCannotBeStarted_isStatus70() throws {
        let noGit = try makeSUT()
        try noGit.fixture.writeShim(named: "git", body: "exit 127\n")
        let noAwk = try makeSUT()
        try noAwk.fixture.writeShim(named: "awk", body: "exit 1\n")
        let alone = try makeSUT()
        let copy = alone.fixture.directory.appendingPathComponent("run.sh")
        try FileManager.default.copyItem(at: alone.runScript, to: copy)

        let withoutGit = try noGit.run(["ci-changes"])
        let withoutAwk = try noAwk.run(["ci-changes"])
        let withoutScripts = try alone.fixture.capture(copy.path, ["ci-changes"], in: alone.repository,
            environment: alone.fixture.shimmedEnvironment())

        XCTAssertEqual(withoutGit.status, 70, "git cannot run: \(withoutGit.standardError)")
        XCTAssertEqual(withoutAwk.status, 70, "the environment cannot be read: \(withoutAwk.standardError)")
        XCTAssertEqual(withoutScripts.status, 70, "no scripts beside run.sh: \(withoutScripts.standardError)")
    }

    /// `cd` into an empty name stays where it is, so a folder found with a failing tool would be the caller's.
    func test_aFailingDirname_neverRunsAScriptOfTheRepository() throws {
        let sut = try makeSUT()
        try sut.fixture.writeShim(named: "dirname", body: "exit 1\n")
        let own = sut.repository.appendingPathComponent("Scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try "#!/bin/bash\necho of-the-repository\n".write(to: own.appendingPathComponent("ci-changes.sh"), atomically: true,
            encoding: .utf8)

        let result = try sut.fixture.capture("/bin/bash",
            ["-c", "echo README.md | \"$0\" ci-changes --classify pull_request ref", sut.runScript.path],
            in: sut.repository, environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.standardOutput, "light=run\nheavy=skip\n", "the script beside run.sh: \(result.standardError)")
        XCTAssertEqual(result.status, 0, "run.sh needs no dirname: \(result.standardError)")
    }

    func test_exportedFunctionsAreRemoved_whenNoTemporaryFileCanBeWritten() throws {
        let sut = try makeSUT()
        try sut.replaceScript("ci-changes.sh", with: "#!/bin/bash\n/usr/bin/env\n")

        // The output goes through a pipe: the limit would end a script that writes it to a file.
        let script = "set -o pipefail; (ulimit -f 0; exec \"$0\" ci-changes 2>&1) | cat"
        let result = try sut.fixture.capture("/bin/bash", ["-c", script, sut.runScript.path], in: sut.repository,
            environment: sut.fixture.shimmedEnvironment(adding: ["BASH_FUNC_probe%%": "() { :; }"]))

        XCTAssertEqual(result.status, 0, "the script runs: \(result.standardError)")
        // No value of the output in the message: it is the environment of the runner.
        XCTAssertFalse(result.standardOutput.contains("BASH_FUNC_"), "no exported function is handed on")
    }

    func test_theFileInTheRepository_isExecutable() throws {
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let file = root.appendingPathComponent("Sources/devkit/Resources/run.sh")

        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? Int, "permissions")

        XCTAssertEqual(permissions & 0o111, 0o111, "a job runs the file by its path")
    }

    // MARK: - Helpers

    /// A copy of devkit and its resources, so that a test can put its own script in place of one.
    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        let resources: URL
        var runScript: URL { resources.appendingPathComponent("run.sh") }

        func run(_ arguments: [String]) throws -> Captured {
            try fixture.capture(runScript.path, arguments, in: repository, environment: fixture.shimmedEnvironment())
        }

        func replaceScript(_ name: String, with body: String) throws {
            try body.write(to: resources.appendingPathComponent("Scripts/\(name)"), atomically: false, encoding: .utf8)
        }

        /// The environment a script sees, without the four variables bash sets by itself. Paths of the resource folder are
        /// resolved, because devkit and the shell can name the same folder through `/var` and `/private/var`.
        func environmentSeen(by executable: String, _ arguments: [String], adding extra: [String: String]) throws
            -> [String: String] {
            let dump = fixture.directory.appendingPathComponent("env-\(UUID().uuidString)")
            var environment = fixture.shimmedEnvironment(adding: extra)
            environment["DUMP_FILE"] = dump.path
            let result = try fixture.capture(executable, arguments, in: repository, environment: environment)
            XCTAssertEqual(result.status, 0, "\(executable) runs the script: \(result.standardError)")
            XCTAssertEqual(result.standardError, "", "\(executable): no code of the caller ran")
            var seen: [String: String] = [:]
            for entry in try String(contentsOf: dump, encoding: .utf8).split(separator: "\0") {
                let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                seen[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
            }
            for key in ["SHLVL", "_", "PWD", "OLDPWD", "DUMP_FILE"] { seen[key] = nil }
            if let folder = seen["DEVKIT_RESOURCES"] {
                seen["DEVKIT_RESOURCES"] = EndToEndFixture.realPath(URL(fileURLWithPath: folder))
            }
            return seen
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let built = EndToEndFixture.devkitURL(for: Self.self).resolvingSymlinksInPath()
        let builtResources = EndToEndFixture.resourceFolder(for: Self.self).resolvingSymlinksInPath()
        let products = built.deletingLastPathComponent()
        let relative = builtResources.pathComponents.dropFirst(products.pathComponents.count)
        let bundleName = try XCTUnwrap(relative.first, "the resource folder is in a bundle beside devkit")
        let installed = directory.appendingPathComponent("installed", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        let devkit = installed.appendingPathComponent("devkit")
        try FileManager.default.copyItem(at: built, to: devkit)
        try FileManager.default.copyItem(at: products.appendingPathComponent(bundleName),
            to: installed.appendingPathComponent(bundleName))
        return SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: devkit,
            resources: relative.reduce(installed) { $0.appendingPathComponent($1) }
        )
    }
}
