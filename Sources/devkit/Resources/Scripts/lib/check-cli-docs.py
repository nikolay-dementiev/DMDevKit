"""The reader of check-cli-docs.sh: the command line section of a README. The header of that script says what it checks."""

import argparse
import json
import os
from pathlib import Path
import re
import shlex
import sys

BEGIN = "<!-- cli:begin -->"
END = "<!-- cli:end -->"
REFERENCE = "Documentation/CLI.md"
REFERENCE_OF_DEVKIT = "https://github.com/nikolay-dementiev/DMDevKit/blob/main/Documentation/CLI.md"
FENCE = re.compile(r"(`{3,}|~{3,})\s*([^`\s]*)")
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


def parse(text):
    """The lines outside code blocks as (number, text, None), the blocks as (number, None, block)."""
    items, block, fence = [], None, ""
    for number, line in enumerate(text.split("\n"), 1):
        stripped = line.strip()
        if block is None:
            opened = FENCE.match(stripped)
            if opened:
                fence = opened.group(1)
                block = Block(number, opened.group(2))
                items.append((number, None, block))
            else:
                items.append((number, stripped, None))
        elif stripped.startswith(fence) and not stripped.strip(fence[0]):
            block = None
        else:
            block.text.append(line)
    return items, block


def section(items):
    marks = [(index, text) for index, (_, text, _) in enumerate(items) if text in (BEGIN, END)]
    if [text for _, text in marks] != [BEGIN, END]:
        raise Refused(f"README.md needs one line {BEGIN} and, after it, one line {END}")
    return items[marks[0][0] + 1:marks[1][0]]


def named_commands(words):
    """The commands that the words of a line run: devkit <name>, or Scripts/<name>.sh."""
    found = []
    for index, word in enumerate(words):
        script = SCRIPT.search(word)
        if script:
            found.append(("devkit", script.group(1)))
        elif word == "devkit":
            for following in words[index + 1:]:
                if following.startswith("-"):
                    continue
                if not following.startswith("<"):
                    found.append((word, following))
                break
    return found


def unknown_examples(place, block, known):
    findings = []
    for line in block.commands_text():
        try:
            words = shlex.split(line, comments=True)
        except ValueError as error:
            findings.append(f"{place} line {block.line}: an example cannot be read as words ({error})")
            continue
        for tool, name in named_commands(words):
            if (tool, name) not in known:
                findings.append(f"{place} line {block.line}: the example names an unknown command '{tool} {name}'")
    return findings


def check_entry(start, blocks):
    """The command of an entry, or None, and what is wrong with the entry."""
    where = f"README.md line {start}: the entry"
    if not blocks or blocks[0].language != "sh":
        return None, [f"{where} has no sh block first"]
    lines = blocks[0].commands_text()
    if len(lines) not in (1, 2):
        return None, [f"{where}: its sh block has {len(lines)} lines, not one or two"]
    try:
        words = [shlex.split(line) for line in lines]
    except ValueError as error:
        return None, [f"{where}: its sh block cannot be read as words ({error})"]
    commands = named_commands(words[0])
    if not commands:
        return None, [f"{where} names no command: write devkit <name> or Scripts/<name>.sh"]
    command = commands[0]
    where = f"README.md line {start}: the entry for '{' '.join(command)}'"
    if len(lines) == 1:
        extra = [f"{where} has one sh line and another block"] if len(blocks) > 1 else []
        return command, extra
    findings = []
    without = [word for word in words[1] if word != "--json"]
    if "--json" in words[0] or words[1].count("--json") != 1 or without != words[0]:
        findings.append(f"{where}: its second line is not the first with --json added once")
    if len(blocks) != 2 or blocks[1].language != "json":
        return command, findings + [f"{where} has two sh lines and no json block after them as its only other block"]
    try:
        value = json.loads("\n".join(blocks[1].text))
    except ValueError as error:
        return command, findings + [f"{where}: its json block is not one JSON value ({error})"]
    if not isinstance(value, dict) or value.get("command") != command[1]:
        findings.append(f"{where}: the command of its json block is not '{command[1]}'")
    return command, findings


def read_entries(items, known):
    """The entries of the section as (line, command), and the findings."""
    entries, findings, start, blocks = [], [], None, []
    for number, text, block in items:
        if block is not None:
            if start is not None:
                blocks.append(block)
            elif block.language == "sh":
                findings += unknown_examples("README.md", block, known)
            continue
        if text.startswith("<details"):
            if start is not None:
                findings.append(f"README.md line {number}: <details> inside an entry")
            else:
                start, blocks = number, []
        if "</details>" in text:
            if start is None:
                findings.append(f"README.md line {number}: </details> without an entry")
                continue
            command, wrong = check_entry(start, blocks)
            findings += wrong
            if command:
                entries.append((start, command))
            start = None
    if start is not None:
        findings.append(f"README.md line {start}: <details> is not closed")
    return entries, findings


def check_reference(root, headings, known):
    """The findings of the local reference: a heading for each command, and no example of an unknown one."""
    path = root / REFERENCE
    items, open_block = parse(read(path)) if path.is_file() else ([], None)
    findings = []
    for _, _, block in items:
        if block is not None and block.language == "sh":
            findings += unknown_examples(REFERENCE, block, known)
    if open_block is not None:
        findings.append(f"{REFERENCE} line {open_block.line}: a code block is not closed")
    present = {text for _, text, _ in items}
    return findings + [f"{REFERENCE}: no heading '### {name}'" for name in headings if f"### {name}" not in present]


def links(prose, target):
    """Whether the prose has a Markdown link to the target, with or without an anchor."""
    return re.search(r"\]\((\./)?" + re.escape(target) + r"(#[^)\s]*)?\)", prose) is not None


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
    names = options.expect or wrapper_names(options.wrapper, devkit)
    expected = list(dict.fromkeys(("devkit", name) for name in names))
    known = {("devkit", name) for name in devkit} | set(expected)
    root = Path(options.root)
    items, open_block = parse(read(root / "README.md"))
    body = section(items)
    entries, findings = read_entries(body, known)
    if open_block is not None:
        findings.append(f"README.md line {open_block.line}: a code block is not closed")
    seen = set()
    for line, command in entries:
        label = " ".join(command)
        if command not in expected:
            findings.append(f"README.md line {line}: '{label}' is not an expected command")
        elif command in seen:
            findings.append(f"README.md line {line}: a second entry for '{label}'")
        seen.add(command)
    findings += [f"README.md: no entry for '{' '.join(command)}'" for command in expected if command not in seen]
    # With --expect the commands are documented here; the wrappers of a library are documented by DMDevKit.
    headings = [name for _, name in expected] if options.expect else []
    targets = [] if options.expect else [REFERENCE_OF_DEVKIT]
    if headings:
        targets.append(REFERENCE)
        findings += check_reference(root, headings, known)
    prose = "\n".join(text for _, text, _ in body if text is not None)
    findings += [f"README.md: the section does not link {target}" for target in targets if not links(prose, target)]
    return expected, findings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("--scripts", required=True)
    parser.add_argument("--expect", action="append", default=[])
    parser.add_argument("--wrapper", action="append", default=[])
    expected, findings = check(parser.parse_args())
    for finding in findings:
        print(f"check-cli-docs: {finding}", file=sys.stderr)
    if findings:
        return 1
    print(f"check-cli-docs: all {len(expected)} commands are documented.")
    return 0


if __name__ == "__main__":
    # Status 1 means findings, so whatever stops the reader is 2.
    try:
        sys.exit(main())
    except Refused as error:
        print(f"check-cli-docs: {error}", file=sys.stderr)
    except Exception as error:
        print(f"check-cli-docs: the check failed: {error!r}", file=sys.stderr)
    sys.exit(2)
