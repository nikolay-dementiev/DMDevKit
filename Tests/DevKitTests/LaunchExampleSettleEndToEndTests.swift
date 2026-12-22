import XCTest
import Foundation

final class LaunchExampleSettleEndToEndTests: XCTestCase {
    private let udid = LaunchExampleRig.udid
    private let bundleId = LaunchExampleRig.bundleId

    // MARK: - Liveness

    func test_anAppThatIsNotListedAfterTheLaunch_isAFindingEvenWithoutAScreenshot() throws {
        let sut = try makeSUT(config: ["aliveListings": "0"])

        let result = try sut.rig.run(sut.rig.baseArguments)

        XCTAssertEqual(result.status, 1,
            "simctl launch said 0 and printed a pid, but the app is not running: the example is wrong")
        XCTAssertTrue(result.standardError.contains("not running"), "the line says what is wrong: \(result.standardError)")
        XCTAssertFalse(result.standardOutput.contains("launched"),
            "an app that died is not reported as launched: \(result.standardOutput)")
    }

    func test_anotherAppWhoseIdStartsLikeTheExample_andAnotherPid_doNotCountAsTheExampleRunning() throws {
        for (name, config) in [("only the decoy with the id of the example plus a digit", ["aliveListings": "0"]),
                               ("the decoy under the very pid of the example", ["aliveListings": "0", "pid": "4343"]),
                               ("the id of the example under another pid", ["listedPid": "9999"])] {
            let sut = try makeSUT(config: config)

            let result = try sut.rig.run(sut.rig.baseArguments)

            XCTAssertEqual(result.status, 1, "\(name): the example is not running")
        }
    }

    func test_theLastLivenessCheck_comesAfterTheLastFrame() throws {
        let sut = try makeSUT(config: ["aliveListings": "2"])
        try sut.rig.setFrames(["a", "a", "a"])
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "5"])

        XCTAssertEqual(result.status, 1,
            "the app was gone after the third frame, and a crash comes after the first frame: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "a picture of a crashed app is not kept as the result")
    }

    // MARK: - Settling

    func test_aScreenThatStandsStill_isSavedAsTheScreenshot_andItsPathIsPrinted() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a", "b", "b", "b"])
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "5"])

        XCTAssertEqual(result.status, 0, "settled: \(result.standardError)")
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "frame:b\n",
            "the picture is the frame that stood still")
        XCTAssertEqual(result.standardOutput,
            "launched \(bundleId) (pid 4242) on \(udid)\n\(EndToEndFixture.realPath(URL(fileURLWithPath: path)))\n",
            "one line for the launch and one for the picture")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".unsettled.png"), "nothing unsettled was left")
    }

    func test_aFrameThatDiffers_startsTheCountAgain() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a", "a", "x", "a", "a", "a"])
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "5"])

        XCTAssertEqual(result.status, 0, "settled after the stray frame: \(result.standardError)")
        XCTAssertEqual(sut.rig.read("frames-taken").split(separator: "\n").count, 6,
            "three equal frames in a row came only at the end: the two before the stray frame do not count")
    }

    func test_fiveFramesAreFiveFrames() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "5:0", "--timeout", "5"])

        XCTAssertEqual(result.status, 0, "settled: \(result.standardError)")
        XCTAssertEqual(sut.rig.read("frames-taken").split(separator: "\n").count, 5, "exactly the frames that were asked for")
    }

    func test_theSecondsAreMeasuredFromTheFirstFrameToTheLast() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])
        let path = try sut.screenshotPath()
        let start = Date()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "2:2", "--timeout", "10"])

        XCTAssertEqual(result.status, 0, "settled: \(result.standardError)")
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 2.0,
            "two seconds of a screen that did not change, however many frames came")
    }

    func test_aScreenThatKeepsChanging_isAFindingAndTheLastFrameIsKeptAsUnsettled() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames((0 ..< 600).map { $0 % 2 == 0 ? "a" : "b" })
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "1"])

        XCTAssertEqual(result.status, 1, "the screen never stood still: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "no picture is passed off as a result")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path + ".unsettled.png"), "the last frame is kept to look at")
        XCTAssertTrue(result.standardError.contains("unsettled.png"), "the line names it: \(result.standardError)")
    }

    func test_theHomeScreen_neverCountsAsSettled() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["home"])
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "1"])

        XCTAssertEqual(result.status, 1,
            "a screen that is the home screen is the app that has not started: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "the home screen is not a screenshot of the example")
    }

    func test_anUnsettledPictureOfAnEarlierRun_isRemovedWhenTheRunStarts() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])
        let path = try sut.screenshotPath()
        try "old".write(toFile: path + ".unsettled.png", atomically: true, encoding: .utf8)

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "5"])

        XCTAssertEqual(result.status, 0, "settled: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".unsettled.png"),
            "a picture that is not of this run would mislead")
    }

    func test_aRelativePath_isTakenFromTheRepositoryRoot_evenWhenDevkitStartsInAFolderOfIt() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])
        let root = sut.rig.repository
        let inner = root.appendingPathComponent("inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("shots"), withIntermediateDirectories: true)

        let result = try sut.rig.run(["--udid", LaunchExampleRig.udid, "--app", sut.rig.app.path, "--screenshot", "shots/two.png",
            "--settle", "2:0", "--timeout", "5"], in: inner)

        XCTAssertEqual(result.status, 0, "the folder shots is in the root, not in inner: \(result.standardError)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("shots/two.png").path),
            "the picture is in the root of the repository")
    }

    func test_aRelativeScreenshotStartsAtTheRepositoryRoot_andTheResultIsAnAbsolutePath() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])
        try FileManager.default.createDirectory(at: sut.rig.repository.appendingPathComponent("shots"),
            withIntermediateDirectories: true)

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", "shots/one.png", "--settle", "3:0", "--timeout",
            "5"])

        XCTAssertEqual(result.status, 0, "settled: \(result.standardError)")
        let expected = EndToEndFixture.realPath(sut.rig.repository) + "/shots/one.png"
        XCTAssertTrue(result.standardOutput.hasSuffix(expected + "\n"),
            "the path of the picture is absolute: \(result.standardOutput)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expected),
            "the picture is in the folder next to the repository root")
    }

    func test_aScreenshotThatSimctlCannotTake_isAnEnvironmentFailure() throws {
        let sut = try makeSUT(config: ["screenshotStatus": "60"])
        let path = try sut.screenshotPath()

        let result = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "3:0", "--timeout", "5"],
            json: true)

        XCTAssertEqual(result.status, 2, "simctl refused the call, which says nothing about the example")
    }

    // MARK: - Order and what is set

    func test_withAScreenshot_theHomeScreenIsShownAndTheStatusBarSetBeforeTheExampleIsLaunched() throws {
        let sut = try makeSUT()
        try sut.rig.setFrames(["a"])
        let path = try sut.screenshotPath()

        _ = try sut.rig.run(sut.rig.baseArguments + ["--screenshot", path, "--settle", "2:0", "--timeout", "5"])

        let steps = sut.rig.simctlSummary().filter { !$0.hasPrefix("simctl spawn") && !$0.hasPrefix("simctl list") }
        let springboard = try XCTUnwrap(steps.firstIndex { $0 == "simctl launch <udid> com.apple.springboard" },
            "the home screen was launched")
        let override = try XCTUnwrap(steps.firstIndex { $0.hasPrefix("simctl status_bar <udid> override") },
            "the status bar was set")
        XCTAssertEqual(steps[override],
            "simctl status_bar <udid> override --time 9:41 --batteryState charged --batteryLevel 100 " +
                "--cellularBars 4 --wifiBars 3",
            "the values that make two runs look the same")
        let homeFrame = try XCTUnwrap(steps.firstIndex { $0.hasPrefix("simctl io <udid> screenshot") },
            "a frame of the home screen was taken")
        let launch = try XCTUnwrap(steps.firstIndex { $0 == "simctl launch <udid> \(bundleId)" }, "the example was launched")
        XCTAssertTrue(springboard < override && override < homeFrame && homeFrame < launch,
            "home screen, then the status bar, then a frame of the home screen, and only then the example: \(steps)")
    }

    func test_withoutAScreenshot_nothingOfTheSimulatorIsSet_andNoFrameIsTaken() throws {
        let sut = try makeSUT()

        let result = try sut.rig.run(sut.rig.baseArguments)

        XCTAssertEqual(result.status, 0, "launched: \(result.standardError)")
        let summary = sut.rig.simctlSummary()
        XCTAssertFalse(summary.contains { $0.hasPrefix("simctl status_bar") }, "no override: \(summary)")
        XCTAssertFalse(summary.contains { $0.hasPrefix("simctl io") }, "no frame: \(summary)")
        XCTAssertFalse(summary.contains { $0.contains("com.apple.springboard") }, "no home screen: \(summary)")
    }

    // MARK: - Helpers

    struct SUT {
        let rig: LaunchExampleRig

        func screenshotPath() throws -> String {
            let folder = rig.fixture.directory.appendingPathComponent("pictures", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appendingPathComponent("shot.png").path
        }
    }

    private func makeSUT(config: [String: String] = [:]) throws -> SUT {
        SUT(rig: try LaunchExampleRig(testCase: self, config: config))
    }
}
