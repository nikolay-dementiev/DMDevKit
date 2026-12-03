import XCTest
import DevKitCore

final class InvocationParserTests: XCTestCase {
    func test_optionsBeforeTheCommand_areDevkitsOwn() {
        let invocation = InvocationParser.parse(["--json", "lint", "--analyze", "x.log"])

        XCTAssertEqual(invocation.options, DevKitOptions(json: true, help: false), "--json before the command is read by devkit")
        XCTAssertEqual(invocation.command, "lint", "the first word that is not an option is the command")
        XCTAssertEqual(invocation.arguments, ["--analyze", "x.log"], "the script gets the rest unchanged")
    }

    func test_optionsAtTheStartOfTheArguments_areDevkitsOwn() {
        let invocation = InvocationParser.parse(["lint", "--json", "--analyze", "x.log"])

        XCTAssertEqual(invocation.options, DevKitOptions(json: true, help: false), "--json at the start of the arguments is read")
        XCTAssertEqual(invocation.command, "lint", "the command is the first word")
        XCTAssertEqual(invocation.arguments, ["--analyze", "x.log"], "the options are not passed on")
    }

    func test_optionsOnBothSides_inAnyOrder_areAllRead() {
        let invocation = InvocationParser.parse(["--help", "lint", "--json"])

        XCTAssertEqual(invocation.options, DevKitOptions(json: true, help: true), "both options are read from both places")
        XCTAssertEqual(invocation.command, "lint", "the command stays")
        XCTAssertEqual(invocation.arguments, [], "nothing is left for the script")
    }

    func test_aLaterJson_goesToTheScript() {
        let invocation = InvocationParser.parse(["ci-changes", "--classify", "--json", "pull_request"])

        XCTAssertEqual(
            invocation.options, DevKitOptions(json: false, help: false), "an option behind a script argument is the script's")
        XCTAssertEqual(invocation.arguments, ["--classify", "--json", "pull_request"], "the script gets it unchanged")
    }

    func test_aHelpBehindAScriptArgument_goesToTheScript() {
        let invocation = InvocationParser.parse(["lint", "--analyze", "--help"])

        XCTAssertFalse(invocation.options.help, "--help is read only at the start of the arguments")
        XCTAssertEqual(invocation.arguments, ["--analyze", "--help"], "the script gets both words")
    }

    func test_endMarkerAfterTheCommand_endsTheOptionsAndIsConsumed() {
        let invocation = InvocationParser.parse(["ci-changes", "--", "--json", "x"])

        XCTAssertEqual(invocation.options, DevKitOptions(json: false, help: false), "after -- nothing is devkit's")
        XCTAssertEqual(invocation.arguments, ["--json", "x"], "the marker is consumed and the rest goes to the script")
    }

    func test_endMarkerAfterAnOption_stillEndsTheOptions() {
        let invocation = InvocationParser.parse(["ci-changes", "--json", "--", "--json"])

        XCTAssertTrue(invocation.options.json, "the option before the marker counts")
        XCTAssertEqual(invocation.arguments, ["--json"], "the one behind the marker goes to the script")
    }

    func test_endMarkerBeforeTheCommand_endsTheOptionsForTheCommandToo() {
        let invocation = InvocationParser.parse(["--", "lint", "--json"])

        XCTAssertEqual(invocation.command, "lint", "the word behind the marker is the command")
        XCTAssertFalse(invocation.options.json, "-- ends devkit's options for good")
        XCTAssertEqual(invocation.arguments, ["--json"], "the script gets --json")
    }

    func test_aSecondEndMarker_goesToTheScript() {
        let invocation = InvocationParser.parse(["lint", "--", "--"])

        XCTAssertEqual(invocation.arguments, ["--"], "only the first marker is consumed")
    }

    func test_onlyOptions_haveNoCommand() {
        let invocation = InvocationParser.parse(["--help", "--json"])

        XCTAssertNil(invocation.command, "no word that is not an option")
        XCTAssertEqual(invocation.options, DevKitOptions(json: true, help: true), "both options are read")
    }

    func test_noArguments_haveNoCommandAndNoOptions() {
        let invocation = InvocationParser.parse([])

        XCTAssertNil(invocation.command, "nothing was given")
        XCTAssertEqual(invocation.options, DevKitOptions(json: false, help: false), "no option")
        XCTAssertEqual(invocation.arguments, [], "no arguments")
    }

    func test_aWordLikeAnOption_thatIsNotOne_isTheCommand() {
        let invocation = InvocationParser.parse(["--version", "--json"])

        XCTAssertEqual(invocation.command, "--version", "only --json, --help and -- are devkit's options")
        XCTAssertTrue(invocation.options.json, "--json behind the command word is at the start of its arguments")
    }

    func test_markdown_isReadAsAnOptionInBothPlaces() {
        let before = InvocationParser.parse(["--help", "--markdown"])
        let after = InvocationParser.parse(["lint", "--markdown", "--help"])

        XCTAssertEqual(before.options, DevKitOptions(json: false, help: true, markdown: true), "both before any command")
        XCTAssertNil(before.command, "no command")
        XCTAssertTrue(after.options.markdown, "at the start of the arguments of a command")
        XCTAssertEqual(after.arguments, [], "and not passed on")
    }

    func test_aLaterMarkdown_goesToTheScript() {
        let invocation = InvocationParser.parse(["lint", "--analyze", "--markdown"])

        XCTAssertFalse(invocation.options.markdown, "behind a script argument it is the script's")
        XCTAssertEqual(invocation.arguments, ["--analyze", "--markdown"], "the script gets it unchanged")
    }
}
