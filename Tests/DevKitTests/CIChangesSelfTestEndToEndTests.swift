import XCTest
import Foundation

/// `ci-changes --self-test` is the proof of the decisions that runs wherever the script runs, with devkit or through
/// `run.sh`. Each mutant changes one decision in a copy of the script and expects the self-test of that copy to fail in the
/// case that names the decision. A control with a comment-only change shows that the copy runs like the original.
final class CIChangesSelfTestEndToEndTests: XCTestCase {
    /// The full run of the set is the one of the control at the end; here one case proves that each way in works.
    func test_aCaseRunsTheSame_underDevkitAndThroughRunSh() throws {
        let sut = try makeSUT()
        // A devkit.conf of the repository that would be refused: the self-test brings its own repositories.
        try "BOGUS=1\n".write(to: sut.repository.appendingPathComponent("devkit.conf"), atomically: true, encoding: .utf8)

        let swift = try sut.fixture.capture(sut.devkit.path, ["ci-changes", "--self-test", Self.caseName], in: sut.repository,
            environment: sut.fixture.shimmedEnvironment())
        let shell = try sut.runSelfTest(caseName: Self.caseName)

        XCTAssertEqual(swift.status, 0, "devkit: \(swift.standardError.prefix(600))")
        XCTAssertEqual(shell.status, 0, "run.sh: \(shell.standardError.prefix(600))")
        XCTAssertEqual(swift.standardOutput, "ok: \(Self.caseName)\nci-changes: all 1 cases passed.\n", "the one case")
        XCTAssertEqual(swift.standardOutput, shell.standardOutput, "the same both ways")
    }

    func test_selfTest_givenAnArgument_isRefused() throws {
        let sut = try makeSUT()

        let result = try sut.fixture.capture(sut.runScript.path, ["ci-changes", "--self-test", "a case", "more"],
            in: sut.repository,
            environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.status, 2, "wrong usage: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("usage: devkit ci-changes"), "the usage is shown: \(result.standardError)")
    }

    func test_aSelfTestThatCannotPrepareARepository_isStatus2() throws {
        let sut = try makeSUT()
        try sut.fixture.writeShim(named: "git", body: """
            for argument in "$@"; do [ "$argument" != init ] || exit 1; done
            exec /usr/bin/git "$@"
            """)

        let result = try sut.runSelfTest()

        XCTAssertEqual(result.status, 2, "not a failed case: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("could not run to its end"), "the message: \(result.standardError)")
    }

    // MARK: - One case

    func test_selfTest_withTheNameOfACase_runsThatCaseAlone() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest(caseName: Self.caseName)

        XCTAssertEqual(result.status, 0, "the case holds: \(result.standardError.prefix(300))")
        XCTAssertEqual(result.standardOutput.split(separator: "\n").map(String.init),
            ["ok: \(Self.caseName)", "ci-changes: all 1 cases passed."], "only the named case ran")
    }

    func test_selfTest_withTheNameOfACaseThatReadsTheLogOfItsRun_runsThatRunItself() throws {
        let sut = try makeSUT()

        for name in ["a base that is not usable is a warning", "a base that is an option writes no file",
            "no line of that log is a workflow command", "a diff that fails is a warning"] {
            let result = try sut.runSelfTest(caseName: name)

            XCTAssertEqual(result.status, 0, "'\(name)' holds alone: \(result.standardError.prefix(300))")
            XCTAssertEqual(result.standardOutput.split(separator: "\n").first.map(String.init), "ok: \(name)",
                "'\(name)' is the case that ran: \(result.standardOutput.prefix(300))")
        }
    }

    func test_selfTest_withANameNoCaseHasOrOnlyTheStartOfOne_isStatusTwoAndSaysSo() throws {
        let sut = try makeSUT()

        for name in ["a case that does not exist", Self.caseName.uppercased(), "a push to main with a document"] {
            let result = try sut.runSelfTest(caseName: name)

            XCTAssertEqual(result.status, 2, "'\(name)' is no case: \(result.standardError.prefix(300))")
            XCTAssertTrue(result.standardError.contains("ci-changes: self-test: no case named '\(name)'"),
                "'\(name)' is named: \(result.standardError.prefix(300))")
            XCTAssertFalse(result.standardOutput.contains("ok: "), "'\(name)': no case ran")
        }
    }

    func test_selfTest_whenTwoCasesHaveOneName_isStatusTwoAndNamesTheDouble() throws {
        let sut = try makeSUT()
        let line = "    st_classify \"\(Self.caseName)\" \"$ST_DOCS\" plain push \\\n        refs/heads/main README.md\n"
        try sut.rewrite(line, line + line, in: "lib/ci-changes-self-test.sh")

        let result = try sut.runSelfTest(caseName: Self.caseName)

        XCTAssertEqual(result.status, 2, "a double name never runs one of them: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("ci-changes: self-test: two cases are named '\(Self.caseName)'"),
            "the double is named: \(result.standardError.prefix(300))")
        XCTAssertFalse(result.standardError.contains("could not run to its end"), "no second message")
    }

    // MARK: - Mutants

    func test_aDiffWithThreeDots_failsTheSelfTest() throws {
        try assertSelfTestFails("\"$base..HEAD\"", "\"$base...HEAD\"",
            failingCase: "a forced push of main that drops a source change runs both groups")
    }

    func test_followingRenames_failsTheSelfTest() throws {
        try assertSelfTestFails("diff --no-renames ", "diff ",
            failingCase: "a source file moved into Documentation runs both groups")
    }

    func test_lettingADocumentRuleBeatADirectoryOfCode_failsTheSelfTest() throws {
        try assertSelfTestFails("Sources/* | Tests/* |", "Sources/* |",
            failingCase: "Tests/NOTES.md alone runs both groups")
    }

    func test_lettingCodeLowerNothing_failsTheSelfTest() throws {
        try assertSelfTestFails("            *) mode=code ;;", "            *) ;;",
            failingCase: "a document and a Swift file run both groups")
    }

    func test_handingAnyBaseToGit_failsTheSelfTest() throws {
        try assertSelfTestFails("! is_commit_name \"$base\" ||", "false ||",
            failingCase: "a base that is a branch name runs both groups")
    }

    func test_filteringEveryPush_failsTheSelfTest() throws {
        try assertSelfTestFails("[ \"$2\" = refs/heads/main ]", "[ -n \"$2\" ]",
            failingCase: "a push to refs/tags/v1.2.3 runs both groups")
    }

    func test_notAskingForTheNeedsLine_failsTheSelfTest() throws {
        try assertSelfTestFails("for want in \"    needs: changes\" ", "for want in ",
            failingCase: "a job without its needs line is found")
    }

    // MARK: - Mutants of the proof

    /// One change in `lib/ci-changes-proof.sh` and the case of the proof that must notice it.
    private struct Mutant {
        let old: String
        let new: String
        let failingCase: String

        init(_ old: String, _ new: String, _ failingCase: String) {
            self.old = old
            self.new = new
            self.failingCase = failingCase
        }
    }

    private static let proofMutants: [Mutant] = [
        Mutant("[ \"${#fields[@]}\" -ne 3 ]", "[ \"${#fields[@]}\" -lt 2 ]",
            "a squash, a rebase and a direct push have one parent, so nothing is proved"),
        Mutant("[ \"${fields[1]}\" != \"$base\" ]", "false",
            "a base that is not the first parent of the merge is not proved"),
        Mutant("[ \"$tree\" != \"$head_tree\" ]", "false", "a merge that keeps a change of main is not the tree of its head"),
        Mutant("if git -C \"$DEVKIT_REPO_ROOT\" merge-base --is-ancestor \"$commit\" \"$PROOF_HEAD\" 2> /dev/null; then",
            "if true; then",
            "a merge that dropped a change of main by hand is found by the merge of that commit with the head"),
        Mutant("[ \"$computed\" -ge \"$PROOF_MAX_WALK\" ]", "false",
            "more than fifty commits of main that the head lacks are not walked"),
        Mutant("\"$job\" | \"$job (\"*) ;;", "\"$job\"*) ;;",
            "a job that only begins like a job of the group does not count against it"),
        Mutant("[ \"$status\" != completed ] || [ \"$conclusion\" != success ]", "[ \"$conclusion\" = failure ]",
            "a group that the proof did not hold says what was wrong"),
        Mutant("[ \"$found\" -eq 0 ]", "false", "a job that only begins like the one of the group does not stand for it"),
        Mutant("[[ \"$created\" > \"$best_created\" ]]", "[[ \"$created\" < \"$best_created\" ]]",
            "the newest run counts when it is listed last"),
        Mutant("[ \"$id\" -gt \"$best\" ]", "[ \"$id\" -lt \"$best\" ]",
            "of two runs that began at the same second the higher number counts"),
        Mutant("[ \"$head_repo\" != null ] && [ \"$head_repo\" = \"$repo\" ] || continue", ":",
            "a run of a fork is no proof"),
        Mutant("[ \"$best_status\" != completed ]", "false",
            "a newest run that is not finished is no proof, whatever an older run did"),
        Mutant("[ \"$count\" -gt 1 ]", "[ \"$count\" -gt 2 ]", "a run with two steps that name a base is no proof"),
        Mutant("[ \"$name\" != \"Base branch: main\" ]", "[ \"${name#Base branch: main}\" = \"$name\" ]",
            "a run whose base was a branch that begins with main is no proof"),
        Mutant("[ \"$kind\" = S ] && [ \"$job\" = changes ] || continue", "[ \"$kind\" = S ] || continue",
            "the base named by a step of another job is no proof"),
        Mutant("echo \"ci-changes: proof: $line\" >&2", ":",
            "the answer of a proof is two lines, and the log and the page of the step summary say why"),
        Mutant("if [[ ! \"$GITHUB_REPOSITORY\" =~ $repository_pattern ]]; then", "if false; then",
            "a repository that is not owner/name is no proof")
    ]

    func test_eachDecisionOfTheProof_whenChanged_failsTheCaseThatNamesIt() throws {
        for mutant in Self.proofMutants {
            try assertSelfTestFails(mutant.old, mutant.new, failingCase: mutant.failingCase, in: "lib/ci-changes-proof.sh")
        }
    }

    func test_aWorkflowCheckThatIgnoresTheGroupOrTheRightToReadRuns_failsTheSelfTest() throws {
        try assertSelfTestFails("        *) echo \"$fault\" ;;", "        *) ;;",
            failingCase: "a group of the ref alone is found")
        try assertSelfTestFails(
            "for want in \"      contents: read\" \"      actions: read\" \"$base\"; do",
            "for want in \"      contents: read\" \"$base\"; do",
            failingCase: "a job changes that cannot read the runs is found")
        try assertSelfTestFails(
            "has_line \"$block\" \"          fetch-depth: 0\" ||",
            "has_line \"$block\" \"          fetch-depth: 0\" || true ||",
            failingCase: "a checkout of the job changes that is shallow is found")
        try assertSelfTestFails("    caller_faults \"$workflow\" || return 2", "    :",
            failingCase: "a caller that does not give the right to read the runs is found")
    }

    /// The control, and the one full run of this script in the test set: a copy that differs only by a comment passes
    /// every case, so a mutant fails because of its mutation.
    func test_aCopyChangedOnlyByAComment_stillPassesTheSelfTest() throws {
        let sut = try makeSUT()
        try sut.rewrite("set -euo pipefail\n", "set -euo pipefail\n# a comment that changes nothing\n")

        let result = try sut.runSelfTest()

        XCTAssertEqual(result.status, 0, "the copy passes the self-test: \(result.standardError.prefix(600))")
        let lines = result.standardOutput.split(separator: "\n")
        let passed = lines.filter { $0.hasPrefix("ok: ") }.count
        XCTAssertEqual(lines.last.map(String.init), "ci-changes: all \(passed) cases passed.", "the last line")
        XCTAssertEqual(passed, Self.cases, "no case is lost")
    }

    // MARK: - Helpers

    private static let cases = 233
    private static let caseName = "a push to main with a document skips the heavy group"

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        /// A copy of the resource folder, which a test can change.
        let resources: URL
        var runScript: URL { resources.appendingPathComponent("run.sh") }

        func runSelfTest(caseName: String? = nil) throws -> Captured {
            try fixture.capture(runScript.path, ["ci-changes", "--self-test"] + (caseName.map { [$0] } ?? []),
                in: repository, environment: fixture.shimmedEnvironment(),
                timeout: caseName == nil ? EndToEndFixture.fullSelfTestTimeout : 180)
        }

        func rewrite(
            _ old: String,
            _ new: String,
            in name: String = "ci-changes.sh",
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            let script = resources.appendingPathComponent("Scripts/\(name)")
            let original = try String(contentsOf: script, encoding: .utf8)
            XCTAssertEqual(original.components(separatedBy: old).count, 2, "'\(old)' is in the script once",
                file: file, line: line)
            try original.replacingOccurrences(of: old, with: new).write(to: script, atomically: false, encoding: .utf8)
        }
    }

    private func assertSelfTestFails(
        _ old: String, _ new: String, failingCase: String, in name: String = "ci-changes.sh",
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let sut = try makeSUT()
        try sut.rewrite(old, new, in: name, file: file, line: line)

        let result = try sut.runSelfTest(caseName: failingCase)

        XCTAssertEqual(result.status, 1, "the self-test fails: \(result.standardError.prefix(300))", file: file, line: line)
        XCTAssertTrue(result.standardError.contains("FAIL: \(failingCase)\n"),
            "the case that names the decision fails: \(result.standardError.prefix(900))", file: file, line: line)
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let resources = directory.appendingPathComponent("resources", isDirectory: true)
        try FileManager.default.copyItem(at: EndToEndFixture.resourceFolder(for: Self.self).resolvingSymlinksInPath(),
            to: resources)
        return SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            resources: resources
        )
    }
}
