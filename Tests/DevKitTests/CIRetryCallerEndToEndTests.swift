import XCTest
import Foundation

/// `devkit ci-changes --check-retry-caller`: a caller holds only the lines of a list of what is allowed. Its rights are the two
/// the call needs, its call is pinned to a commit, and a live call runs on the event workflow_run, on that run, with no run-id.
final class CIRetryCallerEndToEndTests: XCTestCase {
    private static let sha = String(repeating: "ab12", count: 10)
    private static let live = "ci-retry.yml@\(sha) # 1.2.0\n    with:\n      dry-run: false"
    private static let path = "nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml"
    private static let notAllowed = "is not allowed in a caller"
    private static let guarded = "if: github.event_name == 'workflow_run' && github.event.workflow_run.conclusion == 'failure'"

    /// The caller of the header of ci-retry.yml, with the trial trigger that the check allows.
    private static func caller() -> String {
        """
        name: CI retry
        on:
          workflow_run:
            workflows: [CI]
            types: [completed]
          pull_request:
            paths: [".github/workflows/ci-retry.yml"]
        permissions:
          actions: write
          checks: read
        jobs:
          retry:
            \(guarded)
            uses: nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@\(sha) # 1.2.0
            with:
              dry-run: false
          trial:
            if: github.event_name == 'pull_request'
            uses: nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@\(sha) # 1.2.0
            with:
              dry-run: true
              run-id: "51024590459"

        """
    }

    func test_aCallerThatHoldsEveryRule_passes() throws {
        let sut = try makeSUT(workflow: Self.caller())

        let result = try sut.run(["--check-retry-caller", "caller.yml"])

        XCTAssertEqual(result.status, 0, "the caller holds: \(result.standardError)")
        XCTAssertEqual(result.standardError, "", "a pass reports no fault")
        XCTAssertTrue(result.standardOutput.contains("ci-changes: caller.yml calls ci-retry.yml"),
            "the pass names what holds, got \(result.standardOutput)")
    }

    func test_rightsBeyondTheTwoTheCallNeeds_areAFault() throws {
        let rights = "permissions must be exactly actions: write and checks: read"
        let block = "permissions:\n  actions: write\n  checks: read\n"

        try assertFault("a third right", replacing: "  checks: read\n", with: "  checks: read\n  contents: write\n",
            reports: rights)
        try assertFault("a missing right", replacing: "  checks: read\n", with: "", reports: rights)
        try assertFault("the wrong level", replacing: "checks: read", with: "checks: write", reports: rights)
        try assertFault("read-all written inline", replacing: block, with: "permissions: read-all\n",
            reports: "permissions is written inline")
        try assertFault("no block at all", replacing: block, with: "", reports: "there is no top-level permissions block")
        try assertFault("rights of the job", replacing: "    uses: ", with: "    permissions: write-all\n    uses: ",
            reports: Self.notAllowed)
    }

    func test_aCallThatIsNotPinnedToACommit_isAFault() throws {
        let sha = Self.sha
        let unpinned = "it must be \(Self.path)@<40 lowercase hex"

        try assertFault("a tag", replacing: Self.live, with: "ci-retry.yml@1.2.0\n    with:\n      dry-run: false",
            reports: unpinned)
        try assertFault("a short commit", replacing: Self.live,
            with: "ci-retry.yml@\(sha.prefix(39))\n    with:\n      dry-run: false", reports: unpinned)
        try assertFault("a branch", replacing: Self.live, with: "ci-retry.yml@main\n    with:\n      dry-run: false",
            reports: unpinned)
        try assertFault("a local file", replacing: "uses: \(Self.path)@\(sha) # 1.2.0\n    with:\n      dry-run: false",
            with: "uses: ./.github/workflows/ci-retry.yml\n    with:\n      dry-run: false", reports: unpinned)
        try assertFault("another repository", replacing: "uses: \(Self.path)@\(sha) # 1.2.0\n    with:\n      dry-run: false",
            with: "uses: someone/DMDevKit/.github/workflows/ci-retry.yml@\(sha)\n    with:\n      dry-run: false",
            reports: unpinned)
    }

    func test_theCallerOfDMDevKitItself_holdsEveryRule() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let own = root.appendingPathComponent(".github/workflows/ci-retry-caller.yml").path
        let sut = try makeSUT(workflow: nil)

        let result = try sut.run(["--check-retry-caller", own])

        XCTAssertEqual(result.status, 0, "the caller of this repository holds: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("calls ci-retry.yml"), "got \(result.standardOutput)")
    }

    // MARK: - What the check cannot see behind: a list of what is allowed

    func test_aWithInFlowForm_orAQuotedKey_isAFault_notAPass() throws {
        try assertFault("a flow mapping for with", replacing: "    with:\n      dry-run: false\n",
            with: "    with: { dry-run: false }\n", reports: Self.notAllowed)
        try assertFault("a quoted key", replacing: "      dry-run: false\n", with: "      \"dry-run\": false\n",
            reports: Self.notAllowed)
    }

    func test_aSecondJobInFlowForm_isAFault() throws {
        let other = "  other: { runs-on: ubuntu-24.04, permissions: write-all, steps: [] }\n"

        try assertFault("a job written as a flow mapping", replacing: "  trial:\n", with: other + "  trial:\n",
            reports: Self.notAllowed)
    }

    func test_aJobThatHasStepsOrAShell_isAFault() throws {
        let job = "  other:\n    runs-on: ubuntu-24.04\n    steps:\n"

        try assertFault("a step that uses an action of someone else", replacing: "  trial:\n",
            with: job + "      - uses: someone/tool@main\n  trial:\n", reports: Self.notAllowed)
        try assertFault("a run with the name of a ref", replacing: "  trial:\n",
            with: job + "      - run: echo ${{ github.ref_name }}\n  trial:\n", reports: Self.notAllowed)
        try assertFault("a run with an index into the event", replacing: "  trial:\n",
            with: job + "      - run: echo ${{ github['event'].workflow_run.display_title }}\n  trial:\n",
            reports: Self.notAllowed)
    }

    func test_secretsAtTheCall_areAFault() throws {
        try assertFault("secrets inherited", replacing: "    uses: ", with: "    secrets: inherit\n    uses: ",
            reports: Self.notAllowed)
    }

    func test_aLiveJobWhoseGuardIsJoinedWithOr_orMissing_isAFault() throws {
        let guardFault = "a live job needs an if: that starts with github.event_name == 'workflow_run' &&"

        try assertFault("the guard joined with ||", replacing: Self.guarded,
            with: "if: github.event_name == 'workflow_run' || github.event.workflow_run.conclusion == 'failure'",
            reports: guardFault)
        try assertFault("no guard of the event", replacing: Self.guarded,
            with: "if: github.event.workflow_run.conclusion == 'failure'", reports: guardFault)
        try assertFault("a || after the guard", replacing: Self.guarded,
            with: "if: github.event_name == 'workflow_run' && a || b", reports: guardFault)
    }

    func test_aLiveCallThatNamesARun_isAFault() throws {
        try assertFault("run-id in a live call", replacing: Self.live, with: Self.live + "\n      run-id: \"1\"",
            reports: "a live call takes no run-id")
    }

    // MARK: - Triggers and values

    func test_triggersOtherThanTheTwoAllowed_orOpenOnes_areAFault() throws {
        let paths = "    paths: [\".github/workflows/ci-retry.yml\"]\n"
        let trigger = "is not one of workflow_run and pull_request"

        try assertFault("pull_request_target", replacing: "  pull_request:\n" + paths, with: "  pull_request_target:\n",
            reports: "the trigger 'pull_request_target' \(trigger)")
        try assertFault("a push", replacing: "  pull_request:\n", with: "  push:\n    paths: [x]\n  pull_request:\n",
            reports: "the trigger 'push' \(trigger)")
        try assertFault("a workflow_dispatch", replacing: "  pull_request:\n", with: "  workflow_dispatch:\n  pull_request:\n",
            reports: "the trigger 'workflow_dispatch' \(trigger)")
        try assertFault("a pull_request without a paths filter", replacing: paths, with: "",
            reports: "pull_request is allowed only with a paths filter")
        try assertFault("workflow_run for another type", replacing: "types: [completed]", with: "types: [requested]",
            reports: "workflow_run must list the workflow and be 'types: [completed]'")
        try assertFault("triggers written inline", replacing: "on:\n", with: "on: workflow_run\n",
            reports: "on is written inline")
    }

    func test_aDryRunThatIsAnExpression_orNoCallAtAll_isAFault() throws {
        try assertFault("an expression for dry-run", replacing: "dry-run: true",
            with: "dry-run: ${{ github.event_name != 'x' }}", reports: "it must be the word true or the word false")
        try assertFault("a call of another workflow", replacing: "ci-retry.yml@\(Self.sha) # 1.2.0",
            with: "other.yml@\(Self.sha)", reports: "it must be \(Self.path)@")
        let call = "    uses: \(Self.path)@\(Self.sha) # 1.2.0\n    with:\n      dry-run: true"
        try assertFault("a job that calls nothing", replacing: call,
            with: "    name: nothing", reports: "does not call ci-retry.yml")
    }

    func test_aFileThatCannotBeRead_isNotAFaultButAnError() throws {
        let sut = try makeSUT(workflow: nil)

        let result = try sut.run(["--check-retry-caller", "missing.yml"])

        XCTAssertEqual(result.status, 2, "a missing file is an error of the check: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("is not a file that can be read"),
            "the message names the file, got \(result.standardError)")
    }

    // MARK: - Helpers

    /// One change to the passing caller: status 1 and the fault on standard error.
    private func assertFault(
        _ name: String, replacing old: String, with new: String, reports fault: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let passing = Self.caller()
        let changed = passing.replacingOccurrences(of: old, with: new)
        XCTAssertNotEqual(changed, passing, "\(name): the change applies", file: file, line: line)
        let sut = try makeSUT(workflow: changed)

        let result = try sut.run(["--check-retry-caller", "caller.yml"])

        XCTAssertEqual(result.status, 1, "\(name): \(result.standardError)", file: file, line: line)
        XCTAssertTrue(result.standardError.contains(fault), "\(name): the fault is named, got \(result.standardError)",
            file: file, line: line)
    }

    private func makeSUT(workflow: String?) throws -> CIChangesEndToEndTests.SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = CIChangesEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        try sut.write("devkit.conf", "DEVKIT_CONF_VERSION=1\n")
        if let workflow { try sut.write("caller.yml", workflow) }
        return sut
    }
}
