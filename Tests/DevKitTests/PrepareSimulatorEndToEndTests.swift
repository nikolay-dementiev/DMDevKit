import XCTest
import Foundation

final class PrepareSimulatorEndToEndTests: XCTestCase {
    private let udid = "A1B2C3D4-0000-1111-2222-333344445555"

    func test_script_isTheLibraryCopyExceptForItsHeader() throws {
        let script = EndToEndFixture.resourceFolder(for: Self.self).appendingPathComponent("Scripts/prepare-simulator.sh")

        XCTAssertEqual(
            try EndToEndFixture.gitBlobHash(of: script),
            "cc652cdad3c6e03040e7f9eba34b568b2e17e2f1",
            "the blob of the library copy (41c44a0032dc7adc6c674c4089549f9b2a2cfbd6 in DMAction, DMVariableBlurView and "
                + "DMUnLoader) with the usage lines of its header naming devkit instead of the path of the copy, "
                + "an Example label above its two example lines, the status 70 of xcodebuild named in the header, "
                + "the udid written as the result under devkit --json, the wait for the runtime that a test can shorten, "
                + "the status 2 of the environment failures where the library copy ends 1, "
                + "and the forms --start and --wait, which the library copy does not have"
        )
    }

    func test_throughDevkit_printsTheSameAsTheScriptRunDirectly() throws {
        let sut = try makeSUT()
        let arguments = ["iPhone 15", "17.5"]

        let direct = try sut.fixture.capture("/bin/bash", [sut.script.path] + arguments, in: sut.repository,
            environment: sut.environment)
        let throughDevkit = try sut.fixture.capture(sut.devkit.path, ["prepare-simulator"] + arguments, in: sut.repository,
            environment: sut.environment)

        XCTAssertEqual(direct.status, 0, "the shimmed simulator list has the device")
        XCTAssertEqual(direct.standardOutput, udid + "\n", "standard output is the udid line and nothing else")
        XCTAssertEqual(throughDevkit, direct, "status, standard output and standard error are the same through devkit")
    }

    func test_json_theResultIsTheUdid() throws {
        let sut = try makeSUT()

        let result = try sut.fixture.capture(sut.devkit.path, ["--json", "prepare-simulator", "iPhone 15", "17.5"],
            in: sut.repository, environment: sut.environment)

        XCTAssertEqual(result.status, 0, "the shimmed simulator list has the device: \(result.standardError)")
        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(result.standardOutput)")
        XCTAssertEqual(object["result"] as? [String: String], ["udid": udid], "the result holds the udid and nothing else")
        XCTAssertEqual(object["text"] as? String, udid + "\n", "the text is still the udid line")
    }

    func test_throughDevkit_missingArgumentsGiveTheScriptsUsageError() throws {
        let sut = try makeSUT()

        let direct = try sut.fixture.capture("/bin/bash", [sut.script.path], in: sut.repository, environment: sut.environment)
        let throughDevkit = try sut.fixture.capture(sut.devkit.path, ["prepare-simulator"], in: sut.repository,
            environment: sut.environment)

        XCTAssertEqual(direct.status, 2, "the script's own usage status")
        XCTAssertEqual(throughDevkit, direct, "devkit adds nothing to the usage error")
    }

    func test_json_unknownDeviceType_isStatusTwoOfKindEnvironmentWithEmptyStandardOutput() throws {
        let sut = try makeSUT()

        let result = try failure(of: sut, ["iPhone 99", "17.5"])

        XCTAssertEqual(result.captured.status, 2, "no device type of that name is a failure, not a finding")
        XCTAssertEqual(result.kind, "environment", "the image lacks what the job asked for")
        XCTAssertEqual(result.captured.standardOutput.contains("\"udid\""), false, "no udid in the envelope")
    }

    func test_json_aRuntimeThatDoesNotSupportTheDeviceType_isStatusTwoOfKindEnvironment() throws {
        let sut = try makeSUT(supportedDeviceTypes: "")

        let result = try failure(of: sut, ["iPhone 15", "17.5"])

        XCTAssertEqual(result.captured.status, 2, "an unsupported runtime is a failure")
        XCTAssertEqual(result.kind, "environment", "kind environment")
    }

    func test_json_noRuntimeAfterTheWait_isStatusTwoOfKindEnvironment() throws {
        let sut = try makeSUT()

        let result = try failure(of: sut, ["iPhone 15", "99.9"], extra: ["PREPARE_SIMULATOR_WAIT_SECONDS": "0"])

        XCTAssertEqual(result.captured.status, 2, "no runtime after the wait is a failure")
        XCTAssertEqual(result.kind, "environment", "kind environment")
    }

    func test_json_aDeviceThatCannotBeCreated_isStatusTwoOfKindEnvironment() throws {
        let sut = try makeSUT(devices: "", createStatus: 1)

        let result = try failure(of: sut, ["iPhone 15", "17.5"])

        XCTAssertEqual(result.captured.status, 2, "a failed step is a failure")
        XCTAssertEqual(result.kind, "environment", "kind environment")
    }

    func test_json_aDeviceThatDoesNotBoot_isStatusTwoOfKindEnvironment() throws {
        let sut = try makeSUT(bootStatus: 1)

        let result = try failure(of: sut, ["iPhone 15", "17.5"])

        XCTAssertEqual(result.captured.status, 2, "a failed boot is a failure")
        XCTAssertEqual(result.kind, "environment", "kind environment")
    }

    func test_json_failuresAreStatusTwoWhateverTheListingsForTheLogDo() throws {
        let sut = try makeSUT(listingStatus: 1)

        let unknown = try failure(of: sut, ["iPhone 99", "17.5"])
        let unsupported = try failure(of: try makeSUT(supportedDeviceTypes: "", listingStatus: 1), ["iPhone 15", "17.5"])
        let noRuntime = try failure(of: sut, ["iPhone 15", "99.9"], extra: ["PREPARE_SIMULATOR_WAIT_SECONDS": "0"])

        let cases = [("unknown device type", unknown), ("unsupported runtime", unsupported), ("no runtime", noRuntime)]
        for (name, result) in cases {
            XCTAssertEqual(result.captured.status, 2, "\(name): a listing that fails is only a log, the failure is 2")
            XCTAssertEqual(result.kind, "environment", "\(name): kind environment")
        }
    }

    func test_aWaitThatIsNotAWholeNumber_isUsageBeforeAnyCallOfSimctl() throws {
        for value in ["abc", "1.5", "-3", " 7", "10s"] {
            let sut = try makeSUT()

            let result = try failure(of: sut, ["iPhone 15", "17.5"], extra: ["PREPARE_SIMULATOR_WAIT_SECONDS": value])

            XCTAssertEqual(result.captured.status, 2, "'\(value)' is not a number of seconds")
            XCTAssertEqual(result.kind, "usage", "'\(value)' is a mistake of the caller")
            XCTAssertTrue(result.captured.standardError.contains("PREPARE_SIMULATOR_WAIT_SECONDS"),
                "'\(value)': the variable is named: \(result.captured.standardError)")
            let log = sut.fixture.directory.appendingPathComponent("xcrun.log")
            XCTAssertFalse(FileManager.default.fileExists(atPath: log.path), "'\(value)': simctl was not called")
        }
    }

    func test_withoutJson_theFailuresAreStatusTwoToo() throws {
        let sut = try makeSUT(bootStatus: 1)

        let direct = try sut.fixture.capture("/bin/bash", [sut.script.path, "iPhone 15", "17.5"], in: sut.repository,
            environment: sut.environment)

        XCTAssertEqual(direct.status, 2, "the script ends 2 on its own too")
        XCTAssertEqual(direct.standardOutput, "", "no udid line on failure")
    }

    private func failure(
        of sut: SUT, _ arguments: [String], extra: [String: String] = [:]
    ) throws -> (captured: Captured, kind: String?) {
        let captured = try sut.fixture.capture(sut.devkit.path, ["--json", "prepare-simulator"] + arguments, in: sut.repository,
            environment: sut.environment.merging(extra) { $1 })
        let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(captured.standardOutput)")
        return (captured, (object["error"] as? [String: Any])?["kind"] as? String)
    }

    // MARK: - Helpers

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        let script: URL
        let environment: [String: String]
    }

    private func makeSUT(
        supportedDeviceTypes: String = "{\"identifier\":\"com.apple.CoreSimulator.SimDeviceType.iPhone-15\"}",
        devices: String? = nil, createStatus: Int = 0, bootStatus: Int = 0, listingStatus: Int = 0
    ) throws -> SUT {
        let devices = devices
            ?? "{\"name\":\"iPhone 15\",\"udid\":\"\(udid)\",\"isAvailable\":true}"
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        // Imitates `xcrun simctl` as Xcode prints it: `simctl list -j` has the keys devicetypes, runtimes and devices,
        // and `simctl bootstatus <udid> -b` prints progress and exits 0 once the device is booted.
        try fixture.writeShim(named: "xcrun", body: """
        echo "$*" >> '\(fixture.directory.appendingPathComponent("xcrun.log").path)'
        if [ "$1 $2" = "simctl list" ] && [ "$3" = "-j" ]; then
        cat <<'JSON'
        {"devicetypes":[{"name":"iPhone 15","identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-15"}],
         "runtimes":[{"isAvailable":true,"version":"17.5","identifier":"com.apple.CoreSimulator.SimRuntime.iOS-17-5",
           "supportedDeviceTypes":[\(supportedDeviceTypes)]}],
         "devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-5":[\(devices)]}}
        JSON
        exit 0
        fi
        if [ "$1 $2" = "simctl list" ]; then echo "== listing for $3 =="; exit \(listingStatus); fi
        if [ "$1 $2" = "simctl create" ]; then echo "\(udid)"; exit \(createStatus); fi
        if [ "$1 $2" = "simctl bootstatus" ]; then echo "Device already booted." ; exit \(bootStatus); fi
        echo "unexpected xcrun call: $*" >&2; exit 64
        """)
        return SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            script: EndToEndFixture.resourceFolder(for: Self.self).appendingPathComponent("Scripts/prepare-simulator.sh"),
            environment: fixture.shimmedEnvironment()
        )
    }
}
