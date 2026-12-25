import XCTest
import Foundation

/// `devkit ci-changes --check-workflow`: every job of a workflow is in one group and asks for the answer of its group.
final class CIChangesWorkflowEndToEndTests: XCTestCase {
    private static let conf = """
        DEVKIT_CONF_VERSION=1
        CI_LIGHT_JOBS=(lint)
        CI_HEAVY_JOBS=(test thread-sanitizer)

        """

    /// The shape of the workflows of the family: keys at two spaces outside `jobs:` too.
    private static func workflow(step: String = "decide") -> String {
        """
        name: CI
        on:
          pull_request:
          push:
            branches: [main]
        concurrency:
          group: ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}
          cancel-in-progress: ${{ github.event_name == 'pull_request' }}
        defaults:
          run:
            shell: bash
        jobs:
          # Which jobs a change needs.
          changes:
            runs-on: ubuntu-24.04
            outputs:
              light: ${{ steps.\(step).outputs.light }}
              heavy: ${{ steps.\(step).outputs.heavy }}
            steps:
              - name: List what the change touches
                id: \(step)
                run: echo
          lint:
            needs: changes
            if: ${{ !cancelled() && needs.changes.outputs.light != 'skip' }}
            runs-on: macos-26

          test:
            needs: changes
            if: ${{ !cancelled() && needs.changes.outputs.heavy != 'skip' }}
            runs-on: macos-26
          thread-sanitizer:
            name: TSan
            needs: changes
            if: ${{ !cancelled() && needs.changes.outputs.heavy != 'skip' }}
            runs-on: macos-26

        """
    }

    private static let lightCondition = "    if: ${{ !cancelled() && needs.changes.outputs.light != 'skip' }}"
    private static let heavyCondition = "    if: ${{ !cancelled() && needs.changes.outputs.heavy != 'skip' }}"

    func test_aWorkflowWhoseJobsAllAskForTheirGroup_passes_withEitherStepName() throws {
        for step in ["decide", "filter"] {
            let sut = try makeSUT(workflow: Self.workflow(step: step))

            let result = try sut.run(["--check-workflow"])

            XCTAssertEqual(result.status, 0, "step '\(step)' holds: \(result.standardError)")
            XCTAssertTrue(result.standardOutput.hasPrefix("ci-changes: every job of "),
                "step '\(step)': the pass names what holds, got \(result.standardOutput)")
            XCTAssertEqual(result.standardError, "", "step '\(step)': a pass reports no fault")
        }
    }

    func test_theFileMayBeNamed_relativeToTheFolderOfTheCaller_orInFull() throws {
        let sut = try makeSUT(workflow: nil)
        try sut.write("workflows/other.yml", Self.workflow())
        let full = sut.repository.appendingPathComponent("workflows/other.yml").path

        let relative = try sut.fixture.capture(sut.devkit.path, ["ci-changes", "--check-workflow", "other.yml"],
            in: sut.repository.appendingPathComponent("workflows"), environment: sut.fixture.shimmedEnvironment())
        let absolute = try sut.run(["--check-workflow", full])

        XCTAssertEqual(relative.status, 0, "relative to the folder of the caller: \(relative.standardError)")
        XCTAssertEqual(absolute.status, 0, "a full path: \(absolute.standardError)")
    }

    func test_eachJobThatCanRunUnfilteredOrReadTheWrongGroup_isAFault() throws {
        let needs = "  test:\n    needs: changes\n"
        let noNeeds = "the job 'test' does not carry the line \"    needs: changes\""
        let noCondition = "the job 'lint' does not carry the line \"\(Self.lightCondition)\""
        let commented = "    # " + String(Self.lightCondition.dropFirst(4))

        try assertFault("a heavy job loses its needs line", replacing: needs, with: "  test:\n", reports: noNeeds)
        try assertFault("a needs line with a second job", replacing: needs,
            with: "  test:\n    needs: [changes, lint]\n", reports: noNeeds)
        try assertFault("a condition commented out", replacing: Self.lightCondition, with: commented, reports: noCondition)
        try assertFault("a condition at the indent of a step", replacing: Self.lightCondition,
            with: "    " + Self.lightCondition, reports: noCondition)
        try assertFault("the condition of the other group", replacing: Self.lightCondition, with: Self.heavyCondition,
            reports: noCondition)
        try assertFault("a job in no group", replacing: "  lint:\n", with: "  stranger:\n    needs: changes\n  lint:\n",
            reports: "the job 'stranger' is in neither group")
        try assertFault("a listed job that the workflow does not have", replacing: "  thread-sanitizer:\n",
            with: "  sanitizer:\n", reports: "'thread-sanitizer' is in a group but is not a job")
    }

    func test_aChangesJobThatDoesNotHandOnTheAnswer_isAFault() throws {
        let light = "      light: ${{ steps.decide.outputs.light }}"
        let heavy = "      heavy: ${{ steps.decide.outputs.heavy }}"
        let noLight = "the job 'changes' does not carry the line \"      light: ${{ steps.<id>.outputs.light }}\""

        try assertFault("an output under a wrong name", replacing: "      light: ", with: "      lite: ", reports: noLight)
        try assertFault("an output that is text", replacing: light, with: "      light: skip", reports: noLight)
        try assertFault("an output of another step", replacing: heavy,
            with: heavy.replacingOccurrences(of: "decide", with: "other"),
            reports: "the job 'changes' does not carry the line \"\(heavy)\"")
        try assertFault("a step without its id", replacing: "        id: decide\n", with: "",
            reports: "the job 'changes' does not carry the line \"        id: decide\"")
        try assertFault("no changes job", replacing: "  changes:\n", with: "  decide:\n",
            reports: "there is no job 'changes'")
    }

    func test_aLineUnderJobsThatIsNotAPlainJobKey_isAFault() throws {
        for line in ["  extra: # a note", "  \"extra\":", "  extra: {}", "  <<: *defaults", "  extra:  "] {
            try assertFault("the line '\(line)'", replacing: "  lint:\n", with: "\(line)\n  lint:\n",
                reports: "the line \"\(line)\" under jobs is not the key of a job")
        }
    }

    func test_aBlankLineThatHoldsATabOrACarriageReturn_doesNotHideTheJobsBehindIt() throws {
        for (name, blank) in [("a tab", "\t"), ("a carriage return", "\r")] {
            try assertFault("a blank line with \(name)", replacing: "  test:\n",
                with: "\(blank)\n  stranger:\n    needs: changes\n  test:\n", reports: "the job 'stranger' is in neither group")
        }
    }

    /// A quoted scalar can go on at column 0; the check cannot see a job behind such a line, so it says so.
    func test_aLineAtColumnZeroThatIsNoTopLevelKey_isAFault_andHidesNoJob() throws {
        let broken = "      - run: \"echo one\ntwo\"\n  stranger:\n    needs: changes\n"
        let changed = Self.workflow() + broken
        let sut = try makeSUT(workflow: changed)

        let result = try sut.run(["--check-workflow"])

        XCTAssertEqual(result.status, 1, "the job behind the line is not filtered: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the line \"two\"\" under jobs is not the key of a job"),
            "the line is named: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the job 'stranger' is in neither group"),
            "the job behind it is seen: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("'thread-sanitizer'"), "the jobs before it hold")
    }

    func test_theJobChanges_belongsToNoGroup() throws {
        let sut = try makeSUT(workflow: Self.workflow(),
            conf: "DEVKIT_CONF_VERSION=1\nCI_LIGHT_JOBS=(changes lint)\nCI_HEAVY_JOBS=(test thread-sanitizer)\n")

        let result = try sut.run(["--check-workflow"])

        XCTAssertEqual(result.status, 1, "the job that answers is not filtered: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the job 'changes' is in a group"),
            "the fault names it: \(result.standardError)")
    }

    func test_anAnswerThatIsNotAnOutput_isAFault() throws {
        let noLight = "the job 'changes' does not carry the line \"      light: ${{ steps.<id>.outputs.light }}\""

        try assertFault("the answers under env", replacing: "    outputs:\n", with: "    env:\n", reports: noLight)
        try assertFault("one answer after the outputs", replacing: "      heavy: ${{ steps.decide.outputs.heavy }}\n",
            with: "    env:\n      heavy: ${{ steps.decide.outputs.heavy }}\n",
            reports: "the job 'changes' does not carry the line \"      heavy: ${{ steps.decide.outputs.heavy }}\"")
    }

    func test_outputsWithABlankOrAComment_andTheEndOfTheDocument_hold() throws {
        let cases = [
            Self.workflow().replacingOccurrences(of: "    outputs:\n", with: "    outputs: \n"),
            Self.workflow().replacingOccurrences(of: "    outputs:\n", with: "    outputs:  # the answers\n"),
            Self.workflow() + "...\n"
        ]

        for workflow in cases {
            XCTAssertNotEqual(workflow, Self.workflow(), "the case changes the workflow")
            let sut = try makeSUT(workflow: workflow)

            let result = try sut.run(["--check-workflow"])

            XCTAssertEqual(result.status, 0, "YAML reads it as the plain shape: \(result.standardError)")
        }
    }

    func test_aFileNameWithAnEqualsSign_isReadAsAFile() throws {
        let sut = try makeSUT(workflow: nil)
        try sut.write("a=b.yml", Self.workflow())

        let result = try sut.run(["--check-workflow", "a=b.yml"])

        XCTAssertEqual(result.status, 0, "the file holds: \(result.standardError)")
    }

    func test_aWorkflowThatCannotBeRead_throughAFailingTool_isStatus2_andNotAPass() throws {
        for tool in ["awk", "sed"] {
            let sut = try makeSUT(workflow: Self.workflow())
            try sut.fixture.writeShim(named: tool, body: "exit 1\n")

            let result = try sut.run(["--check-workflow"])

            XCTAssertEqual(result.status, 2, "a failing \(tool) proves nothing: \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "a failing \(tool): nothing passed")
            XCTAssertTrue(result.standardError.contains("could not be checked"),
                "a failing \(tool): the message says so: \(result.standardError)")
        }
    }

    func test_theJobs_endAtTheNextTopLevelKey() throws {
        let sut = try makeSUT(workflow: Self.workflow() + "env:\n  NAME: value\n")
        let borrowed = Self.workflow().replacingOccurrences(of: "    name: TSan\n    needs: changes\n",
            with: "    name: TSan\n") + "env:\n    needs: changes\n"
        let other = try makeSUT(workflow: borrowed)

        let kept = try sut.run(["--check-workflow"])
        let missing = try other.run(["--check-workflow"])

        XCTAssertEqual(kept.status, 0, "a key after jobs is not a job: \(kept.standardError)")
        XCTAssertEqual(missing.status, 1, "a line after the jobs is not a line of the last job")
        XCTAssertTrue(missing.standardError.contains("the job 'thread-sanitizer' does not carry the line \"    needs: changes\""),
            "the fault names the job: \(missing.standardError)")
    }

    func test_aKeyOutsideJobs_isNotAJob_andANameInBothGroups_isAFault() throws {
        let sut = try makeSUT(workflow: Self.workflow(),
            conf: "DEVKIT_CONF_VERSION=1\nCI_LIGHT_JOBS=(lint push)\nCI_HEAVY_JOBS=(test thread-sanitizer lint)\n")

        let result = try sut.run(["--check-workflow"])

        XCTAssertEqual(result.status, 1, "two faults of the lists")
        XCTAssertTrue(result.standardError.contains("'push' is in a group but is not a job"),
            "a key of on: is not a job: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the job 'lint' is in both groups"),
            "one group per job: \(result.standardError)")
    }

    func test_aCheckThatCannotBeMade_isStatus2() throws {
        let noLists = try makeSUT(workflow: Self.workflow(), conf: "DEVKIT_CONF_VERSION=1\n")
        let noConf = try makeSUT(workflow: Self.workflow(), conf: nil)
        let noFile = try makeSUT(workflow: nil)
        let ready = try makeSUT(workflow: Self.workflow())
        let cases = [
            Unchecked(name: "no job list", sut: noLists, named: "CI_LIGHT_JOBS"),
            Unchecked(name: "no devkit.conf", sut: noConf, named: "CI_LIGHT_JOBS"),
            Unchecked(name: "no workflow", sut: noFile, named: "ci.yml"),
            Unchecked(name: "a folder", sut: ready, extra: [".github"], named: ".github"),
            Unchecked(name: "two files", sut: ready, extra: ["a", "b"], named: "usage:")
        ]

        for item in cases {
            let result = try item.sut.run(["--check-workflow"] + item.extra)

            XCTAssertEqual(result.status, 2, "\(item.name): \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "\(item.name): nothing passed")
            XCTAssertTrue(result.standardError.contains(item.named),
                "\(item.name): the message names \(item.named): \(result.standardError)")
        }
    }

    // MARK: - Helpers

    /// A check that cannot be made: the arguments after `--check-workflow` and what the message names.
    private struct Unchecked {
        let name: String
        let sut: CIChangesEndToEndTests.SUT
        var extra: [String] = []
        let named: String
    }

    /// One change to the passing workflow: status 1 and the fault on standard error.
    private func assertFault(
        _ name: String, replacing old: String, with new: String, reports fault: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let passing = Self.workflow()
        let changed = passing.replacingOccurrences(of: old, with: new)
        XCTAssertNotEqual(changed, passing, "\(name): the change applies", file: file, line: line)
        let sut = try makeSUT(workflow: changed)

        let result = try sut.run(["--check-workflow"])

        XCTAssertEqual(result.status, 1, "\(name): \(result.standardError)", file: file, line: line)
        XCTAssertTrue(result.standardError.contains(fault), "\(name): the fault is named, got \(result.standardError)",
            file: file, line: line)
    }

    private func makeSUT(workflow: String?, conf: String? = CIChangesWorkflowEndToEndTests.conf) throws
        -> CIChangesEndToEndTests.SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = CIChangesEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        if let conf { try sut.write("devkit.conf", conf) }
        if let workflow { try sut.write(".github/workflows/ci.yml", workflow) }
        return sut
    }
}
