import XCTest
import Foundation

/// What `devkit check-installation` asks of the manifests, the README and the changelog, and how it takes its arguments.
final class CheckInstallationManifestEndToEndTests: XCTestCase {
    // MARK: - Usage and settings

    func test_anotherArgument_aMissingSetting_andAMissingManifest_areStatus2() throws {
        let unknown = try InstallationRig(testCase: self).run(["--help-me"])
        let noURL = try InstallationRig(testCase: self, conf: "DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\n").run()
        let noModule = try InstallationRig(testCase: self, conf: "DEVKIT_CONF_VERSION=1\nINSTALL_URL=\"x\"\n").run()
        let noManifest = try InstallationRig(testCase: self, files: ["Package.swift": ""]).run()

        XCTAssertEqual([unknown.status, noURL.status, noModule.status, noManifest.status], [2, 2, 2, 2], "nothing was checked")
        XCTAssertTrue(unknown.standardError.contains("usage: check-installation [--self-test [<case>]]"),
            "the usage: \(unknown.standardError)")
        XCTAssertTrue(noURL.standardError.contains("devkit.conf sets no INSTALL_URL"), "named: \(noURL.standardError)")
        XCTAssertTrue(noModule.standardError.contains("devkit.conf sets no MODULE"), "named: \(noModule.standardError)")
        let none = "the repository has no Package.swift"
        XCTAssertTrue(noManifest.standardError.contains(none), "said: \(noManifest.standardError)")
    }

    // MARK: - The manifests

    func test_aDependencyThatIsNotTheApprovedOne_isAFinding() throws {
        let url = InstallationRig.dependencyURL
        let later: [String: Any] = ["range": [["lowerBound": "1.0.1", "upperBound": "2.0.0"]]]
        let rows: [[String: Any]] = [
            InstallationRig.remote("dep", url, later),
            InstallationRig.remote("dep", url, ["exact": ["1.0.0"]]),
            InstallationRig.remote("dep", url, ["branch": ["main"]]),
            InstallationRig.remote("dep", "https://fork.example.com/Dep.git", InstallationRig.range),
            ["fileSystem": [["identity": "dep", "path": "/x/dep"]]],
            InstallationRig.remote("other", url, ["revision": ["abc"]])
        ]
        for dependency in rows {
            let dump = InstallationRig.dump(dependencies: [dependency])

            let result = try InstallationRig(testCase: self, dumps: ["Package.swift": dump]).run()

            XCTAssertEqual(result.status, 1, "\(dependency): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("Package.swift: dependency '"), "\(dependency): \(result.standardError)")
        }
    }

    func test_aPlugin_aBinaryFromAURL_anUnsafeFlag_andAnEnvironmentRead_areFindings() throws {
        let targets: [([String: Any], String)] = [
            (["name": "A", "type": "regular", "pluginUsages": [["plugin": ["P", "x"]]], "settings": [Any]()], "uses a plugin"),
            (["name": "B", "type": "plugin", "settings": [Any]()], "is a plugin"),
            (["name": "C", "type": "binary", "url": "https://x/y.zip", "settings": [Any]()], "is a binary fetched from"),
            (["name": "D", "type": "binary", "settings": [Any]()], "has neither a url nor a path"),
            (["name": "E", "type": "regular", "settings": [["kind": ["unsafeFlags": ["_0": ["-x"]]]]]], "passes unsafe flags")
        ]
        for (target, message) in targets {
            let dump = InstallationRig.dump(targets: [target])

            let result = try InstallationRig(testCase: self, dumps: ["Package.swift": dump]).run()

            XCTAssertEqual(result.status, 1, "\(message): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(message), "\(message): \(result.standardError)")
        }
        let manifest = "// swift-tools-version: 6.0\nlet x = ProcessInfo.processInfo.environment\n"
        let environment = try InstallationRig(testCase: self, files: ["Package.swift": manifest]).run()
        XCTAssertEqual(environment.status, 1, "a read: \(environment.standardError)")
        XCTAssertTrue(environment.standardError.contains("Package.swift reads the environment"),
            "said: \(environment.standardError)")
    }

    func test_everyManifestFileIsRead_andItsNameIsSaid_andOneForNewerToolsCannotBeChecked() throws {
        let other = InstallationRig.dump(dependencies: [InstallationRig.remote("x", "https://x", ["branch": ["main"]])])

        let second = try InstallationRig(testCase: self,
            files: ["Package@swift-6.1.swift": "// swift-tools-version:6.1\n"], dumps: ["Package@swift-6.1.swift": other]).run()
        let newer = try InstallationRig(testCase: self, files: ["Package@swift-6.9.swift": "// swift-tools-version:6.9\n"]).run()
        let broken = try InstallationRig(testCase: self, files: ["Package.swift": "// swift-tools-version: 6.0\nBROKEN\n"]).run()

        XCTAssertTrue(second.standardError.contains("Package@swift-6.1.swift: dependency 'x'"), "named: \(second.standardError)")
        XCTAssertEqual(newer.status, 2, "the tools are older: \(newer.standardError)")
        XCTAssertTrue(newer.standardError.contains("needs swift-tools-version 6.9"), "why: \(newer.standardError)")
        XCTAssertEqual(broken.status, 1, "an error about the file: \(broken.standardError)")
        XCTAssertTrue(broken.standardError.contains("does not evaluate"), "said: \(broken.standardError)")
    }

    func test_aDumpOfAnotherShape_isAFinding() throws {
        let result = try InstallationRig(testCase: self,
            dumps: ["Package.swift": ["dependencies": "none", "targets": [Any]()]]).run()

        XCTAssertEqual(result.status, 1, "not understood: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the manifest cannot be read"), "said: \(result.standardError)")
    }

    // MARK: - The README and the changelog

    func test_theReadmeMustHaveOneManifest_thatAsksForThisPackageAtTheNewestRelease() throws {
        let exact = InstallationRig.readme().replacingOccurrences(of: "from:", with: "exact:")
        let rows: [(String, String)] = [
            ("no code\n", "has 0 package manifests"),
            (InstallationRig.readme() + InstallationRig.readme(), "has 2 package manifests"),
            (exact, "does not ask for the package"),
            (InstallationRig.readme(url: "https://example.com/Lib"), "README.md installs from"),
            (InstallationRig.readme(version: "1.1.0"), "README.md asks for version 1.1.0"),
            (InstallationRig.readme(platform: ".iOS(.v17)"), "the package needs"),
            (InstallationRig.readme(platform: ".watchOS(.v10)"), "a platform the package does not declare"),
            (InstallationRig.readme(platform: ""), "declares no platform")
        ]
        for (readme, message) in rows {
            let result = try InstallationRig(testCase: self, files: ["README.md": readme]).run()

            XCTAssertEqual(result.status, 1, "\(message): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(message), "\(message): \(result.standardError)")
        }
    }

    func test_aNewestHeadingWrittenWrongly_isNotPassedOver_andAMissingChangelogIsStatus2() throws {
        let wrong = try InstallationRig(testCase: self,
            files: ["CHANGELOG.md": "## [1.3.0] - 2026-02-01 \n## [1.2.0] - 2026-01-01\n"]).run()
        let none = try InstallationRig(testCase: self, files: ["CHANGELOG.md": ""]).run()

        XCTAssertEqual(wrong.status, 1, "a finding: \(wrong.standardError)")
        XCTAssertTrue(wrong.standardError.contains("check-installation: the newest release heading"),
            "named: \(wrong.standardError)")
        XCTAssertEqual(none.status, 2, "nothing to read: \(none.standardError)")
    }

    func test_twoFindingsInDifferentChecks_areBothSaid() throws {
        let dump = InstallationRig.dump(targets: [["name": "B", "type": "plugin", "settings": [Any]()]])

        let result = try InstallationRig(testCase: self, files: ["README.md": InstallationRig.readme(url: "https://x/Lib.git")],
            dumps: ["Package.swift": dump]).run()

        XCTAssertTrue(result.standardError.contains("is a plugin"), "the first: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("README.md installs from"), "the second: \(result.standardError)")
    }
}
