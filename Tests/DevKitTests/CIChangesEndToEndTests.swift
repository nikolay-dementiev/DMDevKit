import XCTest
import Foundation

final class CIChangesEndToEndTests: XCTestCase {
    private static let both = "light=run\nheavy=run\n"
    private static let documentsOnly = "light=run\nheavy=skip\n"
    private static let nothing = "light=skip\nheavy=skip\n"

    // MARK: - Classes of paths

    func test_classify_theInertFileAlone_skipsBothGroups() throws {
        let sut = try makeSUT()

        let result = try sut.classify(".coderabbit.yaml\n")

        XCTAssertEqual(result.status, 0, "a decision is status 0: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, Self.nothing, "no job reads the file")
    }

    func test_classify_eachDefaultDocumentAlone_skipsTheHeavyGroup() throws {
        let sut = try makeSUT()
        let documents = ["README.md", "docs/guide.md", "My Docs/a b.md", "LICENSE", "Documentation/Images/a.png",
            "DocumentationAndBluePrints/plan.png", ".agents/skills/x/data.txt"]

        for path in documents {
            let result = try sut.classify("\(path)\n")

            XCTAssertEqual(result.standardOutput, Self.documentsOnly, "\(path) is a document: \(result.standardError)")
        }
    }

    func test_classify_codeAndEveryUnlistedPath_runBothGroups() throws {
        let sut = try makeSUT()
        let paths = ["Sources/Lib/Lib.swift", "Package.swift", ".github/PULL_REQUEST_TEMPLATE.md", "Sources/My File.md",
            "Tests/NOTES.md", "Examples/NOTES.md", "Fixtures/NOTES.md", "Tools/NOTES.md", "Scripts/NOTES.md",
            "new/dir/x.bin", ".coderabbit.yml", ".coderabbit.yaml.bak", "docs/.coderabbit.yaml", "docs/LICENSE",
            "\"Documentation/caf\\303\\251.md\""]

        for path in paths {
            let result = try sut.classify("\(path)\n")

            XCTAssertEqual(result.standardOutput, Self.both, "\(path) is code: \(result.standardError)")
        }
    }

    func test_classify_aMixedList_takesTheStrongestClass_whateverTheOrder() throws {
        let sut = try makeSUT()
        let cases = [
            ("README.md\nSources/A.swift\n", Self.both),
            ("Sources/A.swift\nREADME.md\n", Self.both),
            (".coderabbit.yaml\nSources/A.swift\n", Self.both),
            ("Sources/A.swift\n.coderabbit.yaml\n", Self.both),
            ("README.md\nnew/dir/x.bin\n", Self.both),
            (".coderabbit.yaml\nREADME.md\n", Self.documentsOnly),
            ("README.md\n.coderabbit.yaml\n", Self.documentsOnly)
        ]

        for (list, expected) in cases {
            let result = try sut.classify(list)

            XCTAssertEqual(result.standardOutput, expected, "the list \(list.debugDescription)")
        }
    }

    func test_classify_readsALastLineWithoutABreak_andBlankLinesAreNotPaths() throws {
        let sut = try makeSUT()

        XCTAssertEqual(try sut.classify("README.md").standardOutput, Self.documentsOnly, "the last line is read")
        XCTAssertEqual(try sut.classify("\nREADME.md\n\n").standardOutput, Self.documentsOnly, "a blank line is skipped")
        XCTAssertEqual(try sut.classify("README.md\nSources/A.swift").standardOutput, Self.both,
            "a code path on a last line without a break counts")
        XCTAssertEqual(try sut.classify("").standardOutput, Self.both, "a list with no path runs everything")
        XCTAssertEqual(try sut.classify("\n\n").standardOutput, Self.both, "blank lines alone are a list with no path")
    }

    func test_classify_anEventThatIsNotFiltered_runsBothGroups() throws {
        let sut = try makeSUT()
        let cases = [("schedule", "refs/heads/main"), ("workflow_dispatch", "refs/heads/main"),
            ("workflow_call", "refs/heads/main"), ("push", "refs/heads/feature/x"), ("push", "refs/heads/feature/main"),
            ("push", "refs/heads/main2"), ("push", "refs/tags/v1.2.3"), ("push", "refs/tags/main"), ("push", "main"),
            ("push", "")]

        for (event, ref) in cases {
            let result = try sut.classify("README.md\n", event: event, ref: ref)

            XCTAssertEqual(result.standardOutput, Self.both, "\(event) on '\(ref)' is not filtered")
        }
    }

    func test_classify_aPushOfMain_isFiltered() throws {
        let sut = try makeSUT()

        let result = try sut.classify("README.md\n", event: "push", ref: "refs/heads/main")

        XCTAssertEqual(result.standardOutput, Self.documentsOnly, "a push of main is filtered like a pull request")
    }

    func test_wrongUsage_isStatus2_withNothingOnStandardOutput() throws {
        let sut = try makeSUT()
        let cases = [[], ["pull_request"], ["pull_request", "base"], ["pull_request", "base", "ref", "more"],
            ["", "base", "ref"], ["--classify"], ["--classify", "push"], ["--classify", "push", "ref", "more"],
            ["--unknown", "base", "ref"]]

        for arguments in cases {
            let result = try sut.run(arguments)

            XCTAssertEqual(result.status, 2, "\(arguments) is wrong usage")
            XCTAssertEqual(result.standardOutput, "", "\(arguments) gives a workflow no answer")
            XCTAssertTrue(result.standardError.contains("usage: devkit ci-changes"),
                "\(arguments) shows the usage: \(result.standardError)")
        }
    }

    // MARK: - The diff against the base

    func test_pullRequestAndPushOfMain_filterTheDiffAgainstTheBase() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["README.md": "changed\n"])

        let pullRequest = try sut.run(["pull_request", base, "refs/pull/1/merge"])
        let push = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(pullRequest.standardOutput, Self.documentsOnly, "pull request: \(pullRequest.standardError)")
        XCTAssertEqual(push.standardOutput, Self.documentsOnly, "push of main: \(push.standardError)")
        XCTAssertEqual(push.status, 0, "a decision is status 0")
        XCTAssertEqual(push.standardError, "Changed paths:\n  | README.md\n", "the log lists what was decided on")
    }

    func test_aChangeOfTheInertFileAlone_skipsBothGroups_andASourceChangeRunsBoth() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()

        try sut.change(from: base, [".coderabbit.yaml": "changed\n"])
        let inert = try sut.run(["push", base, "refs/heads/main"])
        try sut.change(from: base, ["Sources/Lib/Lib.swift": "let a = 2\n"])
        let code = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(inert.standardOutput, Self.nothing, "no job reads the inert file: \(inert.standardError)")
        XCTAssertEqual(code.standardOutput, Self.both, "a source change runs every job: \(code.standardError)")
    }

    func test_aForcedPushOfMainThatDropsASourceChange_runsBothGroups() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["Sources/Lib/Lib.swift": "let a = 2\n"])
        let oldTip = try sut.head()
        try sut.change(from: base, ["README.md": "changed\n"])

        let result = try sut.run(["push", oldTip, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.both,
            "the trees differ in a source file, though the new branch did not touch it: \(result.standardError)")
    }

    func test_aSourceFileMovedIntoDocumentation_runsBothGroups() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.git(["checkout", "-q", "-B", "scratch", base])
        try sut.write("Documentation/keep.md", "text\n")
        try sut.git(["mv", "Sources/Lib/Lib.swift", "Documentation/Lib.md"])
        try sut.git(["add", "-A"])
        try sut.git(["commit", "-q", "-m", "moved"])

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.both, "the old path of the move is listed: \(result.standardError)")
    }

    func test_aDocumentWithANonASCIIName_skipsTheHeavyGroup() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["Documentation/R\u{e9}sum\u{e9}.md": "text\n"])

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.documentsOnly, "the path is not quoted: \(result.standardError)")
    }

    func test_aPathThatStartsWithTwoColons_isNotAWorkflowCommandInTheLog() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["::notice::x.md": "text\n"])

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.documentsOnly, "it is a document: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("  | ::notice::x.md\n"), "the path is listed: \(result.standardError)")
        XCTAssertFalse(result.standardError.split(separator: "\n").contains { $0.drop(while: { $0 == " " }).hasPrefix("::") },
            "no line of the log starts with ::")
    }

    func test_aChangedSubmodule_runsBothGroups_evenWhenTheRepositoryAsksToIgnoreIt() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.git(["update-index", "--add", "--cacheinfo", "160000,\(base),Vendor/lib"])
        try sut.git(["commit", "-q", "-m", "a submodule"])
        let withSubmodule = try sut.head()
        try sut.git(["update-index", "--cacheinfo", "160000,\(withSubmodule),Vendor/lib"])
        try sut.write("README.md", "changed\n")
        try sut.git(["add", "README.md"])
        try sut.git(["commit", "-q", "-m", "moved the submodule"])
        try sut.git(["config", "diff.ignoreSubmodules", "all"])

        let result = try sut.run(["push", withSubmodule, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.both, "the submodule is part of the change: \(result.standardError)")
    }

    func test_aBaseThatCannotBeUsed_runsBothGroups_andWarns() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        let tree = try sut.revision("HEAD^{tree}")
        try sut.git(["branch", "trunk", base])
        try sut.change(from: base, ["README.md": "changed\n"])
        let written = sut.fixture.directory.appendingPathComponent("written").path
        let bases = ["", String(repeating: "0", count: 40), String(repeating: "1", count: 40), "trunk", "HEAD", tree,
            String(base.prefix(12)), base.uppercased(), "--output=\(written)"]

        for unusable in bases {
            let result = try sut.run(["push", unusable, "refs/heads/main"])

            XCTAssertEqual(result.status, 0, "'\(unusable)': falling back is a decision: \(result.standardError)")
            XCTAssertEqual(result.standardOutput, Self.both, "'\(unusable)' is not a commit this clone can compare")
            XCTAssertTrue(result.standardError.contains("::warning title=Change filter::The diff against the base failed"),
                "'\(unusable)': the log says why every job runs: \(result.standardError)")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: sut.fixture.directory.path)
        XCTAssertFalse(files.contains { $0.hasPrefix("written") }, "a base that is an option never reaches git")
    }

    func test_aChangeThatListsNoPath_runsBothGroups_andWarns() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.both, "nothing listed is not nothing changed")
        XCTAssertTrue(result.standardError.contains("::warning title=Change filter::The change lists no path"),
            "the log says why: \(result.standardError)")
    }

    func test_aDiffThatFails_runsBothGroups_andWarns() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["README.md": "changed\n"])
        try sut.fixture.writeShim(named: "git", body: """
            for argument in "$@"; do [ "$argument" != diff ] || { echo "fatal: no diff today" >&2; exit 128; }; done
            exec /usr/bin/git "$@"
            """)

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.status, 0, "falling back is a decision: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, Self.both, "a diff that fails proves nothing")
        XCTAssertTrue(result.standardError.contains("::warning title=Change filter::The diff against the base failed"),
            "the log says why: \(result.standardError)")
    }

    func test_anEventThatIsNotFiltered_runsBothGroups_withoutAWarning() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["README.md": "changed\n"])
        let cases = [("push", "refs/tags/v1.0.0"), ("push", "refs/heads/feature/x"), ("schedule", "refs/heads/main")]

        for (event, ref) in cases {
            let result = try sut.run([event, base, ref])

            XCTAssertEqual(result.standardOutput, Self.both, "\(event) on \(ref) runs every job")
            XCTAssertEqual(result.standardError, "", "\(event) on \(ref): that is the rule, not a fallback")
        }
    }

    func test_gitVariablesOfTheCaller_doNotAimTheDiffAtAnotherRepository() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["README.md": "changed\n"])
        let other = try sut.fixture.makeRepository(named: "other")

        let result = try sut.run(["push", base, "refs/heads/main"],
            adding: ["GIT_DIR": other.appendingPathComponent(".git").path, "GIT_WORK_TREE": other.path])

        XCTAssertEqual(result.standardOutput, Self.documentsOnly, "the repository devkit found is read: \(result.standardError)")
    }

    // MARK: - Paths that devkit.conf adds

    func test_addedPaths_makeADocumentOrAnInertFile_ofAPathThatWouldBeCode() throws {
        let sut = try makeSUT(conf: Self.confWithAddedPaths)

        XCTAssertEqual(try sut.classify("Design/boards/a.sketch\n").standardOutput, Self.documentsOnly,
            "an added document pattern, whose star matches a slash too")
        XCTAssertEqual(try sut.classify(".editorconfig\n").standardOutput, Self.nothing, "an added inert file")
        XCTAssertEqual(try sut.classify("both/x\n").standardOutput, Self.documentsOnly,
            "a path both lists match is a document, the answer that runs more")
        XCTAssertEqual(try sut.classify("Other/x\n").standardOutput, Self.both, "a path no pattern matches is still code")
    }

    func test_addedPaths_neverLowerADirectoryOfCodeOrADefaultDocument() throws {
        let conf = "DEVKIT_CONF_VERSION=1\nCI_DOCUMENT_PATHS=(\"Sources/*\" \".github/*\")\nCI_INERT_PATHS=(\"*\")\n"
        let sut = try makeSUT(conf: conf)

        for path in ["Sources/A.swift", "Tests/NOTES.md", ".github/workflows/ci.yml", "Scripts/x"] {
            XCTAssertEqual(try sut.classify("\(path)\n").standardOutput, Self.both, "\(path) is in a directory of code")
        }
        for path in ["README.md", "LICENSE", "Documentation/a.png"] {
            XCTAssertEqual(try sut.classify("\(path)\n").standardOutput, Self.documentsOnly, "\(path) stays a document")
        }
        XCTAssertEqual(try sut.classify("new/x.bin\n").standardOutput, Self.nothing, "the added pattern covers the rest")
    }

    func test_addedPaths_areReadForTheDiffToo() throws {
        let sut = try makeSUT()
        try sut.write("devkit.conf", Self.confWithAddedPaths)
        let base = try sut.commitBase()
        try sut.change(from: base, ["Design/a.sketch": "text\n"])

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.documentsOnly, "the diff uses the same classes: \(result.standardError)")
    }

    func test_aConfWithoutPathSettings_keepsTheDefaults() throws {
        let sut = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\nMODULE=Lib\n")

        XCTAssertEqual(try sut.classify("README.md\n").standardOutput, Self.documentsOnly, "a default document")
        XCTAssertEqual(try sut.classify("Design/a.sketch\n").standardOutput, Self.both, "nothing is added")
    }

    func test_pathSettingsOfTheEnvironment_addNothing_whenThereIsNoConf() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["Design/a.sketch": "text\n"])

        let result = try sut.run(["push", base, "refs/heads/main"],
            adding: ["CI_INERT_PATHS": "*", "CI_DOCUMENT_PATHS": "*"])

        XCTAssertEqual(result.standardOutput, Self.both, "only the file sets a path: \(result.standardError)")
    }

    /// git quotes a name with a tab, a quote or a backslash, so it starts with a quote and no directory matches it.
    func test_aNameThatGitQuotes_runsBothGroups_whateverAPatternSays() throws {
        let conf = "DEVKIT_CONF_VERSION=1\nCI_INERT_PATHS=(\"*assets/*\")\nCI_DOCUMENT_PATHS=(\"*.sketch*\")\n"
        let sut = try makeSUT(conf: conf)

        for path in [#""Sources/Lib/assets/A\tb.swift""#, #""Tests/A\"b.sketch""#] {
            let result = try sut.classify("\(path)\n")

            XCTAssertEqual(result.standardOutput, Self.both, "\(path) may be a source file: \(result.standardError)")
        }
    }

    /// A file system that ignores case puts such a file into the directory of code.
    func test_aDirectoryOfCodeInAnotherCase_isCodeToo() throws {
        let sut = try makeSUT()

        for path in ["tests/XTests/notes.md", "SOURCES/Lib/Docs.docc/A.md", ".GitHub/notes.md"] {
            let result = try sut.classify("\(path)\n")

            XCTAssertEqual(result.standardOutput, Self.both, "\(path) is under a directory of code")
        }
    }

    func test_aPrintedPath_cannotBeACommandOfTheRunner() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["docs/##[error]x.md": "text\n"])

        let result = try sut.run(["push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput, Self.documentsOnly, "the path decides as before")
        XCTAssertTrue(result.standardError.contains("  | docs/## [error]x.md\n"),
            "the two marks are parted: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("##["), "the runner finds no command: \(result.standardError)")
    }

    func test_whatTheConfPrints_doesNotReachStandardOutput() throws {
        let sut = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\necho light=skip\n")

        let result = try sut.classify("Sources/A.swift\n")

        XCTAssertEqual(result.standardOutput, Self.both, "a workflow reads standard output")
        XCTAssertTrue(result.standardError.contains("light=skip"), "the text goes to the log: \(result.standardError)")
    }

    func test_aConfThatIsRefused_isStatus2_withNoAnswer() throws {
        let refused = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\nCI_INERT_PATHS=docs\n")
        let dangling = try makeSUT()
        try FileManager.default.createSymbolicLink(atPath: dangling.repository.appendingPathComponent("devkit.conf").path,
            withDestinationPath: "nowhere")

        for (name, sut) in [("a wrong kind", refused), ("a link that leads nowhere", dangling)] {
            let classified = try sut.classify("README.md\n")
            let compared = try sut.run(["push", String(repeating: "0", count: 40), "refs/heads/main"])

            XCTAssertEqual(classified.status, 2, "\(name), --classify: \(classified.standardError)")
            XCTAssertEqual(classified.standardOutput, "", "\(name), --classify: no answer")
            XCTAssertEqual(compared.status, 2, "\(name), diff: \(compared.standardError)")
            XCTAssertEqual(compared.standardOutput, "", "\(name), diff: no answer")
        }
    }

    /// A setting that depends on a command which failed is not the setting the file means.
    func test_aConfWithACommandThatFails_isStatus2_withNoAnswer() throws {
        let bodies = [
            "false\nCI_INERT_PATHS=('*')\n",
            "RULES=\"$(cat \"$DEVKIT_REPO_ROOT/missing\")\"\nCI_INERT_PATHS=(\"${RULES}*\")\n",
            ". \"$DEVKIT_REPO_ROOT/more.conf\"\ntrue\n",
            "CI_INERT_PATHS=(\"$NOPE\")\n",
            "exit 0\n"
        ]

        for body in bodies {
            let sut = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\n" + body)

            let classified = try sut.classify("Package.swift\n")
            let checked = try sut.run(["--check-workflow"])

            XCTAssertEqual(classified.status, 2, "\(body): \(classified.standardError)")
            XCTAssertEqual(classified.standardOutput, "", "\(body): no answer")
            XCTAssertTrue(classified.standardError.contains("devkit.conf did not load"),
                "\(body): the message names the file: \(classified.standardError)")
            XCTAssertEqual(checked.status, 2, "\(body), --check-workflow: \(checked.standardError)")
            XCTAssertEqual(checked.standardOutput, "", "\(body): nothing passed")
        }
    }

    // MARK: - Helpers

    private static let confWithAddedPaths = """
        DEVKIT_CONF_VERSION=1
        CI_DOCUMENT_PATHS=("Design/*" "both/*")
        CI_INERT_PATHS=(".editorconfig" "both/*")

        """

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(_ arguments: [String], adding extra: [String: String] = [:]) throws -> Captured {
            try fixture.capture(devkit.path, ["ci-changes"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment(adding: extra))
        }

        func classify(
            _ list: String, event: String = "pull_request", ref: String = "refs/pull/1/merge", json: Bool = false
        ) throws -> Captured {
            try classify(Data(list.utf8), event: event, ref: ref, json: json)
        }

        /// `--classify` with these bytes on standard input.
        func classify(
            _ list: Data, event: String = "pull_request", ref: String = "refs/pull/1/merge", json: Bool = false
        ) throws -> Captured {
            let file = fixture.directory.appendingPathComponent("list-\(UUID().uuidString)")
            try list.write(to: file)
            let script = "list=\"$1\"; shift; exec \"$@\" < \"$list\""
            return try fixture.capture(
                "/bin/bash",
                ["-c", script, "bash", file.path, devkit.path, "ci-changes"] + (json ? ["--", "--json"] : [])
                    + ["--classify", event, ref],
                in: repository,
                environment: fixture.shimmedEnvironment()
            )
        }

        func git(_ arguments: [String], file: StaticString = #filePath, line: UInt = #line) throws {
            _ = try gitOutput(arguments, file: file, line: line)
        }

        @discardableResult
        func gitOutput(_ arguments: [String], file: StaticString = #filePath, line: UInt = #line) throws -> String {
            let result = try fixture.capture(
                "/usr/bin/env",
                [
                    "git", "-c", "init.defaultBranch=main", "-c", "user.name=probe", "-c", "user.email=probe@example.invalid",
                    "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"
                ] + arguments,
                in: repository
            )
            XCTAssertEqual(result.status, 0, "git \(arguments) works: \(result.standardError)", file: file, line: line)
            return result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func revision(_ name: String) throws -> String {
            try gitOutput(["rev-parse", name])
        }

        func head() throws -> String {
            try revision("HEAD")
        }

        /// One commit with a source file, a document and the inert file; returns its name.
        func commitBase() throws -> String {
            try write("Sources/Lib/Lib.swift", "let a = 1\n")
            try write("README.md", "text\n")
            try write(".coderabbit.yaml", "text\n")
            try git(["add", "-A", "-f"])
            try git(["commit", "-q", "-m", "base"])
            return try head()
        }

        /// HEAD becomes one commit on top of `base` that writes the files.
        func change(from base: String, _ files: [String: String]) throws {
            try git(["checkout", "-q", "-B", "scratch", base])
            for (path, text) in files {
                try write(path, text)
            }
            try git(["add", "-A", "-f"])
            try git(["commit", "-q", "-m", "change"])
        }

        func write(_ path: String, _ text: String) throws {
            let url = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func makeSUT(conf: String? = nil) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        if let conf { try sut.write("devkit.conf", conf) }
        return sut
    }
}
