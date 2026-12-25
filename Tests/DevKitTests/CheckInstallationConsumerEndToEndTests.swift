import XCTest
import Foundation

/// The tagged copy, the build of the README's manifest and the pins it resolved, on the rig with its stand-in toolchain.
final class CheckInstallationConsumerEndToEndTests: XCTestCase {
    func test_aCleanLibrary_saysWhatWasChecked_andBuildsForTheFloorOfIOS_inItsOwnCaches() throws {
        let rig = try InstallationRig(testCase: self)

        let result = try rig.run()

        XCTAssertEqual(result.status, 0, "every check holds: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("no dependency but the approved ones, no plugin, no downloaded binary"),
            "the manifests: \(result.standardOutput)")
        XCTAssertTrue(result.standardOutput.contains("a copy tagged 1.2.0, resolves and builds for the iOS 18.0 simulator"),
            "the build: \(result.standardOutput)")
        let calls = try rig.calls()
        XCTAssertTrue(calls.contains("--triple arm64-apple-ios18.0-simulator"), "the floor of the package: \(calls)")
        XCTAssertTrue(calls.contains("--sdk /SDK"), "the SDK of the simulator: \(calls)")
        let build = try XCTUnwrap(calls.split(separator: "\n").first { $0.hasPrefix("swift build") }, calls)
            .split(separator: " ").map(String.init)
        for flag in ["--cache-path", "--config-path", "--security-path", "--scratch-path"] {
            let index = try XCTUnwrap(build.firstIndex(of: flag), "\(flag): \(calls)")
            XCTAssertTrue(build[index + 1].contains("/.build/devkit/check-installation/probe."),
                "\(flag): the state of the build stays in the probe: \(build[index + 1])")
        }
        XCTAssertEqual(try rig.probes(), [], "the probe is removed after a success")
    }

    // MARK: - Settings, signals and the copy

    func test_underJSON_aMissingOrARefusedSetting_isAConfigurationError() throws {
        for conf in ["DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\n", "DEVKIT_CONF_VERSION=1\nUNKNOWN_SETTING=1\n"] {
            let result = try InstallationRig(testCase: self, conf: conf).run(flags: ["--json"])

            let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
            let envelope = try XCTUnwrap(parsed as? [String: Any])
            XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "configuration",
                "the settings are what is wrong: \(result.standardOutput)")
        }
    }

    func test_aTermSignalDuringTheBuild_endsWith143_andLeavesNoProbe() throws {
        let rig = try InstallationRig(testCase: self)
        let marker = rig.fixture.directory.appendingPathComponent("building")
        let process = Process()
        process.executableURL = rig.devkit
        process.arguments = ["check-installation"]
        process.currentDirectoryURL = rig.repository
        process.environment = rig.fixture.shimmedEnvironment(adding: ["FAKE_SLOW_BUILD": marker.path])
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        for _ in 0..<600 where !FileManager.default.fileExists(atPath: marker.path) { usleep(50_000) }

        process.terminate()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 143, "128 + the number of the signal")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path + ".done"),
            "the script ends after its build, so that nothing writes into the probe that it removes")
        XCTAssertEqual(try rig.probes(), [], "the probe is removed after the build has ended")
    }

    func test_theCopy_isBuiltAtTheFloorOfThePackage_withItsLinks_andWithoutColour_andATestTargetHasASource() throws {
        let rig = try InstallationRig(testCase: self,
            dumps: ["Package.swift": InstallationRig.dump(platforms: ["ios": "17.4"]),
                "consumer": InstallationRig.consumerDump(["App", "AppTests"])])
        try FileManager.default.createSymbolicLink(atPath: rig.repository.appendingPathComponent("Sources/Lib/Link.swift").path,
            withDestinationPath: "Lib.swift")
        _ = try rig.fixture.capture("/usr/bin/env", ["git", "add", "-A"], in: rig.repository)

        // Empty here, so that the value the build sees is the one the command set.
        let result = try rig.run(environment: ["NO_COLOR": ""])

        XCTAssertEqual(result.status, 0, "every check holds: \(result.standardError)")
        let calls = try rig.calls()
        XCTAssertTrue(calls.contains("--triple arm64-apple-ios17.4-simulator"), "the floor of the package: \(calls)")
        XCTAssertTrue(calls.contains("link Sources/Lib/Link.swift"), "a link stays a link: \(calls)")
        XCTAssertTrue(calls.contains("NO_COLOR=1"), "the log of the build has no colour codes: \(calls)")
    }

    func test_aModuleOfTheCallersPythonPath_isNotLoaded() throws {
        let rig = try InstallationRig(testCase: self)
        let modules = rig.fixture.directory.appendingPathComponent("modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try "raise RuntimeError('broken')\n".write(to: modules.appendingPathComponent("dataclasses.py"), atomically: true,
            encoding: .utf8)

        let result = try rig.run(environment: ["PYTHONPATH": modules.path])

        XCTAssertEqual(result.status, 0, "the command uses its own modules: \(result.standardError)")
    }

    func test_underJSON_anEntryOfTheDependenciesThatCannotBeRead_isAConfigurationError() throws {
        let conf = "DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\nINSTALL_URL=\"\(InstallationRig.url)\"\n"
            + "INSTALL_DEPENDENCIES=(\"dep|only-two\")\n"

        let result = try InstallationRig(testCase: self, conf: conf).run(flags: ["--json"])

        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(parsed as? [String: Any])
        XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "configuration",
            "the value in devkit.conf is what is wrong: \(result.standardOutput)")
    }

    // MARK: - The repository of the caller, and its machine

    func test_aCallerWithGitVariables_keepsItsRepositoryUntouched() throws {
        let rig = try InstallationRig(testCase: self)
        let tags = try rig.fixture.capture("/usr/bin/env", ["git", "tag", "-l"], in: rig.repository).standardOutput
        let objects = try rig.objectCount()

        let result = try rig.run(environment: ["GIT_DIR": rig.repository.appendingPathComponent(".git").path])

        XCTAssertEqual(result.status, 0, "the check runs on its copy: \(result.standardError)")
        XCTAssertEqual(try rig.fixture.capture("/usr/bin/env", ["git", "tag", "-l"], in: rig.repository).standardOutput, tags,
            "no tag of the probe lands in the repository of the caller")
        XCTAssertEqual(try rig.objectCount(), objects, "and no commit")
    }

    func test_aHostileGitConfigurationOfTheMachine_doesNotReachTheCopy() throws {
        let rig = try InstallationRig(testCase: self)
        let config = rig.fixture.directory.appendingPathComponent("hostile.gitconfig")
        let excludes = rig.fixture.directory.appendingPathComponent("excludes")
        try "*.swift\n".write(to: excludes, atomically: true, encoding: .utf8)
        try ("[core]\nexcludesFile = \(excludes.path)\n[commit]\ngpgsign = true\ncleanup = nonsense\n"
            + "[gpg]\nprogram = /usr/bin/false\n")
            .write(to: config, atomically: true, encoding: .utf8)

        let result = try rig.run(environment: ["GIT_CONFIG_GLOBAL": config.path])

        XCTAssertEqual(result.status, 0, "every tracked file is copied, committed and tagged: \(result.standardError)")
    }

    func test_aFindingStaysStatus1_whenALaterCheckCannotRun_andTheProbeIsRemoved() throws {
        let dump = InstallationRig.dump(targets: [["name": "B", "type": "plugin", "settings": [Any]()]])
        let rig = try InstallationRig(testCase: self, dumps: ["Package.swift": dump])

        let result = try rig.run(environment: ["FAKE_NO_SDK": "1"])

        XCTAssertEqual(result.status, 1, "a finding wins: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("not run:"), "the check that did not run is said: \(result.standardError)")
        XCTAssertEqual(try rig.probes(), [], "the probe is removed after a finding")
    }

    func test_aToolThatFailsWithoutAWordAboutTheManifest_isStatus2() throws {
        let result = try InstallationRig(testCase: self).run(environment: ["FAKE_DUMP_FAILS": "1"])

        XCTAssertEqual(result.status, 2, "a full disk is not the repository's fault: \(result.standardError)")
    }

    func test_theSelfTest_runsItsCases_oneByName_andFailsWhenAReaderIsBroken() throws {
        let rig = try InstallationRig(testCase: self)

        let all = try rig.run(["--self-test"])
        let one = try rig.run(["--self-test", "a branch is named"])
        let none = try rig.run(["--self-test", "no such case"])

        XCTAssertEqual(all.status, 0, "every case holds: \(all.standardError)")
        XCTAssertTrue(all.standardOutput.hasSuffix("checks ok\n"), "the count: \(all.standardOutput)")
        XCTAssertEqual(one.standardOutput, "check-installation: self-test: 1 checks ok\n", "one case")
        XCTAssertEqual(none.status, 2, "no such case: \(none.standardError)")
    }

    func test_aReaderThatNoLongerCompares_failsTheSelfTest() throws {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let resources = directory.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.copyItem(at: EndToEndFixture.resourceFolder(for: Self.self), to: resources)
        let readers = resources.appendingPathComponent("Scripts/lib/installation_readers.py")
        let original = try String(contentsOf: readers, encoding: .utf8)
        for (old, new) in [("if url != expected:", "if False:"), ("if newest and version != newest:", "if False:"),
            ("if held != wanted:", "if False:")] {
            XCTAssertTrue(original.contains(old), "the comparison is in the readers: \(old)")
            try original.replacingOccurrences(of: old, with: new).write(to: readers, atomically: true, encoding: .utf8)

            let result = try fixture.capture(resources.appendingPathComponent("run.sh").path,
                ["check-installation", "--self-test"], in: try fixture.makeRepository(named: "r\(new.count)\(old.count)"))

            XCTAssertEqual(result.status, 1, "\(old): \(result.standardError)")
        }
    }

    func test_aPackageWithMacOS_isBuiltForTheHost_andOneWithNeitherCannotBeChecked() throws {
        let host = try InstallationRig(testCase: self,
            files: ["README.md": InstallationRig.readme(platform: ".macOS(.v13)")],
            dumps: ["Package.swift": InstallationRig.dump(platforms: ["macos": "13.0"])])
        let neither = try InstallationRig(testCase: self,
            files: ["README.md": InstallationRig.readme(platform: ".watchOS(.v10)")],
            dumps: ["Package.swift": InstallationRig.dump(platforms: ["watchos": "10.0"])]).run()

        let built = try host.run()

        XCTAssertEqual(built.status, 0, "the host build: \(built.standardError)")
        XCTAssertTrue(built.standardOutput.contains("builds for the host"), "said: \(built.standardOutput)")
        XCTAssertFalse(try host.calls().contains("--triple"), "no triple for the host")
        XCTAssertEqual(neither.status, 2, "nothing to build for: \(neither.standardError)")
        XCTAssertTrue(neither.standardError.contains("declares neither macOS nor iOS"), "why: \(neither.standardError)")
    }

    func test_theFailuresOfTheCopyAndTheBuild_areNamed() throws {
        let noTarget = try InstallationRig(testCase: self, dumps: ["consumer": InstallationRig.consumerDump([])]).run()
        let failed = try InstallationRig(testCase: self).run(environment: ["FAKE_BUILD_FAIL": "1"])
        let noSDK = try InstallationRig(testCase: self).run(environment: ["FAKE_NO_SDK": "1"])

        XCTAssertEqual(noTarget.status, 1, "no target: \(noTarget.standardError)")
        XCTAssertTrue(noTarget.standardError.contains("has no target to build"), "said: \(noTarget.standardError)")
        XCTAssertEqual(failed.status, 1, "a finding: \(failed.standardError)")
        XCTAssertTrue(failed.standardError.contains("does not resolve or build by version"), "said: \(failed.standardError)")
        XCTAssertTrue(failed.standardError.contains("error: no such module 'Lib'"), "the words: \(failed.standardError)")
        XCTAssertEqual(noSDK.status, 2, "nothing was built: \(noSDK.standardError)")
        XCTAssertTrue(noSDK.standardError.contains("the SDK of the iOS simulator cannot be found"), "why: \(noSDK.standardError)")
    }

    func test_thePinsAreTheCopyAndTheApprovedDependencies_andNothingElse() throws {
        let url = InstallationRig.dependencyURL
        let copy = InstallationRig.pin("lib", "file:///copy")
        let dep = InstallationRig.pin("dep", url)
        let rows: [([[String: Any]], String)] = [
            ([dep], "Lib, the tagged copy, is not among the resolved packages"),
            ([copy, copy, dep], "is pinned 2 times"),
            ([copy], "dep, an approved dependency of the package, is not among the resolved packages"),
            ([copy, InstallationRig.pin("dep", url, version: "2.0.0")], "does not resolve this package"),
            ([copy, InstallationRig.pin("dep", url, version: nil)], "does not resolve this package"),
            ([copy, InstallationRig.pin("dep", "https://fork/Dep.git")], "does not resolve this package"),
            ([copy, dep, InstallationRig.pin("extra", "https://x/Extra.git")], "  extra (remoteSourceControl, 1.2.0, https://x/")
        ]
        for (pins, message) in rows {
            let result = try InstallationRig(testCase: self, pins: pins).run()

            XCTAssertEqual(result.status, 1, "\(message): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(message), "\(message): \(result.standardError)")
        }
    }

    func test_aTrackedFileThatTheTagWouldNotHold_isCounted() throws {
        let rig = try InstallationRig(testCase: self, files: ["Sources/Lib/Dropped.swift": "let d = 1\n"])
        try "Dropped.swift\n".write(to: rig.repository.appendingPathComponent("Sources/Lib/.gitignore"), atomically: true,
            encoding: .utf8)
        _ = try rig.fixture.capture("/usr/bin/env", ["git", "add", "-A", "-f"], in: rig.repository)

        let result = try rig.run()

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the tagged copy holds"), "said: \(result.standardError)")
    }

    func test_underJSON_theResultHasTheFiveKeys() throws {
        let result = try InstallationRig(testCase: self).run(flags: ["--json"])

        let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any])
        let object = try XCTUnwrap(envelope["result"] as? [String: Any], result.standardOutput)
        XCTAssertEqual(object["version"] as? String, "1.2.0", "the version: \(result.standardOutput)")
        XCTAssertEqual(object["copy"] as? String, "Lib", "the copy: \(result.standardOutput)")
        XCTAssertEqual(object["build"] as? String, "ios-simulator", "the build: \(result.standardOutput)")
        XCTAssertEqual(object["manifests"] as? [String], ["Package.swift"], "the files: \(result.standardOutput)")
        XCTAssertEqual(object["findings"] as? [String], [], "none: \(result.standardOutput)")
    }
}
