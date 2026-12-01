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

    // MARK: - Helpers

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(_ arguments: [String], adding extra: [String: String] = [:]) throws -> Captured {
            try fixture.capture(devkit.path, ["ci-changes"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment(adding: extra))
        }

        func classify(_ list: String, event: String = "pull_request", ref: String = "refs/pull/1/merge") throws -> Captured {
            let file = fixture.directory.appendingPathComponent("list-\(UUID().uuidString)")
            try list.write(to: file, atomically: true, encoding: .utf8)
            return try fixture.capture(
                "/bin/bash",
                ["-c", "exec \"$1\" ci-changes --classify \"$2\" \"$3\" < \"$4\"", "bash", devkit.path, event, ref, file.path],
                in: repository,
                environment: fixture.shimmedEnvironment()
            )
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
