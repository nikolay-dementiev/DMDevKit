import XCTest
import Foundation

final class LaunchExampleCleanupEndToEndTests: XCTestCase {
    private let bundleId = LaunchExampleRig.bundleId

    // MARK: - The status bar

    private struct Scenario {
        let name: String
        let config: [String: String]
        let frames: [String]

        init(_ name: String, _ config: [String: String], _ frames: [String]) {
            self.name = name
            self.config = config
            self.frames = frames
        }
    }

    func test_theStatusBarOverride_isClearedWhenTheRunEnds_onEveryPath() throws {
        let cases: [Scenario] = [
            Scenario("a screen that settled", [:], ["a"]),
            Scenario("a screen that never settles (a finding)", [:], (0 ..< 600).map { $0 % 2 == 0 ? "a" : "b" }),
            Scenario("an app that is not running (a finding)", ["aliveListings": "0"], ["a"]),
            Scenario("an override call that failed", ["overrideStatus": "1"], ["a"]),
            Scenario("a screenshot that failed", ["screenshotStatus": "60"], ["a"])
        ]
        for scenario in cases {
            let (name, config, frames) = (scenario.name, scenario.config, scenario.frames)
            let sut = try makeSUT(config: config)
            try sut.rig.setFrames(frames)

            _ = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", try sut.screenshotPath(), "--settle", "3:0", "--timeout",
                "1"])

            XCTAssertFalse(sut.rig.exists("override-set"), "\(name): the override does not outlive the run")
            XCTAssertTrue(sut.rig.read("events.log").contains("clear"), "\(name): the run cleared it")
        }
    }

    func test_aSignalWhileTheOverrideCallRuns_stillClearsTheOverride_andEndsWithTheStatusOfTheSignal() throws {
        for (name, signal, status) in [("HUP", SIGHUP, Int32(129)), ("INT", SIGINT, Int32(130)), ("TERM", SIGTERM, Int32(143))] {
            let sut = try makeSUT(config: ["blockIn": "override", "blockSeconds": "2"])
            try sut.rig.setFrames(["a"])

            let ended = try sut.runSignalled(sut.rig.baseArguments + ["--screenshot", try sut.screenshotPath()], signal: signal,
                waitingFor: "blocked-override")

            XCTAssertEqual(ended, status, "\(name): 128 plus the number of the signal")
            XCTAssertTrue(sut.rig.read("events.log").contains("clear"),
                "\(name): the flag was set before the call, so the signal that came during it cleaned up")
            XCTAssertFalse(sut.rig.exists("override-set"), "\(name): nothing is left set on the simulator")
        }
    }

    func test_withoutAScreenshotOrAnAppearance_nothingIsSet_andNothingIsCleared() throws {
        let sut = try makeSUT()

        let result = try sut.rig.run(sut.rig.baseArguments)

        XCTAssertEqual(result.status, 0, "launched: \(result.standardError)")
        XCTAssertEqual(sut.rig.read("events.log"), "", "no override, no appearance, no clear, no terminate")
    }

    // MARK: - The appearance

    func test_theAppearance_isRestoredToWhatItWasBeforeTheRun_notToLight() throws {
        let sut = try makeSUT()
        try "dark\n".write(to: sut.rig.state.appendingPathComponent("appearance"), atomically: true, encoding: .utf8)

        let result = try sut.rig.run(sut.rig.baseArguments + ["--appearance", "light"])

        XCTAssertEqual(result.status, 0, "launched: \(result.standardError)")
        XCTAssertEqual(sut.rig.read("events.log").split(separator: "\n").map(String.init), ["ui appearance light",
            "ui appearance dark"],
            "set for the run, put back at its end")
        XCTAssertEqual(sut.rig.read("appearance"), "dark\n", "the simulator is as the run found it")
    }

    func test_aSignalWhileTheAppearanceCallRuns_stillRestoresIt() throws {
        let sut = try makeSUT(config: ["blockIn": "appearance", "blockSeconds": "2"])
        try "dark\n".write(to: sut.rig.state.appendingPathComponent("appearance"), atomically: true, encoding: .utf8)

        let ended = try sut.runSignalled(sut.rig.baseArguments + ["--appearance", "light"], signal: SIGTERM,
            waitingFor: "blocked-appearance")

        XCTAssertEqual(ended, 143, "128 plus TERM")
        XCTAssertEqual(sut.rig.read("events.log").split(separator: "\n").last.map(String.init), "ui appearance dark",
            "the flag was set before the call, so the appearance was put back")
    }

    func test_withAScreenshotAndNoAppearance_theAppearanceIsNotTouched() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])

        _ = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", try sut.screenshotPath(), "--settle", "2:0", "--timeout",
            "5"])

        XCTAssertFalse(sut.rig.read("events.log").contains("ui appearance"), "what the run did not set it does not restore")
    }

    // MARK: - --terminate

    func test_terminate_endsOnlyTheExample_afterASuccessfulRun() throws {
        let sut = try makeSUT()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--terminate"])

        XCTAssertEqual(result.status, 0, "launched and ended: \(result.standardError)")
        XCTAssertEqual(sut.rig.read("events.log").split(separator: "\n").map(String.init), ["terminate \(bundleId)"],
            "the example, and nothing else")
        XCTAssertTrue(result.standardOutput.hasPrefix("launched \(bundleId)"), "the line still says what was launched")
    }

    func test_withoutTerminate_theExampleKeepsRunning() throws {
        let sut = try makeSUT()

        _ = try sut.rig.run(sut.rig.baseArguments)

        XCTAssertFalse(sut.rig.read("events.log").contains("terminate"), "no terminate")
        XCTAssertTrue(sut.rig.read("running").contains(bundleId), "the app runs on")
    }

    func test_terminate_alsoEndsTheExampleOnAFindingAfterTheLaunch() throws {
        let sut = try makeSUT(config: ["aliveListings": "0"])

        let result = try sut.rig.run(sut.rig.baseArguments + ["--terminate"])

        XCTAssertEqual(result.status, 1, "the app is not running: a finding")
        XCTAssertTrue(sut.rig.read("events.log").contains("terminate \(bundleId)"), "nothing of the run is left running")
    }

    func test_terminate_isNotCalledWhenTheExampleWasNeverLaunched() throws {
        let sut = try makeSUT(config: ["installStatus": "42"])

        let result = try sut.rig.run(sut.rig.baseArguments + ["--terminate"])

        XCTAssertEqual(result.status, 2, "the install failed")
        XCTAssertFalse(sut.rig.read("events.log").contains("terminate"), "there is nothing to end")
    }

    // MARK: - Helpers

    struct SUT {
        let rig: LaunchExampleRig

        func screenshotPath() throws -> String {
            let folder = rig.fixture.directory.appendingPathComponent("pictures", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appendingPathComponent("shot.png").path
        }

        /// Runs the script, waits until a shim says that it is inside the call that blocks, sends the signal
        /// and returns the status.
        func runSignalled(_ arguments: [String], signal: Int32, waitingFor marker: String) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [rig.script.path] + arguments
            process.currentDirectoryURL = rig.repository
            process.environment = rig.environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            let deadline = Date().addingTimeInterval(20)
            while !rig.exists(marker), Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            kill(process.processIdentifier, signal)
            process.waitUntilExit()
            return process.terminationStatus
        }
    }

    private func makeSUT(config: [String: String] = [:]) throws -> SUT {
        SUT(rig: try LaunchExampleRig(testCase: self, config: config))
    }
}
