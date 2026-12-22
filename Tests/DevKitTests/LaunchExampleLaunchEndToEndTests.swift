import XCTest
import Foundation

final class LaunchExampleLaunchEndToEndTests: XCTestCase {
    private let udid = LaunchExampleRig.udid
    private let bundleId = LaunchExampleRig.bundleId

    // MARK: - Install and launch

    func test_withAnApp_itUninstallsThenInstallsThenLaunchesTheExample_andBuildsNothing() throws {
        let sut = try makeSUT()

        let result = try sut.run(sut.baseArguments)

        XCTAssertEqual(result.status, 0, "the example is launched: \(result.standardError)")
        let steps = sut.simctlSummary().filter { ["simctl uninstall", "simctl install",
            "simctl launch"].contains(where: $0.hasPrefix) }
        XCTAssertEqual(steps, ["simctl uninstall <udid> \(bundleId)", "simctl install <udid> \(sut.app.path)",
                               "simctl launch <udid> \(bundleId)"],
            "a copy of an earlier run is removed first, so that the new build is what runs")
        XCTAssertEqual(sut.xcodebuildCalls().count, 0, "--app skips the build")
    }

    func test_standardOutput_isOneLineThatNamesTheAppItsPidAndTheSimulator() throws {
        let sut = try makeSUT(config: ["pid": "777"])

        let result = try sut.run(sut.baseArguments)

        XCTAssertEqual(result.standardOutput, "launched \(bundleId) (pid 777) on \(udid)\n", "a line a job can read")
    }

    func test_argumentsAfterTheDoubleDash_reachTheAppUnchanged() throws {
        let sut = try makeSUT()
        let arguments = ["--", "--scene", "two words", "", "-x", "--"]

        let result = try sut.run(sut.baseArguments + ["--"] + arguments)

        XCTAssertEqual(result.status, 0, "launched: \(result.standardError)")
        XCTAssertEqual(sut.launchArguments(), [arguments],
            "one word each, with the empty one, the one with a space and a second double dash, and none of ours added or dropped")
    }

    func test_withoutArgumentsForTheApp_nothingIsAddedToTheLaunch() throws {
        let sut = try makeSUT()

        _ = try sut.run(sut.baseArguments)

        XCTAssertEqual(sut.launchArguments(), [[]], "the app starts with no arguments")
    }

    func test_aFailedUninstall_aFailedInstall_andARefusedLaunch_areEnvironmentFailures() throws {
        for (name, config) in [("uninstall", ["uninstallStatus": "3"]), ("install", ["installStatus": "42"]),
                               ("launch", ["launchStatus": "4"])] {
            let sut = try makeSUT(config: config)

            let result = try sut.runJSON(sut.baseArguments)

            XCTAssertEqual(result.captured.status, 2, "\(name): simctl refused, which says nothing about the example")
            XCTAssertEqual(result.kind, "environment", "\(name): the machine did not take the call")
        }
    }

    // MARK: - Build

    func test_withoutAnApp_itBuildsTheConfiguredExampleForTheSimulatorAndInstallsWhatItBuilt() throws {
        let sut = try makeSUT()

        let result = try sut.run(["--udid", udid])

        XCTAssertEqual(result.status, 0, "built and launched: \(result.standardError)")
        let build = try XCTUnwrap(sut.xcodebuildCalls().first, "xcodebuild ran once")
        XCTAssertEqual(sut.xcodebuildCalls().count, 1, "one build")
        XCTAssertEqual(build.first, "build", "a build, not a build for testing")
        XCTAssertEqual(value(after: "-project", in: build)?.hasSuffix("/Example.xcodeproj"), true, "the project of devkit.conf")
        XCTAssertEqual(value(after: "-scheme", in: build), "Example", "the scheme of devkit.conf")
        XCTAssertEqual(value(after: "-destination", in: build), "id=\(udid)", "the simulator the caller named")
        XCTAssertTrue(build.contains("-onlyUsePackageVersionsFromResolvedFile"),
            "the build uses the pins of the repository and resolves nothing newer")
        let installed = sut.simctlSummary().first { $0.hasPrefix("simctl install") } ?? ""
        XCTAssertTrue(installed.hasSuffix("/Example.app"), "the app that the build produced was installed: \(installed)")
        XCTAssertTrue(sut.read("installed").contains(bundleId), "the bundle id is the one of the built app")
    }

    func test_aWorkspaceInDevkitConf_isBuiltWithTheWorkspaceOption() throws {
        let conf = "DEVKIT_CONF_VERSION=1\nEXAMPLE_PROJECT=\"Example.xcworkspace\"\nEXAMPLE_SCHEME=\"Example\"\n"
        let sut = try makeSUT(conf: conf)
        try FileManager.default.createDirectory(at: sut.rig.repository.appendingPathComponent("Example.xcworkspace"),
            withIntermediateDirectories: true)

        let result = try sut.run(["--udid", udid])

        let build = try XCTUnwrap(sut.xcodebuildCalls().first, "xcodebuild ran: \(result.standardError)")
        XCTAssertEqual(value(after: "-workspace", in: build)?.hasSuffix("/Example.xcworkspace"), true,
            "a workspace is not a project")
        XCTAssertNil(value(after: "-project", in: build), "no -project beside it")
    }

    func test_aBuildThatLeavesMoreThanOneApp_isRefusedAndNamesThem() throws {
        let sut = try makeSUT(config: ["builtApps": "First Second"])

        let result = try sut.runJSON(["--udid", udid])

        XCTAssertEqual(result.captured.status, 2, "which app is the example is not decided here")
        XCTAssertEqual(result.kind, "environment", "the build is not what the repository describes")
        XCTAssertTrue(result.captured.standardError.contains("First.app") && result.captured.standardError.contains("Second.app"),
            "the message names the apps it found: \(result.captured.standardError)")
        XCTAssertFalse(sut.simctlSummary().contains { $0.hasPrefix("simctl install") }, "nothing was installed")
    }

    func test_aBuildThatDoesNotCompile_isAFindingWithTheLogPathAndItsLastLines() throws {
        let sut = try makeSUT(config: ["xcodebuildStatus": "65"])

        let result = try sut.run(["--udid", udid])

        XCTAssertEqual(result.status, 1, "status 65 is a compile error or an unknown scheme: the example does not build")
        XCTAssertTrue(result.standardError.contains("build.log"), "the path of the log: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("error: the example does not build"),
            "the last lines of the log say why: \(result.standardError)")
        XCTAssertFalse(sut.simctlSummary().contains { $0.hasPrefix("simctl install") }, "nothing was installed")
    }

    func test_otherStatusesOfXcodebuild_areEnvironmentFailuresThatCarryTheNumber() throws {
        for status in ["66", "70", "74", "1"] {
            let sut = try makeSUT(config: ["xcodebuildStatus": status])

            let result = try sut.runJSON(["--udid", udid])

            XCTAssertEqual(result.captured.status, 2, "\(status): the machine or the packages, not the example")
            XCTAssertEqual(result.kind, "environment", "\(status): kind environment")
            XCTAssertTrue(result.captured.standardError.contains("status \(status)"), "\(status): the number is in the message")
        }
    }

    func test_aBuildThatFails_leavesNoFramesFolderBehind() throws {
        let failures = [("a compile error", ["xcodebuildStatus": "65"]),
            ("packages that do not resolve", ["xcodebuildStatus": "74"]),
            ("a build with no app", ["builtApps": ""])]
        for (name, config) in failures {
            let sut = try makeSUT(config: config)

            let result = try sut.run(["--udid", udid])

            XCTAssertNotEqual(result.status, 0, "\(name): the run did not launch: \(result.standardError)")
            let work = sut.rig.repository.appendingPathComponent(".build/devkit/launch-example").path
            let names = (try? FileManager.default.contentsOfDirectory(atPath: work)) ?? []
            let leftovers = names.filter { $0.hasPrefix("frames.") }
            XCTAssertEqual(leftovers, [], "\(name): the run made no frames, so it leaves no folder for them")
        }
    }

    // MARK: - Helpers

    struct SUT {
        let rig: LaunchExampleRig
        var app: URL { rig.app }
        var baseArguments: [String] { rig.baseArguments }
        func run(_ arguments: [String]) throws -> Captured { try rig.run(arguments) }
        func runJSON(_ arguments: [String]) throws -> (captured: Captured, kind: String?) {
            let captured = try rig.run(arguments, json: true)
            let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8))
            let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(captured.standardOutput)")
            return (captured, (object["error"] as? [String: Any])?["kind"] as? String)
        }
        func simctlSummary() -> [String] { rig.simctlSummary() }
        func xcodebuildCalls() -> [[String]] { rig.xcodebuildCalls() }
        func launchArguments() -> [[String]] { rig.launchArguments() }
        func read(_ name: String) -> String { rig.read(name) }
    }

    private func makeSUT(conf: String? = nil, config: [String: String] = [:]) throws -> SUT {
        SUT(rig: try LaunchExampleRig(testCase: self, conf: conf, config: config))
    }

    private func value(after option: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: option), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
