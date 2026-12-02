import XCTest
import DevKitCore

final class HelpExtractorTests: XCTestCase {
    func test_theLeadingBlockAfterTheShebang_isTheHelp() {
        let script = "#!/bin/bash\n#\n# Checks a thing.\n#\n#   devkit thing [--x]\n\nset -e\necho hi\n"

        XCTAssertEqual(HelpExtractor.text(fromScript: script), "\nChecks a thing.\n\n  devkit thing [--x]\n",
            "the shebang goes, the blank # lines stay as empty lines, the indent after # stays")
    }

    func test_theBlockEndsAtTheFirstLineThatIsNotAComment() {
        let script = "#!/bin/bash\n# one\n# two\nset -e\n# not help\n"

        XCTAssertEqual(HelpExtractor.text(fromScript: script), "one\ntwo\n", "a comment below the code is not help")
    }

    func test_aBlankLineEndsTheBlock() {
        let script = "#!/usr/bin/env python3\n# one\n\n# two\n"

        XCTAssertEqual(HelpExtractor.text(fromScript: script), "one\n", "a blank line is not a comment line")
    }

    func test_aScriptWithoutAShebang_startsAtTheFirstLine() {
        let text = HelpExtractor.text(fromScript: "# one\n# two\ncode\n")
        XCTAssertEqual(text, "one\ntwo\n", "the first line counts when it is a comment")
    }

    func test_aScriptWithNoLeadingComment_hasNoHelp() {
        XCTAssertEqual(HelpExtractor.text(fromScript: "#!/bin/bash\nset -e\n# later\n"), "", "no header, no help")
        XCTAssertEqual(HelpExtractor.text(fromScript: ""), "", "an empty file has none")
    }

    func test_onlyOneSpaceAfterTheHashIsRemoved() {
        XCTAssertEqual(HelpExtractor.text(fromScript: "#!/bin/sh\n#    four\n#no space\n"), "   four\nno space\n",
            "one space after # goes, a line with none is kept as it is")
    }

    func test_aFileWithoutAFinalNewline_isStillRead() {
        XCTAssertEqual(HelpExtractor.text(fromScript: "#!/bin/sh\n# last"), "last\n", "every help line ends with a newline")
    }
}
