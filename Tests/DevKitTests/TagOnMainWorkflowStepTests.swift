import XCTest
import Foundation

/// Two steps of `.github/workflows/tag-on-main.yml`, run as scripts with the values the runner would give them: the inputs of
/// the call are checked before anything is fetched, and the check that decides ends red on a refusal, except in the trial,
/// where it ends green only on a refusal of status 1.
final class TagOnMainWorkflowStepTests: XCTestCase {
    private static let sha = String(repeating: "a", count: 40)

    // MARK: - Check the inputs

    func test_inputs_aTagPushNeedsNone_theRefNameTheRunCommitAndTheWorkflowCommitAreUsed() throws {
        let sut = try makeSUT()

        let result = try sut.runInputs()

        XCTAssertEqual(result.status, 0, "defaults are enough on a tag push: \(result.standardError)")
        XCTAssertEqual(sut.outputs(), ["devkit-sha=\(Self.sha)", "tag=1.2.3", "commit=\(Self.sha)"],
            "the step hands on the three values it settled on")
    }

    func test_inputs_aRefThatIsNoReleaseTag_stopsTheCall() throws {
        let sut = try makeSUT()

        for name in ["main", "1.2", "1.2.3.4", "v1.2.3", "1..3", "123/merge", "1.2.x", ".1.2"] {
            let result = try sut.runInputs(["REF_NAME": name])
            XCTAssertEqual(result.status, 1, "'\(name)' is no release tag: \(result.standardError)")
        }
        XCTAssertTrue(sut.summary().contains("is not a release tag"), "the summary says why, got \(sut.summary())")
    }

    func test_inputs_aCommitThatIsNotFortyHexCharacters_stopsTheCall() throws {
        let sut = try makeSUT()

        for commit in ["abc", String(repeating: "A", count: 40), String(repeating: "a", count: 41), "main"] {
            let result = try sut.runInputs(["INPUT_COMMIT": commit])
            XCTAssertEqual(result.status, 1, "'\(commit)' is no commit: \(result.standardError)")
        }
    }

    /// The Swift 6.0 floor runs bash 3.2 under en_US.UTF-8, where a range of letters takes capital letters in (A-E lie between a
    /// and f). The test of both workflows that hold `is_sha` runs the function as the runner does.
    func test_isSha_inBothWorkflows_refusesCapitalLetters_underAnEnglishUtf8Locale() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        for name in ["tag-on-main.yml", "ci-retry.yml"] {
            let text = try String(contentsOf: root.appendingPathComponent(".github/workflows/\(name)"), encoding: .utf8)
            let line = try XCTUnwrap(text.components(separatedBy: "\n").first { $0.contains("is_sha() {") }, "\(name) has is_sha")
            let capitals = String(repeating: "A", count: 40), lower = String(repeating: "a", count: 40)
            let script = line.trimmingCharacters(in: .whitespaces)
                + "\nis_sha \(lower) || exit 3\nis_sha \(capitals) && exit 4\nexit 0\n"
            let file = directory.appendingPathComponent("\(name).sh")
            try script.write(to: file, atomically: true, encoding: .utf8)

            let result = try fixture.capture("/bin/bash", [file.path], in: directory,
                environment: fixture.shimmedEnvironment(adding: ["LC_ALL": "en_US.UTF-8"]))

            XCTAssertEqual(result.status, 0,
                "\(name): lower case is accepted (3 means refused), capitals are refused (4 means accepted): "
                    + result.standardError)
        }
    }

    func test_inputs_aMissingWorkflowCommit_stopsTheCallInsteadOfGuessing() throws {
        let sut = try makeSUT()

        let result = try sut.runInputs(["JOB_WORKFLOW_SHA": ""])

        XCTAssertEqual(result.status, 1, "no commit of DMDevKit is no run: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("the commit of DMDevKit is not 40 hexadecimal characters"),
            "the summary says why, got \(sut.summary())")
    }

    func test_inputs_anExpectationOfAnotherWord_stopsTheCall() throws {
        let sut = try makeSUT()

        let result = try sut.runInputs(["INPUT_EXPECT": "maybe"])

        XCTAssertEqual(result.status, 1, "expect is pass or refuse: \(result.standardError)")
    }

    // MARK: - Check that the tagged commit is on main

    func test_check_aCommitOnMain_passes() throws {
        let sut = try makeSUT()

        let result = try sut.runCheck(commit: sut.onMain, expect: "pass")

        XCTAssertEqual(result.status, 0, "a state main has been at passes: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("a commit main has been at"), "the summary says so, got \(sut.summary())")
    }

    func test_check_aCommitNotOnMain_endsRedWithTheStatusOfTheCheck() throws {
        let sut = try makeSUT()

        let result = try sut.runCheck(commit: sut.offMain, expect: "pass")

        XCTAssertEqual(result.status, 1, "a refusal makes the job red: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("refused the tag"), "the summary says so, got \(sut.summary())")
    }

    func test_check_inTheTrial_aCommitNotOnMainIsRefusedAndTheJobIsGreen() throws {
        let sut = try makeSUT()

        let result = try sut.runCheck(commit: sut.offMain, expect: "refuse")

        XCTAssertEqual(result.status, 0, "the refusal is what the trial proves: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("as the trial expected"), "the summary says so, got \(sut.summary())")
    }

    func test_check_inTheTrial_aCommitOnMainThatIsAcceptedEndsRed() throws {
        let sut = try makeSUT()

        let result = try sut.runCheck(commit: sut.onMain, expect: "refuse")

        XCTAssertEqual(result.status, 1, "a trial that expected a refusal and got none fails: \(result.standardError)")
    }

    func test_check_inTheTrial_aComparisonThatCouldNotBeMade_isNotARefusal() throws {
        let sut = try makeSUT()

        let result = try sut.runCheck(commit: String(repeating: "0", count: 40), expect: "refuse")

        XCTAssertEqual(result.status, 2, "status 2 is a failed comparison, never a green trial: \(result.standardError)")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let inputsScript: URL
        let checkScript: URL
        let workspace: URL
        let summaryFile: URL
        let outputFile: URL
        let onMain: String
        let offMain: String

        func runInputs(_ extra: [String: String] = [:]) throws -> Captured {
            var environment = fixture.shimmedEnvironment(adding: [
                "GITHUB_STEP_SUMMARY": summaryFile.path, "GITHUB_OUTPUT": outputFile.path,
                "INPUT_TAG": "", "INPUT_COMMIT": "", "INPUT_EXPECT": "pass", "INPUT_DEVKIT_SHA": "",
                "REF_NAME": "1.2.3", "RUN_SHA": TagOnMainWorkflowStepTests.sha,
                "JOB_WORKFLOW_SHA": TagOnMainWorkflowStepTests.sha
            ])
            environment.merge(extra) { _, new in new }
            return try fixture.capture("/bin/bash", [inputsScript.path], in: workspace, environment: environment)
        }

        func runCheck(commit: String, expect: String) throws -> Captured {
            try fixture.capture("/bin/bash", [checkScript.path], in: workspace, environment: fixture.shimmedEnvironment(adding: [
                "GITHUB_STEP_SUMMARY": summaryFile.path, "GITHUB_WORKSPACE": workspace.path,
                "TAG": "1.2.3", "COMMIT": commit, "EXPECT": expect
            ]))
        }

        func summary() -> String { (try? String(contentsOf: summaryFile, encoding: .utf8)) ?? "" }

        func outputs() -> [String] {
            ((try? String(contentsOf: outputFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
    }

    private func stepScript(named name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(".github/workflows/tag-on-main.yml"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.contains("- name: \(name)") }, "the step exists")
        let runLine = try XCTUnwrap(lines[start...].firstIndex { $0 == "        run: |" }, "the step has a block run")
        var body: [String] = []
        for line in lines[(runLine + 1)...] {
            if !line.isEmpty && !line.hasPrefix("          ") { break }
            body.append(line.isEmpty ? "" : String(line.dropFirst(10)))
        }
        return body.joined(separator: "\n") + "\n"
    }

    /// The workspace of a run: `devkit/` holds the script of DMDevKit, `repo/` is a clone with `origin/main` at `onMain` and a
    /// commit `offMain` that main does not contain.
    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let workspace = directory.appendingPathComponent("workspace", isDirectory: true)
        let scripts = workspace.appendingPathComponent("devkit/Sources/devkit/Resources/Scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: EndToEndFixture.resourceFolder(for: Self.self)
            .appendingPathComponent("Scripts/check-tag.sh"), to: scripts.appendingPathComponent("check-tag.sh"))
        let repository = workspace.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        let environment = fixture.shimmedEnvironment()
        func git(_ arguments: [String]) throws -> String {
            let result = try fixture.capture("/usr/bin/env",
                ["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-C", repository.path] + arguments,
                environment: environment)
            XCTAssertEqual(result.status, 0, "git \(arguments.joined(separator: " ")): \(result.standardError)")
            return result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try git(["init", "-q", "-b", "main"])
        _ = try git(["commit", "-q", "--allow-empty", "-m", "first"])
        let onMain = try git(["rev-parse", "HEAD"])
        _ = try git(["update-ref", "refs/remotes/origin/main", onMain])
        _ = try git(["checkout", "-q", "-b", "side"])
        _ = try git(["commit", "-q", "--allow-empty", "-m", "side"])
        let offMain = try git(["rev-parse", "HEAD"])
        let inputs = directory.appendingPathComponent("inputs.sh")
        try stepScript(named: "Check the inputs and name the commit of DMDevKit")
            .write(to: inputs, atomically: true, encoding: .utf8)
        let check = directory.appendingPathComponent("check.sh")
        try stepScript(named: "Check that the tagged commit is on main").write(to: check, atomically: true, encoding: .utf8)
        return SUT(fixture: fixture, inputsScript: inputs, checkScript: check, workspace: workspace,
            summaryFile: directory.appendingPathComponent("summary.md"),
            outputFile: directory.appendingPathComponent("output.txt"),
            onMain: onMain, offMain: offMain)
    }
}
