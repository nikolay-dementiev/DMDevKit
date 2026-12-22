import XCTest
import Foundation

/// `devkit check-tag`: the commit of a release tag is a state that main has been at, and the tag still points at it.
/// Every test builds a scratch repository with a bare "origin"; nothing reaches the network.
final class CheckTagEndToEndTests: XCTestCase {
    // MARK: - --on-main

    func test_onMain_theTipOfMain_passes() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 0, "the tip of main is a state main has been at: \(result.standardError)")
        XCTAssertEqual(result.standardError, "", "a pass says nothing on standard error")
    }

    func test_onMain_aCommitInsideAMergedBranch_failsAndSaysMainWasNeverAtIt() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.insideMergedBranch])

        XCTAssertEqual(result.status, 1, "an ancestor of main that main was never at is a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("inside a merged branch, main was never at it"),
            "the message names this case: \(result.standardError)")
    }

    func test_onMain_aCommitOfAnUnmergedBranch_failsAndSaysItIsNotOnMainAtAll() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.onSideBranch])

        XCTAssertEqual(result.status, 1, "a commit that main does not contain is a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("not on main at all"), "the message names this case: \(result.standardError)")
    }

    func test_onMain_calledFromACheckoutOfMainForACommitThatIsNotOnIt_fails() throws {
        let sut = try makeSUT()
        _ = try sut.git(["checkout", "-q", "main"])

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.onSideBranch])

        XCTAssertEqual(result.status, 1, "the commit under test is the one that was named, never HEAD, which is main here")
    }

    func test_onMain_noCommit_isAUsageError() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0"])

        XCTAssertEqual(result.status, 2, "a default of HEAD would let a call from a checkout of main always pass")
        XCTAssertTrue(result.standardError.contains("--commit"), "the message names the missing option: \(result.standardError)")
    }

    func test_onMain_aCommitThatDoesNotExist_isStatusTwo() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", String(repeating: "0", count: 40)])

        XCTAssertEqual(result.status, 2, "a commit that is not in the repository cannot be compared: \(result.standardError)")
    }

    func test_onMain_aShallowClone_isStatusTwoNotAPassOrAFinding() throws {
        let sut = try makeSUT()
        let shallow = sut.fixture.directory.appendingPathComponent("shallow").path
        _ = try sut.fixture.capture("/usr/bin/env", ["git", "clone", "-q", "--depth", "1", "file://" + sut.origin.path, shallow])

        let result = try sut.fixture.capture(sut.devkit.path, ["check-tag", "--on-main", "1.0.0", "--commit", sut.tip],
            in: URL(fileURLWithPath: shallow), environment: sut.environment)

        XCTAssertEqual(result.status, 2, "a shallow clone cannot say which commits main has been at: \(result.standardError)")
    }

    func test_onMain_aMainRefThatDoesNotExist_isStatusTwo() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.tip, "--main", "origin/nowhere"])

        XCTAssertEqual(result.status, 2, "no such ref to compare with: \(result.standardError)")
    }

    func test_onMain_doesNotRunTheConfOfTheTaggedCommit() throws {
        let sut = try makeSUT()
        let marker = sut.fixture.directory.appendingPathComponent("conf-ran")
        try "DEVKIT_CONF_VERSION=1\ntouch '\(marker.path)'\n".write(to: sut.repository.appendingPathComponent("devkit.conf"),
            atomically: true, encoding: .utf8)

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 0, "the check does not need the conf: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "devkit.conf is shell code of the tagged commit")
    }

    func test_aRemoteOrMainThatLooksLikeAnOption_isAUsageError() throws {
        let sut = try makeSUT()

        for arguments in [["--unmoved", "1.0.0", "--commit", sut.tip, "--remote", "--upload-pack=touch marker"],
            ["--on-main", "1.0.0", "--commit", sut.tip, "--main", "--glob=x"]] {
            let result = try sut.checkTag(arguments)

            XCTAssertEqual(result.status, 2, "a value that starts with a dash is no ref and no remote: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("starts with a dash"), "the reason is named: \(result.standardError)")
        }
    }

    func test_onMain_whenNoTemporaryFileCanBeMade_isStatusTwoNeverAFinding() throws {
        let sut = try makeSUT()

        try sut.fixture.writeShim(named: "mktemp", body: "echo 'mktemp: no space left' >&2\nexit 1\n")

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 2, "a failure of the machine is not a refusal of the tag: \(result.standardError)")
    }

    // MARK: - --unmoved

    func test_unmoved_aTagAtTheTestedCommit_passes() throws {
        let sut = try makeSUT()
        try sut.pushTag("1.0.0", at: sut.tip)

        let result = try sut.checkTag(["--unmoved", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 0, "the tag still points at the tested commit: \(result.standardError)")
    }

    func test_unmoved_anAnnotatedTagAtTheTestedCommit_passes() throws {
        let sut = try makeSUT()
        try sut.pushTag("1.0.0", at: sut.tip, annotated: true)

        let result = try sut.checkTag(["--unmoved", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 0, "the peeled line, the commit of the tag, wins: \(result.standardError)")
    }

    func test_unmoved_aTagMovedToAnotherCommit_failsAndNamesBoth() throws {
        let sut = try makeSUT()
        try sut.pushTag("1.0.0", at: sut.onSideBranch)

        let result = try sut.checkTag(["--unmoved", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 1, "the draft must name the commit CI tested: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(sut.onSideBranch), "the message names where the tag points now")
        XCTAssertTrue(result.standardError.contains(sut.tip), "the message names the tested commit")
    }

    func test_unmoved_aTagThatIsNotOnOrigin_fails() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--unmoved", "1.0.0", "--commit", sut.tip])

        XCTAssertEqual(result.status, 1, "a deleted tag is a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("is not on origin"), "the message says so: \(result.standardError)")
    }

    func test_unmoved_anOriginThatCannotBeAsked_isStatusTwo() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--unmoved", "1.0.0", "--commit", sut.tip, "--remote", "nowhere"])

        XCTAssertEqual(result.status, 2, "an unreadable origin is never a pass: \(result.standardError)")
    }

    func test_unmoved_noCommit_isAUsageError() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--unmoved", "1.0.0"])

        XCTAssertEqual(result.status, 2, "there is no default for the commit: \(result.standardError)")
    }

    // MARK: - both

    func test_bothChecks_runInOrderAndStopAtTheFirstFinding() throws {
        let sut = try makeSUT()
        try sut.pushTag("1.0.0", at: sut.tip)

        let good = try sut.checkTag(["1.0.0", "--commit", sut.tip])
        let notOnMain = try sut.checkTag(["1.0.0", "--commit", sut.onSideBranch])

        XCTAssertEqual(good.status, 0, "both hold: \(good.standardError)")
        XCTAssertEqual(notOnMain.status, 1, "the commit is not on main, and the tag does not point at it either")
        XCTAssertTrue(notOnMain.standardError.contains("not on main at all"),
            "the first finding is the one reported: \(notOnMain.standardError)")
    }

    func test_noModeAndNoTag_isAUsageError() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag([])

        XCTAssertEqual(result.status, 2, "a tag name is needed: \(result.standardError)")
    }

    // MARK: - --json

    func test_json_onMain_theResultNamesTheCheckTheTagTheCommitAndMain() throws {
        let sut = try makeSUT()

        let result = try sut.checkTag(["--on-main", "1.0.0", "--commit", sut.tip], json: true)

        XCTAssertEqual(result.status, 0, "the tip of main passes: \(result.standardError)")
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
            "one envelope: \(result.standardOutput)")
        XCTAssertEqual(object["result"] as? [String: String],
            ["check": "on-main", "tag": "1.0.0", "commit": sut.tip, "main": "origin/main"],
            "the result holds what was checked")
    }

    func test_json_unmoved_theResultNamesTheTestedCommitAndWhereTheTagIsNow() throws {
        let sut = try makeSUT()
        try sut.pushTag("1.0.0", at: sut.tip)

        let result = try sut.checkTag(["--unmoved", "1.0.0", "--commit", sut.tip], json: true)

        XCTAssertEqual(result.status, 0, "the tag did not move: \(result.standardError)")
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
            "one envelope: \(result.standardOutput)")
        XCTAssertEqual(object["result"] as? [String: String],
            ["check": "unmoved", "tag": "1.0.0", "tested": sut.tip, "now": sut.tip], "the result holds both commits")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let origin: URL
        let devkit: URL
        let environment: [String: String]
        let tip: String
        let insideMergedBranch: String
        let onSideBranch: String

        func git(_ arguments: [String]) throws -> Captured {
            let result = try fixture.capture("/usr/bin/env",
                ["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-C", repository.path] + arguments,
                environment: environment)
            XCTAssertEqual(result.status, 0, "git \(arguments.joined(separator: " ")): \(result.standardError)")
            return result
        }

        func pushTag(_ name: String, at commit: String, annotated: Bool = false) throws {
            _ = try git(annotated ? ["tag", "-a", "-m", "release", name, commit] : ["tag", name, commit])
            _ = try git(["push", "-q", "origin", "refs/tags/\(name)"])
        }

        func checkTag(_ arguments: [String], json: Bool = false, extra: [String: String] = [:]) throws -> Captured {
            try fixture.capture(devkit.path, (json ? ["--json"] : []) + ["check-tag"] + arguments, in: repository,
                environment: environment.merging(extra) { $1 })
        }
    }

    /// main: first, then a merge of the branch `feature` (so `insideMergedBranch` is an ancestor that main was never at),
    /// then a commit of its own; `side` is never merged.
    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let environment = fixture.shimmedEnvironment()
        let origin = directory.appendingPathComponent("origin.git")
        _ = try fixture.capture("/usr/bin/env", ["git", "init", "-q", "--bare", "-b", "main", origin.path],
            environment: environment)
        let repository = try fixture.makeRepository()
        let probe = SUT(fixture: fixture, repository: repository, origin: origin,
            devkit: EndToEndFixture.devkitURL(for: Self.self), environment: environment,
            tip: "", insideMergedBranch: "", onSideBranch: "")
        func commit(_ name: String) throws -> String {
            try name.write(to: repository.appendingPathComponent(name), atomically: true, encoding: .utf8)
            _ = try probe.git(["add", name])
            _ = try probe.git(["commit", "-q", "-m", name])
            return try probe.git(["rev-parse", "HEAD"]).standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try probe.git(["checkout", "-q", "-b", "main"])
        _ = try commit("first")
        _ = try probe.git(["remote", "add", "origin", origin.path])
        _ = try probe.git(["checkout", "-q", "-b", "feature"])
        let inside = try commit("inside")
        _ = try probe.git(["checkout", "-q", "main"])
        _ = try probe.git(["merge", "-q", "--no-ff", "-m", "merge feature", "feature"])
        let tip = try commit("after")
        _ = try probe.git(["checkout", "-q", "-b", "side", "main~1"])
        let side = try commit("side")
        _ = try probe.git(["checkout", "-q", "main"])
        _ = try probe.git(["push", "-q", "origin", "main", "side"])
        return SUT(fixture: fixture, repository: repository, origin: origin, devkit: probe.devkit, environment: environment,
            tip: tip, insideMergedBranch: inside, onSideBranch: side)
    }
}
