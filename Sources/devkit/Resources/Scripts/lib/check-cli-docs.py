"""The reader of check-cli-docs.sh: the command line section of a README. The header of that script says what it checks."""

import argparse
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile

BEGIN = "<!-- cli:begin -->"
END = "<!-- cli:end -->"
REFERENCE = "Documentation/CLI.md"
RUN = "<!-- cli:run -->"
# A line that means to be the mark, however it is spelt.
LIKE_RUN = re.compile(r"<!--\s*cli\s*:\s*run", re.IGNORECASE)
# Seconds for the catalog command, and for each marked line.
CATALOG_TIMEOUT = 600
RUN_TIMEOUT = 600
REFERENCE_OF_DEVKIT = "https://github.com/nikolay-dementiev/DMDevKit/blob/main/Documentation/CLI.md"
# A backtick in what follows backticks makes the line inline code, not a fence.
FENCE = re.compile(r"(`{3,}(?!.*`)|~{3,})\s*([^`\s]*)")
# A backslash escape, a comment on one line, or backticks up to the same backticks: the one that starts first wins.
SPANS = re.compile(r"(\\.|<!--.*?-->)|(`+).*?\2")
# The same over the lines of a paragraph, where a link is looked for.
HIDDEN = re.compile(r"(\\.)|(`+)(?:(?!\n\n).)*?\2|<!--(?:(?!\n\n).)*?-->", re.DOTALL)
# A comment behind nothing but blanks and the markers of a quote or of a list may open raw HTML. Whether it does
# depends on the blocks around the line, which this reader does not follow, so only one at the margin is certain.
MAY_OPEN = re.compile(r"(?:[ \t>]|(?:[-*+]|[0-9]{1,9}[.)])[ \t])*<!--")
LEFT_OPEN = ("a comment that does not end on its line must start at the margin: "
    "start it there or close it on its line")
SHELL_MARKS = "();<>|&"
SCRIPT = re.compile(r"(?:^|/)Scripts/([a-z0-9-]+)\.sh$")


class Refused(Exception):
    """The check cannot be made."""


class Block:
    def __init__(self, line, language):
        self.line = line
        self.language = language
        self.text = []

    def commands_text(self):
        """The lines that are not blank, a line that ends in a backslash joined to the next."""
        joined = "\n".join(self.text).replace("\\\n", " ")
        return [line.strip() for line in joined.split("\n") if line.strip()]


def read(path):
    try:
        return path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as error:
        raise Refused(f"{path.name} cannot be read: {error}")


def bare(line):
    """The line without its inline code, where a comment or a mark is only named."""
    return SPANS.sub(lambda found: found.group(1) or "", line)


def open_comment(line):
    """Where the first comment starts that the raw HTML of the line leaves open, or -1."""
    closed = line.rfind("-->")
    return line.find("<!--", closed + 3 if closed >= 0 else 0)


def parse(text):
    """The lines outside code blocks as (number, text, None) and the blocks as (number, None, block), the block that
    is not closed, and the numbers of the lines that leave a comment open where it may not go on.

    Only a comment that starts at the margin goes on over several lines, and what it hides is left out. Another one
    that starts its line, behind blanks or markers, or that follows a comment there, hides no line and its line is
    named. One behind text is text to GitHub unless its paragraph closes it, and it hides no line here. A mark that
    is not closed is kept as it is, so that it is named and hides nothing.
    """
    items, block, fence, hidden, left_open = [], None, "", False, []
    for number, line in enumerate(text.split("\n"), 1):
        stripped = line.strip()
        closing = hidden
        if hidden:
            if "-->" not in stripped:
                continue
            hidden = False
            stripped = stripped.split("-->", 1)[1].strip()
        if block is None:
            opened = FENCE.match(stripped)
            if opened:
                fence = opened.group(1)
                block = Block(number, opened.group(2))
                items.append((number, None, block))
                continue
            start = open_comment(stripped) if closing or MAY_OPEN.match(line) else -1
            if start >= 0:
                if closing or start > 0 or not line.startswith("<!--"):
                    left_open.append(number)
                elif not LIKE_RUN.match(stripped):
                    hidden, stripped = True, ""
            items.append((number, stripped, None))
        elif stripped.startswith(fence) and not stripped.strip(fence[0]):
            block = None
        else:
            block.text.append(line)
    return items, block, left_open


def section(items):
    marks = [(index, text) for index, (_, text, _) in enumerate(items) if text in (BEGIN, END)]
    if [text for _, text in marks] != [BEGIN, END]:
        raise Refused(f"README.md needs one line {BEGIN} and, after it, one line {END}")
    return items[marks[0][0] + 1:marks[1][0]]


class Entry:
    def __init__(self, line):
        self.line = line
        self.blocks = []
        self.marked = False
        self.command = None
        # Set when the entry has the two lines and the JSON that a run needs.
        self.words = None
        self.value = None


def shell_words(line):
    """The words of a line, with the marks of the shell as words of their own. ValueError for an open quote."""
    lexer = shlex.shlex(line, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    return list(lexer)


def named_commands(words, tools, in_entry=False):
    """The commands that the words of a line run: <tool> <name>, or Scripts/<name>.sh for devkit. In the first block
    of an entry a script path behind a command is its argument, unless a mark of the shell stands before it."""
    found = []
    for index, word in enumerate(words):
        script = SCRIPT.search(word)
        if script:
            if not (in_entry and found and words[index - 1][:1] not in SHELL_MARKS):
                found.append(("devkit", script.group(1)))
        elif word in tools:
            for following in words[index + 1:]:
                if following.startswith("-"):
                    continue
                # <name> stands for a command, and a mark of the shell ends the line of one.
                if following[:1] not in SHELL_MARKS:
                    found.append((word, following))
                break
    return found


def unknown_examples(place, block, known, in_entry=False):
    findings = []
    for line in block.commands_text():
        try:
            words = shell_words(line)
        except ValueError as error:
            findings.append(f"{place} line {block.line}: an example cannot be read as words ({error})")
            continue
        for tool, name in named_commands(words, {tool for tool, _ in known}, in_entry):
            if (tool, name) not in known:
                findings.append(f"{place} line {block.line}: the example names an unknown command '{tool} {name}'")
    return list(dict.fromkeys(findings))


def check_entry(entry, tools):
    """What is wrong with the entry. Sets its command, and its words and value when it is sound."""
    start, blocks = entry.line, entry.blocks
    where = f"README.md line {start}: the entry"
    if not blocks or blocks[0].language != "sh":
        return [f"{where} has no sh block first"]
    lines = blocks[0].commands_text()
    if len(lines) not in (1, 2):
        return [f"{where}: its sh block has {len(lines)} lines, not one or two"]
    try:
        words = [shlex.split(line) for line in lines]
    except ValueError as error:
        return [f"{where}: its sh block cannot be read as words ({error})"]
    commands = named_commands(shell_words(lines[0]), tools)
    if not commands:
        return [f"{where} names no command: write devkit <name> or Scripts/<name>.sh"]
    command = entry.command = commands[0]
    where = f"README.md line {start}: the entry for '{' '.join(command)}'"
    if len(lines) == 1:
        return [f"{where} has one sh line and another block"] if len(blocks) > 1 else []
    findings = []
    without = [word for word in words[1] if word != "--json"]
    if "--json" in words[0] or words[1].count("--json") != 1 or without != words[0]:
        findings.append(f"{where}: its second line is not the first with --json added once")
    if len(blocks) != 2 or blocks[1].language != "json":
        return findings + [f"{where} has two sh lines and no json block after them as its only other block"]
    try:
        value = json.loads("\n".join(blocks[1].text))
    except ValueError as error:
        return findings + [f"{where}: its json block is not one JSON value ({error})"]
    if not isinstance(value, dict) or value.get("command") != command[1]:
        findings.append(f"{where}: the command of its json block is not '{command[1]}'")
    if not findings:
        entry.words, entry.value = words[1], value
    return findings


def examples_of(entry, known):
    """The unknown commands in the sh blocks of an entry, apart from its own, which the expected list judges."""
    own = {entry.command} if entry.command else set()
    # Without a command, what is wrong with the first block is already said.
    blocks = entry.blocks if entry.command else entry.blocks[1:]
    return [finding for block in blocks if block.language == "sh"
        for finding in unknown_examples("README.md", block, known | own, block is entry.blocks[0])]


def check_marks(items):
    """The lines that look like the mark and are not one inside an entry of the section."""
    findings, inside, entry = [], False, False
    for number, text, block in items:
        if block is not None:
            continue
        inside = text != END and (inside or text == BEGIN)
        entry = "</details>" not in text and (entry or text.startswith("<details"))
        if LIKE_RUN.search(bare(text)) and not (text == RUN and inside and entry):
            wrong = f"{RUN} stands outside an entry" if text == RUN else f"write the line {RUN} inside an entry"
            findings.append(f"README.md line {number}: a cli:run mark that is not read: {wrong}")
    return findings


def read_entries(items, known):
    """The entries of the section and the findings."""
    entries, findings, entry = [], [], None
    tools = {tool for tool, _ in known}
    for number, text, block in items:
        if block is not None:
            if entry is not None:
                entry.blocks.append(block)
            elif block.language == "sh":
                findings += unknown_examples("README.md", block, known)
            continue
        if text.startswith("<details"):
            if entry is not None:
                findings.append(f"README.md line {number}: <details> inside an entry")
            else:
                entry = Entry(number)
        if text == RUN and entry is not None:
            entry.marked = True
        if "</details>" in text:
            if entry is None:
                findings.append(f"README.md line {number}: </details> without an entry")
                continue
            findings += check_entry(entry, tools)
            findings += examples_of(entry, known)
            entries.append(entry)
            entry = None
    if entry is not None:
        findings.append(f"README.md line {entry.line}: <details> is not closed")
    return entries, findings


def check_reference(root, headings, known):
    """The findings of the local reference: a heading for each command, and no example of an unknown one."""
    path = root / REFERENCE
    items, open_block, left_open = parse(read(path)) if path.is_file() else ([], None, [])
    findings = [f"{REFERENCE} line {number}: {LEFT_OPEN}" for number in left_open]
    for _, _, block in items:
        if block is not None and block.language == "sh":
            findings += unknown_examples(REFERENCE, block, known)
    if open_block is not None:
        findings.append(f"{REFERENCE} line {open_block.line}: a code block is not closed")
    present = {text for _, text, _ in items}
    return findings + [f"{REFERENCE}: no heading '### {name}'" for name in headings if f"### {name}" not in present]


def links(prose, target):
    """Whether the prose has a Markdown link to the target, with or without an anchor."""
    shown = HIDDEN.sub(lambda found: found.group(1) or "", prose)
    return re.search(r"\]\((\./)?" + re.escape(target) + r"(#[^)\s]*)?\)", shown) is not None


def run(words, root, seconds):
    """The status, output and last error line of a command, run without a shell; the status is None when it did not end
    within the seconds, and negative when a signal ended it."""
    # Files and not pipes: a child that the command leaves behind cannot hold the check.
    with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
        process = subprocess.Popen(words, cwd=root, stdin=subprocess.DEVNULL, stdout=output, stderr=errors)
        try:
            status = process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            status = None
        output.seek(0)
        errors.seek(0)
        last = errors.read().decode("utf-8", "replace").strip().split("\n")[-1]
        return status, output.read(), last


def local_commands(catalog, root):
    """The commands (<tool>, <name>) that the catalog command prints."""
    try:
        status, output, last = run(catalog, root, CATALOG_TIMEOUT)
    except OSError as error:
        raise Refused(f"CLI_CATALOG cannot be run: {error}")
    if status is None:
        raise Refused(f"CLI_CATALOG did not finish in {CATALOG_TIMEOUT} seconds")
    if status != 0:
        raise Refused(f"CLI_CATALOG ended with status {status}: {last}")
    try:
        value = json.loads(output.decode("utf-8"))
        tool = value["tool"]["name"]
        if not isinstance(value["commands"], list) or not value["commands"]:
            raise ValueError("commands is not a list with a command")
        names = [command["name"] for command in value["commands"]]
        if not all(isinstance(text, str) and text for text in [tool] + names):
            raise ValueError("a name is not a text")
    except (ValueError, KeyError, TypeError) as error:
        raise Refused(f"CLI_CATALOG printed no catalog with tool.name and commands[].name ({error!r})")
    return [(tool, name) for name in names]


def comparable(value):
    """The value as text without tool.version, which changes with no change of behaviour; true stays apart from 1."""
    if isinstance(value, dict) and isinstance(value.get("tool"), dict):
        value = dict(value, tool={key: item for key, item in value["tool"].items() if key != "version"})
    return json.dumps(value, sort_keys=True)


def run_marked(entries, local, catalog, root, misplaced):
    """The findings of the marked entries. No line runs unless every marked one may."""
    findings, ready = [], []
    prefix = [word for word in catalog if word not in ("--help", "--json")]
    for entry in (entry for entry in entries if entry.marked):
        label = " ".join(entry.command) if entry.command else "the entry"
        where = f"README.md line {entry.line}: '{label}'"
        if entry.command not in local or entry.words is None:
            findings.append(f"{where} is marked cli:run, which is for an entry of two lines for a command of the "
                "local CLI")
        elif entry.words[:len(prefix)] != prefix:
            findings.append(f"{where} is marked cli:run, so its second line must start with: {' '.join(prefix)}")
        else:
            ready.append((where, entry))
    if findings or misplaced:
        return findings
    for where, entry in ready:
        try:
            status, output, last = run(entry.words, root, RUN_TIMEOUT)
        except OSError as error:
            findings.append(f"{where}: its second line cannot be started ({error})")
            continue
        if status is None:
            findings.append(f"{where}: its second line did not finish in {RUN_TIMEOUT} seconds")
            continue
        if status < 0:
            findings.append(f"{where}: its second line ended by signal {-status}")
            continue
        try:
            value = json.loads(output.decode("utf-8"))
        except ValueError:
            findings.append(f"{where}: its second line printed no JSON value (status {status}) {last}".rstrip())
            continue
        if comparable(value) != comparable(entry.value):
            findings.append(f"{where}: its second line prints another JSON value than its json block")
    return findings


def wrapper_names(wrappers, devkit):
    if not wrappers:
        raise Refused("devkit.conf sets no WRAPPERS; list the scripts that forward to devkit, or use --expect")
    names = []
    for wrapper in wrappers:
        if "/" in wrapper or not wrapper.endswith(".sh"):
            raise Refused(f"WRAPPERS entry '{wrapper}' must be a file name that ends in .sh")
        name = wrapper[:-len(".sh")]
        if name not in devkit:
            raise Refused(f"WRAPPERS entry '{wrapper}': devkit has no command '{name}'")
        names.append(name)
    return names


def check(options):
    """The expected commands and the findings."""
    scripts = os.listdir(options.scripts)
    devkit = {os.path.splitext(name)[0] for name in scripts if name.endswith((".sh", ".py"))}
    root = Path(options.root)
    names = options.expect or wrapper_names(options.wrapper, devkit)
    catalog = [] if options.expect else options.catalog_word
    local = local_commands(catalog, root) if catalog else []
    expected = list(dict.fromkeys([("devkit", name) for name in names] + local))
    known = {("devkit", name) for name in devkit} | set(expected)
    items, open_block, left_open = parse(read(root / "README.md"))
    body = section(items)
    entries, findings = read_entries(body, known)
    checked = {number for number, _, _ in body}
    findings += [f"README.md line {number}: {LEFT_OPEN}" for number in left_open if number in checked]
    marks = check_marks(items)
    findings += marks
    if open_block is not None:
        findings.append(f"README.md line {open_block.line}: a code block is not closed")
    seen = set()
    for line, command in ((entry.line, entry.command) for entry in entries if entry.command):
        label = " ".join(command)
        if command not in expected:
            findings.append(f"README.md line {line}: '{label}' is not an expected command")
        elif command in seen:
            findings.append(f"README.md line {line}: a second entry for '{label}'")
        seen.add(command)
    findings += [f"README.md: no entry for '{' '.join(command)}'" for command in expected if command not in seen]
    findings += run_marked(entries, local, catalog, root, bool(marks))
    # With --expect the commands are documented here. In a library DMDevKit documents the wrappers, and the
    # commands of its own tool are here.
    headings = [name for _, name in expected] if options.expect else [" ".join(command) for command in local]
    targets = [] if options.expect else [REFERENCE_OF_DEVKIT]
    if headings:
        targets.append(REFERENCE)
        findings += check_reference(root, headings, known)
    prose = "\n".join(text for _, text, _ in body if text is not None)
    findings += [f"README.md: the section does not link {target}" for target in targets if not links(prose, target)]
    return expected, findings


def say(text):
    """One line for the log, in which the runner reads ##[ as a command wherever it stands."""
    line = text.replace("\r", " ").replace("\n", " ").replace("##[", "## [")
    print(f"check-cli-docs: {line}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("--scripts", required=True)
    parser.add_argument("--expect", action="append", default=[])
    parser.add_argument("--wrapper", action="append", default=[])
    parser.add_argument("--catalog-word", action="append", default=[])
    expected, findings = check(parser.parse_args())
    for finding in findings:
        say(finding)
    if findings:
        return 1
    print(f"check-cli-docs: all {len(expected)} commands are documented.")
    return 0


if __name__ == "__main__":
    # Status 1 means findings, so whatever stops the reader is 2.
    try:
        sys.exit(main())
    except Refused as error:
        say(str(error))
    except Exception as error:
        say(f"the check failed: {error!r}")
    sys.exit(2)
