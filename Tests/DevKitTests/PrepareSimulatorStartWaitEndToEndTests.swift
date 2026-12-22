import XCTest
import Foundation

/// `devkit prepare-simulator --start <dir> ...` and `--wait <dir>`: the simulator is prepared by a process that outlives the step
/// that started it, so that a job can run its first steps while the simulator boots and ask for the udid when it needs it.
/// The boot of the shimmed simulator waits for a gate file, so a test decides when it ends.
final class PrepareSimulatorStartWaitEndToEndTests: XCTestCase {
    private let udid = "A1B2C3D4-0000-1111-2222-333344445555"

    // MARK: - --start

    func test_start_returnsAtOnce_whileTheBootIsStillRunning() throws {
        let sut = try makeSUT(gated: true)

        let result = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])

        XCTAssertEqual(result.status, 0, "the start is accepted: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "", "the udid is not known yet, so nothing is printed")
        XCTAssertTrue(sut.exists("started"), "the folder says that a start was made")
        XCTAssertTrue(sut.exists("pid"), "the folder names the process that prepares the simulator")
        XCTAssertFalse(sut.exists("status"), "the boot is still running, so there is no status")
    }

    func test_start_theProcessHoldsNoDescriptorOfTheStepThatStartedIt() throws {
        let sut = try makeSUT(gated: true)
        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])
        let pid = try String(contentsOf: sut.state.appendingPathComponent("pid"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let open = try sut.fixture.capture("/usr/sbin/lsof", ["-p", pid], in: sut.repository, environment: sut.environment)

        XCTAssertEqual(open.status, 0, "the process is still running: \(open.standardError)")
        let folder = sut.fixture.directory.lastPathComponent
        XCTAssertFalse(open.standardOutput.contains("\(folder)/out-"),
            "a descriptor of the output of the step would keep the step open until the boot ended: \(open.standardOutput)")
        XCTAssertFalse(open.standardOutput.contains("\(folder)/err-"),
            "nor may a descriptor of the error output: \(open.standardOutput)")
    }

    func test_start_clearsTheFilesOfAnEarlierStart() throws {
        let sut = try makeSUT(gated: true)
        try FileManager.default.createDirectory(at: sut.state, withIntermediateDirectories: true)
        for (name, text) in [("status", "0\n"), ("udid", "STALE\n"), ("log", "old log\n"), ("pid", "1\n")] {
            try text.write(to: sut.state.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])
        let wait = try sut.run(["--wait", sut.state.path, "--timeout", "1"])

        XCTAssertEqual(wait.status, 2, "the status of the earlier start is gone, so the wait times out: \(wait.standardError)")
        XCTAssertEqual(wait.standardOutput, "", "the stale udid is not printed")
    }

    func test_start_withTooFewArguments_isAUsageError() throws {
        let sut = try makeSUT(gated: false)

        for arguments in [["--start"], ["--start", sut.state.path], ["--start", sut.state.path, "iPhone 15"]] {
            let result = try sut.run(arguments)

            XCTAssertEqual(result.status, 2, "'\(arguments.joined(separator: " "))' is a mistake of the caller")
            XCTAssertTrue(result.standardError.contains("usage:"), "the usage is printed: \(result.standardError)")
        }
        XCTAssertFalse(sut.exists("started"), "a refused start leaves no folder behind")
    }

    // MARK: - --wait

    func test_wait_printsTheUdid_andShowsTheLogOnStandardError() throws {
        let sut = try makeSUT(gated: true)
        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])
        sut.openGate()

        let result = try sut.run(["--wait", sut.state.path])

        XCTAssertEqual(result.status, 0, "the simulator is booted: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, udid + "\n", "standard output is the udid and nothing else")
        XCTAssertTrue(result.standardError.contains("prepare-simulator: using iOS 17.5"),
            "the progress of the start is shown: \(result.standardError)")
    }

    func test_wait_json_theResultIsTheUdid() throws {
        let sut = try makeSUT(gated: true)
        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])
        sut.openGate()

        let result = try sut.run(["--json", "--wait", sut.state.path])

        XCTAssertEqual(result.status, 0, "the simulator is booted: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("\"result\":{\"udid\": \"\(udid)\"}"),
            "the result holds the udid: \(result.standardOutput)")
    }

    func test_wait_afterAStartThatFailed_isStatusTwoWithTheLogAndNoUdid() throws {
        let sut = try makeSUT(gated: true, bootStatus: 1)
        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])
        sut.openGate()

        let result = try sut.run(["--wait", sut.state.path])

        XCTAssertEqual(result.status, 2, "a failed boot is a failure of the environment: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "", "no udid on failure")
        XCTAssertTrue(result.standardError.contains("did not finish booting"),
            "the reason of the start is shown: \(result.standardError)")
    }

    func test_wait_withoutAStart_isAUsageError() throws {
        let sut = try makeSUT(gated: false)

        let missing = try sut.run(["--wait", sut.state.path])
        try FileManager.default.createDirectory(at: sut.state, withIntermediateDirectories: true)
        let empty = try sut.run(["--wait", sut.state.path])

        XCTAssertEqual(missing.status, 2, "no folder, no start: \(missing.standardError)")
        XCTAssertEqual(empty.status, 2, "a folder without the mark of a start: \(empty.standardError)")
        XCTAssertTrue(empty.standardError.contains("--start"), "the message names the missing start: \(empty.standardError)")
    }

    func test_wait_whenTheBootTakesLongerThanTheTimeout_isStatusTwoAndSaysSo() throws {
        let sut = try makeSUT(gated: true)
        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])

        let result = try sut.run(["--wait", sut.state.path, "--timeout", "1"])

        XCTAssertEqual(result.status, 2, "a boot that has not ended is not a pass: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("no answer after 1 seconds"),
            "the timeout is named: \(result.standardError)")
    }

    func test_wait_whenTheProcessIsGoneAndLeftNoStatus_isStatusTwoAtOnce() throws {
        let sut = try makeSUT(gated: false)
        try sut.writeState(started: true, pid: try sut.finishedProcessID(), status: nil)

        let result = try sut.run(["--wait", sut.state.path, "--timeout", "30"])

        XCTAssertEqual(result.status, 2, "a start that died is not waited for: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("ended without a status"), "the reason is named: \(result.standardError)")
    }

    func test_wait_whenTheProcessEndsRightAfterWritingItsStatus_theStatusIsStillRead() throws {
        let sut = try makeSUT(gated: false)
        // The pid is made up: the shimmed ps below is what says it is gone.
        try sut.writeState(started: true, pid: "424242", status: nil)
        try "\(udid)\n".write(to: sut.state.appendingPathComponent("udid"), atomically: true, encoding: .utf8)
        try "prepare-simulator: using iOS 17.5\n".write(to: sut.state.appendingPathComponent("log"), atomically: true,
            encoding: .utf8)
        // The process lists as gone, and its status lands between the first look at the folder and that answer.
        try sut.fixture.writeShim(named: "ps", body: "echo 0 > '\(sut.state.path)/status'\nexit 1\n")

        let result = try sut.run(["--wait", sut.state.path, "--timeout", "30"])

        XCTAssertEqual(result.status, 0, "a written status is not answered with 'ended without a status':\(result.standardError)")
        XCTAssertEqual(result.standardOutput, udid + "\n", "the udid of that start")
    }

    func test_start_runDirectlyWithoutDevkit_isStatusTwoThatSaysHowToRunIt() throws {
        let sut = try makeSUT(gated: false)
        let script = EndToEndFixture.resourceFolder(for: Self.self).appendingPathComponent("Scripts/prepare-simulator.sh")

        let result = try sut.fixture.capture("/bin/bash", [script.path, "--start", sut.state.path, "iPhone 15", "17.5"],
            in: sut.repository, environment: sut.environment)

        XCTAssertEqual(result.status, 2, "the process is started from the resource folder of devkit: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("devkit prepare-simulator --start"),
            "the way is named: \(result.standardError)")
        XCTAssertFalse(sut.exists("started"), "nothing was started")
    }

    func test_start_whileAnEarlierStartOfTheFolderStillRuns_isStatusTwo() throws {
        let sut = try makeSUT(gated: true)
        _ = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])

        let second = try sut.run(["--start", sut.state.path, "iPhone 15", "17.5"])

        XCTAssertEqual(second.status, 2, "two processes would write one folder: \(second.standardError)")
        XCTAssertTrue(second.standardError.contains("still running"), "the reason is named: \(second.standardError)")
    }

    func test_wait_whenTheStatusIsZeroButThereIsNoUdid_isStatusTwoWithAMessage() throws {
        let sut = try makeSUT(gated: false)
        try sut.writeState(started: true, pid: try sut.finishedProcessID(), status: "0")

        let result = try sut.run(["--wait", sut.state.path])

        XCTAssertEqual(result.status, 2, "an answer without a udid is a failure, not status 1: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("no udid"), "the message says so: \(result.standardError)")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        let state: URL
        let gate: URL
        let environment: [String: String]

        func run(_ arguments: [String]) throws -> Captured {
            let devkitOptions = arguments.first == "--json" ? ["--json"] : []
            let rest = devkitOptions.isEmpty ? arguments : Array(arguments.dropFirst())
            return try fixture.capture(devkit.path, devkitOptions + ["prepare-simulator"] + rest, in: repository,
                environment: environment)
        }

        func exists(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: state.appendingPathComponent(name).path)
        }

        func openGate() {
            FileManager.default.createFile(atPath: gate.path, contents: Data())
        }

        func writeState(started: Bool, pid: String, status: String?) throws {
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
            if started { try "".write(to: state.appendingPathComponent("started"), atomically: true, encoding: .utf8) }
            try "\(pid)\n".write(to: state.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
            if let status {
                try "\(status)\n".write(to: state.appendingPathComponent("status"), atomically: true, encoding: .utf8)
            }
        }

        /// The id of a process that has ended, so that nothing lives under it.
        func finishedProcessID() throws -> String {
            let result = try fixture.capture("/bin/bash", ["-c", "/usr/bin/true & echo $!; wait"], in: repository,
                environment: environment)
            return result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func makeSUT(gated: Bool, bootStatus: Int = 0) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        let gate = directory.appendingPathComponent("boot.gate")
        // Never leave a boot that waits for a gate behind a finished test: open the gate, and wait until the process of a start
        // has written its status before the folder goes.
        addTeardownBlock {
            FileManager.default.createFile(atPath: gate.path, contents: Data())
            let status = directory.appendingPathComponent("simulator-state/status")
            let pidFile = directory.appendingPathComponent("simulator-state/pid")
            if FileManager.default.fileExists(atPath: pidFile.path) {
                for _ in 0..<100 where !FileManager.default.fileExists(atPath: status.path) { usleep(100_000) }
            }
            try? FileManager.default.removeItem(at: directory)
        }
        let wait = gated
            ? "n=0; while [ ! -f '\(gate.path)' ] && [ \"$n\" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done\n"
            : ""
        try fixture.writeShim(named: "xcrun", body: """
        if [ "$1 $2" = "simctl list" ] && [ "$3" = "-j" ]; then
        cat <<'JSON'
        {"devicetypes":[{"name":"iPhone 15","identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-15"}],
         "runtimes":[{"isAvailable":true,"version":"17.5","identifier":"com.apple.CoreSimulator.SimRuntime.iOS-17-5",
           "supportedDeviceTypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-15"}]}],
         "devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-5":[{"name":"iPhone 15","udid":"\(udid)","isAvailable":true}]}}
        JSON
        exit 0
        fi
        if [ "$1 $2" = "simctl bootstatus" ]; then
        \(wait)echo "Device already booted."; exit \(bootStatus)
        fi
        echo "unexpected xcrun call: $*" >&2; exit 64
        """)
        return SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            state: directory.appendingPathComponent("simulator-state", isDirectory: true),
            gate: gate,
            environment: fixture.shimmedEnvironment()
        )
    }
}
