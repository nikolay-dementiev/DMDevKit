import XCTest
import Foundation
import Markdown
import DevKitContract
import DevKitCore

/// The generated part of the reference is read by a CommonMark parser, not compared with a text that the code itself
/// produced: each command is one `###` section, and the only code blocks are the `text` fences that the generator writes
/// for indented lines.
final class HelpMarkdownStructureTests: XCTestCase {
    func test_everyCommandIsOneHeading_andTheOnlyCodeBlocksAreTextFences() throws {
        let part = HelpMarkdown.commandsPart(entries: [
            entry("plain", help: "Does a thing.\n\n  devkit plain --flag\n\nMore prose.\n"),
            entry("lists", help: "Options:\n\n- one\n- two\n\nSteps:\n\n1. first\n2. second\n"),
            entry("marks", help: "Options:\n\n- one\n- - -\n- two\n")
        ])

        let document = Document(parsing: part)
        var walker = StructureWalker()
        walker.visit(document)

        XCTAssertEqual(walker.headings, ["plain", "lists", "marks"], "one ### heading for each command, in order")
        XCTAssertEqual(walker.codeLanguages, ["text"],
            "the only code block is the fence of the indented line, with the language text")
        XCTAssertEqual(walker.thematicBreaks, 0, "a line of only marks is no rule")
    }

    func test_aLineOfOnlyMarksInsideAList_isNotAListItemNorARule() throws {
        let part = HelpMarkdown.commandsPart(entries: [entry("marks", help: "Options:\n\n- one\n- - -\n- two\n")])

        var walker = StructureWalker()
        walker.visit(Document(parsing: part))

        XCTAssertEqual(walker.thematicBreaks, 0, "the line does not become a rule")
        XCTAssertEqual(walker.listItems, 2, "the items are 'one' (with the line as text) and 'two', not three")
    }

    func test_aCodeSpanDoesNotCrossALineThatOpensABlock() throws {
        let part = HelpMarkdown.commandsPart(entries: [entry("span", help: "Runs `a\n~~~\nb` here.\n")])

        var walker = StructureWalker()
        walker.visit(Document(parsing: part))

        XCTAssertEqual(walker.codeLanguages, [], "the line of tildes does not open a fenced block")
        XCTAssertEqual(walker.headings, ["span"], "one heading")
    }

    // MARK: - Helpers

    private func entry(_ name: String, help: String) -> CatalogEntry {
        CatalogEntry(name: name, summary: "Do the \(name) work", interpreter: .bash, help: help)
    }

    private struct StructureWalker: MarkupWalker {
        var headings: [String] = []
        var codeLanguages: [String] = []
        var thematicBreaks = 0
        var listItems = 0

        mutating func visitHeading(_ heading: Heading) {
            if heading.level == 3 { headings.append(heading.plainText) }
            descendInto(heading)
        }

        mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
            codeLanguages.append(codeBlock.language ?? "")
        }

        mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
            thematicBreaks += 1
        }

        mutating func visitListItem(_ listItem: ListItem) {
            listItems += 1
            descendInto(listItem)
        }
    }
}
