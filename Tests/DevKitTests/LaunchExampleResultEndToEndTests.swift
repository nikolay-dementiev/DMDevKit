import XCTest
import Foundation

final class LaunchExampleResultEndToEndTests: XCTestCase {
    private let udid = LaunchExampleRig.udid
    private let bundleId = LaunchExampleRig.bundleId

    func test_aLaunchWithAScreenshot_hasTheDocumentedResult() throws {
        let sut = try makeSUT(config: ["pid": "777"])
        try sut.rig.setFrames(["a"])
        let path = try sut.screenshotPath()

        let envelope = try sut.envelope(sut.rig.baseArguments + ["--screenshot", path, "--settle", "2:1", "--timeout", "8"])

        XCTAssertEqual(envelope["exit"] as? Int, 0, "launched")
        let result = try XCTUnwrap(envelope["result"] as? [String: Any], "the result is an object: \(envelope)")
        XCTAssertEqual(Set(result.keys), ["udid", "app", "bundleId", "built", "pid", "screenshot", "settledAfterMs",
            "terminated"],
            "exactly the documented keys, in camelCase")
        XCTAssertEqual(result["udid"] as? String, udid, "the simulator")
        XCTAssertEqual(result["bundleId"] as? String, bundleId, "the bundle id read from the app")
        XCTAssertEqual(result["pid"] as? Int, 777, "the pid that simctl printed")
        XCTAssertEqual(result["built"] as? Bool, false, "--app skipped the build")
        XCTAssertEqual(result["terminated"] as? Bool, false, "--terminate was not given")
        XCTAssertEqual(result["app"] as? String, EndToEndFixture.realPath(sut.rig.app),
            "the app that was installed, as an absolute path")
        XCTAssertEqual(result["screenshot"] as? String, EndToEndFixture.realPath(URL(fileURLWithPath: path)),
            "the picture, as an absolute path")
        XCTAssertGreaterThanOrEqual(result["settledAfterMs"] as? Int ?? -1, 1000,
            "the milliseconds from the launch to the settled frame")
    }

    func test_aLaunchWithoutAScreenshot_hasNullWhereNothingWasMeasured() throws {
        let sut = try makeSUT()

        let envelope = try sut.envelope(sut.rig.baseArguments)

        let result = try XCTUnwrap(envelope["result"] as? [String: Any], "the result is an object: \(envelope)")
        XCTAssertTrue(result["screenshot"] is NSNull, "no picture: null, not an empty string")
        XCTAssertTrue(result["settledAfterMs"] is NSNull, "no settling: null")
    }

    func test_aBuiltExampleThatIsTerminated_saysSo() throws {
        let sut = try makeSUT()

        let envelope = try sut.envelope(["--udid", udid, "--terminate"])

        let result = try XCTUnwrap(envelope["result"] as? [String: Any], "the result is an object: \(envelope)")
        XCTAssertEqual(result["built"] as? Bool, true, "the example was built")
        XCTAssertEqual(result["terminated"] as? Bool, true, "the example was ended by simctl terminate, which succeeded")
        XCTAssertTrue((result["app"] as? String)?.hasSuffix("/Example.app") == true,
            "the built app: \(String(describing: result["app"]))")
    }

    func test_aTerminateThatFailed_isNotReportedAsDone_andIsTriedOnce() throws {
        let sut = try makeSUT(config: ["terminateStatus": "4"])

        let captured = try sut.rig.run(sut.rig.baseArguments + ["--terminate"], json: true)

        let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8)) as? [String: Any]
        let result = try XCTUnwrap(document?["result"] as? [String: Any],
            "the result is an object: \(captured.standardOutput)")
        XCTAssertEqual(captured.status, 0,
            "the example was launched, and the failure of the cleanup is a warning: \(captured.standardError)")
        XCTAssertEqual(result["terminated"] as? Bool, false, "nothing was ended, so the result must not say so")
        XCTAssertTrue(captured.standardError.contains("could not terminate"),
            "the warning is still printed: \(captured.standardError)")
        XCTAssertEqual(sut.rig.read("events.log").split(separator: "\n").count, 1,
            "one terminate call per run, not a second one in cleanup")
    }

    func test_aFindingUnderJSON_isStillOneValidEnvelope() throws {
        let sut = try makeSUT(config: ["xcodebuildStatus": "65"])

        let envelope = try sut.envelope(["--udid", udid])

        XCTAssertEqual(envelope["exit"] as? Int, 1, "the example does not build")
        XCTAssertTrue(envelope["result"] is NSNull, "nothing was launched, so there is no result")
    }

    // MARK: - Helpers

    struct SUT {
        let rig: LaunchExampleRig

        func screenshotPath() throws -> String {
            let folder = rig.fixture.directory.appendingPathComponent("pictures", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appendingPathComponent("shot.png").path
        }

        func envelope(_ arguments: [String]) throws -> [String: Any] {
            let captured = try rig.run(arguments, json: true)
            let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8))
            return try XCTUnwrap(document as? [String: Any], "one envelope: \(captured.standardOutput)")
        }
    }

    private func makeSUT(config: [String: String] = [:]) throws -> SUT {
        SUT(rig: try LaunchExampleRig(testCase: self, config: config))
    }
}
