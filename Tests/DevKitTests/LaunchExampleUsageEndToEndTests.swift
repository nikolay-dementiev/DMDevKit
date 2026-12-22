import XCTest
import Foundation

final class LaunchExampleUsageEndToEndTests: XCTestCase {
    private let udid = LaunchExampleRig.udid

    func test_badArguments_areUsageErrorsBeforeAnyCallOfSimctlOrXcodebuild() throws {
        let screenshot = ["--screenshot", "shot.png"]
        let cases: [(String, [String])] = [
            ("no udid", ["--app", "x.app"]),
            ("a udid without a value", ["--udid"]),
            ("an unknown option", ["--udid", udid, "--nope"]),
            ("--settle without --screenshot", ["--udid", udid, "--settle", "3:1"]),
            ("--timeout without --screenshot", ["--udid", udid, "--timeout", "9"]),
            ("one frame", ["--udid", udid, "--settle", "1:1"] + screenshot),
            ("frames that are not a number", ["--udid", udid, "--settle", "x:1"] + screenshot),
            ("seconds that are not a number", ["--udid", udid, "--settle", "3:x"] + screenshot),
            ("a settle without a colon", ["--udid", udid, "--settle", "3"] + screenshot),
            ("a timeout that is not a number", ["--udid", udid, "--timeout", "abc"] + screenshot),
            ("a timeout that is not longer than the seconds", ["--udid", udid, "--settle", "3:2", "--timeout", "2"] + screenshot),
            ("an appearance that is not light or dark", ["--udid", udid, "--appearance", "sepia"]),
            ("a folder of the screenshot that does not exist", ["--udid", udid, "--screenshot", "missing/shot.png"])
        ]
        for (name, arguments) in cases {
            let sut = try makeSUT()

            let result = try failure(of: sut, arguments)

            XCTAssertEqual(result.captured.status, 2, "\(name): a mistake of the caller is status 2")
            XCTAssertEqual(result.kind, "usage", "\(name): kind usage")
            XCTAssertEqual(sut.rig.xcrunCalls().count, 0, "\(name): simctl was not called")
            XCTAssertEqual(sut.rig.xcodebuildCalls().count, 0, "\(name): xcodebuild was not called")
        }
    }

    func test_numbersWithALeadingZero_areReadInBaseTen() throws {
        let sut = try makeSUT()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", "shot.png", "--settle", "02:00", "--timeout", "08"])

        XCTAssertEqual(result.status, 0, "08 is eight, not an invalid octal number: \(result.standardError)")
    }

    func test_aUdidThatIsNotBooted_isAnEnvironmentFailureThatNamesPrepareSimulator() throws {
        for (name, state, udid) in [("shut down", "Shutdown", udid), ("unknown", "Booted", "0000-NOT-THERE")] {
            let sut = try makeSUT(config: ["deviceState": state])

            let result = try failure(of: sut, ["--udid", udid, "--app", sut.rig.app.path])

            XCTAssertEqual(result.captured.status, 2, "\(name): there is no booted simulator with that udid")
            XCTAssertEqual(result.kind, "environment", "\(name): the machine is not ready")
            XCTAssertTrue(result.captured.standardError.contains("prepare-simulator"),
                "\(name): the line names the command that boots one: \(result.captured.standardError)")
            XCTAssertFalse(sut.rig.simctlSummary().contains { $0.hasPrefix("simctl uninstall") || $0.hasPrefix("simctl boot") },
                "\(name): nothing was installed and no simulator was booted")
        }
    }

    func test_anAppThatIsNoApp_isUsage() throws {
        let sut = try makeSUT()
        let folder = sut.rig.fixture.directory.appendingPathComponent("not-an-app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for (name, path) in [("a folder without an Info.plist", folder.path), ("a path that is not there",
            folder.path + "/x.app")] {
            let result = try failure(of: sut, ["--udid", udid, "--app", path])

            XCTAssertEqual(result.captured.status, 2, "\(name): --app has to be an app")
            XCTAssertEqual(result.kind, "usage", "\(name): the caller named it")
        }
    }

    func test_withoutAnApp_aMissingSchemeOrProject_isAConfigurationFailureBeforeTheBuild() throws {
        let onlyProject = "DEVKIT_CONF_VERSION=1\nEXAMPLE_PROJECT=\"Example.xcodeproj\"\n"
        let onlyScheme = "DEVKIT_CONF_VERSION=1\nEXAMPLE_SCHEME=\"Example\"\n"
        let noProjectFolder = "DEVKIT_CONF_VERSION=1\nEXAMPLE_PROJECT=\"Gone.xcodeproj\"\nEXAMPLE_SCHEME=\"Example\"\n"
        for (name, conf) in [("no scheme", onlyProject), ("no project", onlyScheme), ("a project that is not there",
            noProjectFolder)] {
            let sut = try makeSUT(conf: conf)

            let result = try failure(of: sut, ["--udid", udid])

            XCTAssertEqual(result.captured.status, 2, "\(name): the build cannot start")
            XCTAssertEqual(result.kind, "configuration", "\(name): the settings of the repository are wrong")
            XCTAssertEqual(sut.rig.xcodebuildCalls().count, 0, "\(name): xcodebuild was not called")
        }
    }

    func test_withAnApp_theExampleSettingsAreNotNeeded() throws {
        let sut = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\n")

        let result = try sut.rig.run(sut.rig.baseArguments)

        XCTAssertEqual(result.status, 0, "no build, so no EXAMPLE_PROJECT and no EXAMPLE_SCHEME: \(result.standardError)")
    }

    // MARK: - Helpers

    struct SUT {
        let rig: LaunchExampleRig
    }

    private func makeSUT(conf: String? = nil, config: [String: String] = [:]) throws -> SUT {
        SUT(rig: try LaunchExampleRig(testCase: self, conf: conf, config: config))
    }

    private func failure(of sut: SUT, _ arguments: [String]) throws -> (captured: Captured, kind: String?) {
        let captured = try sut.rig.run(arguments, json: true)
        let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(captured.standardOutput)")
        return (captured, (object["error"] as? [String: Any])?["kind"] as? String)
    }
}
