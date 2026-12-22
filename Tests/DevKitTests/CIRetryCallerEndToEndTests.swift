import XCTest
import Foundation

/// `devkit ci-changes --check-retry-caller`: the workflow that calls ci-retry.yml has exactly the rights the call needs, a call
/// that is pinned to a commit, and no text of an event in a shell.
final class CIRetryCallerEndToEndTests: XCTestCase {
    private static let sha = String(repeating: "ab12", count: 10)
    private static let live = "ci-retry.yml@\(sha) # 1.2.0\n    with:\n      dry-run: false"
    private static let path = "nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml"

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
            if: github.event_name == 'workflow_run' && github.event.workflow_run.conclusion == 'failure'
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

        try assertFault("a third right", replacing: "  checks: read\n", with: "  checks: read\n  contents: write\n", reports: rights)
        try assertFault("a missing right", replacing: "  checks: read\n", with: "", reports: rights)
        try assertFault("the wrong level", replacing: "checks: read", with: "checks: write", reports: rights)
        try assertFault("read-all written inline", replacing: block, with: "permissions: read-all\n",
            reports: "permissions is written inline")
        try assertFault("no block at all", replacing: block, with: "", reports: "there is no top-level permissions block")
        try assertFault("rights of the job", replacing: "    uses: ", with: "    permissions: write-all\n    uses: ",
            reports: "sets its own permissions")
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
        try assertFault("another repository", replacing: "uses: nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@\(sha) # 1.2.0\n    with:\n      dry-run: false",
            with: "uses: someone/DMDevKit/.github/workflows/ci-retry.yml@\(sha)\n    with:\n      dry-run: false",
            reports: unpinned)
    }

    func test_textOfAnEventOrAnInputInAShell_isAFault() throws {
        let shell = "puts text of an event or an input into a shell"
        let note = "jobs:\n  note:\n    steps:\n"

        try assertFault("an event field in an inline run", replacing: "jobs:\n",
            with: note + "      - run: echo ${{ github.event.workflow_run.name }}\n", reports: shell)
        try assertFault("an event field in a block run", replacing: "jobs:\n",
            with: note + "      - run: |\n          echo hi\n          echo ${{ github.event.pull_request.title }}\n", reports: shell)
        try assertFault("an input in a block run", replacing: "jobs:\n",
            with: note + "      - run: |\n          echo ${{ inputs.run-id }}\n", reports: shell)
    }

    func test_theHeadOfAnotherRunOrPullRequest_isAFault() throws {
        let head = "names the head of another run or pull request"
        let checkout = "jobs:\n  note:\n    steps:\n      - uses: actions/checkout@abc\n        with:\n          ref: "

        try assertFault("a checkout of the head of the workflow_run", replacing: "jobs:\n",
            with: checkout + "${{ github.event.workflow_run.head_sha }}\n", reports: head)
        try assertFault("the head of a pull request", replacing: "jobs:\n",
            with: checkout + "${{ github.event.pull_request.head.sha }}\n", reports: head)
    }

    func test_triggersOtherThanTheThreeAllowed_orOpenOnes_areAFault() throws {
        let paths = "    paths: [\".github/workflows/ci-retry.yml\"]\n"

        try assertFault("pull_request_target", replacing: "  pull_request:\n" + paths, with: "  pull_request_target:\n",
            reports: "the trigger 'pull_request_target' is not one of")
        try assertFault("a push", replacing: "  pull_request:\n", with: "  push:\n    paths: [x]\n  pull_request:\n",
            reports: "the trigger 'push' is not one of")
        try assertFault("a pull_request without a paths filter", replacing: paths, with: "",
            reports: "pull_request is allowed only with a paths filter")
        try assertFault("workflow_run for another type", replacing: "types: [completed]", with: "types: [requested]",
            reports: "workflow_run must list the workflow and be 'types: [completed]'")
        try assertFault("triggers written inline", replacing: "on:\n", with: "on: workflow_run\n", reports: "on is written inline")
    }

    func test_aLiveCallThatAlsoRunsOnATrial_orADryRunThatIsAnExpression_isAFault() throws {
        let guarded = "if: github.event_name == 'workflow_run' && github.event.workflow_run.conclusion == 'failure'"

        try assertFault("live without the guard of the event", replacing: guarded,
            with: "if: github.event.workflow_run.conclusion == 'failure'",
            reports: "pass dry-run: false but also run on a trial trigger")
        try assertFault("an expression for dry-run", replacing: "dry-run: true",
            with: "dry-run: ${{ github.event_name != 'x' }}", reports: "it must be the word true or the word false")
        try assertFault("no call at all", replacing: "ci-retry.yml@\(Self.sha) # 1.2.0", with: "other.yml@\(Self.sha)",
            reports: "no job calls")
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
