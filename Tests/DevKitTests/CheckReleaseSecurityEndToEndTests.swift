import XCTest
import Foundation

/// The check of SECURITY.md for the release, a part of the tests of `check-release`; the helpers are those of
/// `CheckReleaseEndToEndTests`.
extension CheckReleaseEndToEndTests {
    // MARK: - SECURITY.md covers the release

    func test_security_aRowForTheReleaseBesideTheOlderOne_passes() throws {
        let sut = try makeSUT(release: Release(
            version: "1.2.0", previous: "1.1.0", security: Self.securityTable("1.1.x | yes", "1.2.x | yes", "earlier | no")))

        let result = try sut.run(["1.2.0"])

        XCTAssertEqual(result.status, 0, "1.2.x is a supported row: \(result.standardError)")
    }

    func test_security_everyFormOfTheVersionCell_coversTheRelease() throws {
        for cell in ["1.2.x", "1.2.*", "1.x", "1.*", "1.2.X"] {
            let sut = try makeSUT(release: Release(
                version: "1.2.0", previous: "1.1.0", security: Self.securityTable("\(cell) | Yes", "earlier | no")))

            let result = try sut.run(["1.2.0"])

            XCTAssertEqual(result.status, 0, "'\(cell)' covers 1.2.0: \(result.standardError)")
        }
    }

    func test_security_aTableWithoutARowForTheRelease_isStatusOneNamingTheRowToAdd() throws {
        let sut = try makeSUT(release: Release(
            version: "1.2.0", previous: "1.1.0", security: Self.securityTable("1.1.x | yes", "earlier | no")))

        let result = try sut.run(["1.2.0"])

        XCTAssertEqual(result.status, 1, "1.1.x does not cover 1.2.0")
        XCTAssertTrue(result.standardError.contains("SECURITY.md has no row for 1.2.x"),
            "the problem names the line that is missing: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("| 1.2.x | yes |"), "and the row to add: \(result.standardError)")
    }

    func test_security_aRowForTheReleaseThatSaysNo_isStatusOne() throws {
        let sut = try makeSUT(release: Release(
            version: "1.2.0", previous: "1.1.0", security: Self.securityTable("1.2.x | no", "1.1.x | yes")))

        let result = try sut.run(["1.2.0"])

        XCTAssertEqual(result.status, 1, "a covering row that says no is not support")
        XCTAssertTrue(result.standardError.contains("SECURITY.md lists 1.2.x as not supported"),
            "the problem says so: \(result.standardError)")
    }

    func test_security_anOlderRowThatStillSaysYes_isNoProblem() throws {
        let sut = try makeSUT(release: Release(
            version: "1.2.0", previous: "1.1.0", security: Self.securityTable("1.2.x | yes", "1.0.x | yes")))

        let result = try sut.run(["1.2.0"])

        XCTAssertEqual(result.status, 0, "the rule is about the release being covered: \(result.standardError)")
    }

    func test_security_aFileWithoutATable_isStatusTwo() throws {
        let sut = try makeSUT(release: Release(security: "# Security policy\n\nWrite to us about a vulnerability.\n"))

        let result = try sut.run(["1.1.0"])

        XCTAssertEqual(result.status, 2, "a file that cannot be read is never a pass")
        XCTAssertTrue(result.standardError.contains("SECURITY.md has no supported-versions table that check-release can read"),
            "the message says what is missing: \(result.standardError)")
    }

    func test_security_aTableOfOtherColumns_isStatusTwo() throws {
        let sut = try makeSUT(release: Release(security: "| Name | Contact |\n|---|---|\n| a | b |\n"))

        let result = try sut.run(["1.1.0"])

        XCTAssertEqual(result.status, 2, "a table with no version and no yes/no cell is not the table that is read")
    }

    func test_security_aProblemIsListedWithTheOthers() throws {
        let sut = try makeSUT(release: Release(
            version: "1.2.0", previous: "1.1.0", podspec: "1.0.9", security: Self.securityTable("1.1.x | yes")))

        let result = try sut.run(["1.2.0"])

        XCTAssertEqual(result.status, 1, "two problems")
        XCTAssertTrue(result.standardError.contains("the podspec names version '1.0.9'"),
            "the podspec problem is reported: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("SECURITY.md has no row for 1.2.x"),
            "and the SECURITY.md problem in the same run: \(result.standardError)")
    }
}
