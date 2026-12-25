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
        for flag in ["--cache-path", "--config-path", "--security-path"] {
            XCTAssertTrue(calls.contains(flag), "\(flag): the state of the build stays in the probe: \(calls)")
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
