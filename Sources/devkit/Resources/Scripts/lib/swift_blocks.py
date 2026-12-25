"""The Swift code blocks of Markdown documents and of the /// comments of Swift sources.

A block starts at a line that is, trimmed, exactly ```swift and ends at the next line that is exactly ```. A Swift fence
written any other way is a finding, because it would be shown as Swift and never compiled.
"""

import re
from dataclasses import dataclass

OPEN = "```swift"
CLOSE = "```"
ODD_FENCE = re.compile(r"(```|~~~)\s*swift", re.IGNORECASE)
DOC_LINE = re.compile(r"^\s*/// ?(.*)$")
BAD_SHAPE = "write a Swift block's fence as ```swift on a line of its own"


@dataclass
class Block:
    """One block: the file, the line its first line of code is on, and the text."""

    path: str
    line: int
    text: str


class Reader:
    """Collects the blocks and the findings of the files it is given."""

    def __init__(self):
        self.blocks = []
        self.findings = []
        self._open = None
        self._lines = []

    def markdown(self, path, lines):
        """Read a Markdown file."""
        for number, line in enumerate(lines, 1):
            self._read(path, number, line)
        if self._open is not None:
            self.findings.append(f"{path}: the Swift block that starts on line {self._open} is not closed")
        self._open = None

    def doc_comments(self, path, lines):
        """Read the /// comments of a Swift source; a fence anywhere else is a finding."""
        for number, line in enumerate(lines, 1):
            found = DOC_LINE.match(line)
            if found:
                self._read(path, number, found.group(1))
                continue
            if self._open is not None:
                self._unclosed_doc_comment(path)
            if ODD_FENCE.search(line):
                self.findings.append(f"{path}:{number}: a Swift block outside a /// comment is not compiled")
        if self._open is not None:
            self._unclosed_doc_comment(path)

    def _unclosed_doc_comment(self, path):
        self.findings.append(f"{path}:{self._open}: the Swift block of this doc comment is not closed")
        self._open = None

    def _read(self, path, number, line):
        stripped = line.strip()
        if self._open is not None:
            if stripped == CLOSE:
                self.blocks.append(Block(path, self._open + 1, "\n".join(self._lines) + "\n"))
                self._open = None
            else:
                self._lines.append(line)
        elif stripped == OPEN:
            self._open, self._lines = number, []
        elif ODD_FENCE.search(line):
            self.findings.append(f"{path}:{number}: {BAD_SHAPE}")
