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
# Seconds for the catalog command and for each marked line.
RUN_TIMEOUT = 600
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


class Entry:
    def __init__(self, line):
        self.line = line
        self.blocks = []
        self.marked = False
        self.command = None
        # Set when the entry has the two lines and the JSON that a run needs.
        self.words = None
        self.value = None


def named_commands(words, tools):
    """The commands that the words of a line run: <tool> <name>, or Scripts/<name>.sh for devkit."""
    found = []
    for index, word in enumerate(words):
        script = SCRIPT.search(word)
        if script:
            found.append(("devkit", script.group(1)))
        elif word in tools:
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
        for tool, name in named_commands(words, {tool for tool, _ in known}):
            if (tool, name) not in known:
                findings.append(f"{place} line {block.line}: the example names an unknown command '{tool} {name}'")
    return findings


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
    commands = named_commands(words[0], tools)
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


def read_entries(items, known):
    """The entries of the section, the findings, and whether a mark stands where it cannot."""
    entries, findings, entry, misplaced = [], [], None, False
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
        if text == RUN:
            if entry is not None:
                entry.marked = True
            else:
                findings.append(f"README.md line {number}: {RUN} stands outside an entry")
                misplaced = True
        if "</details>" in text:
            if entry is None:
                findings.append(f"README.md line {number}: </details> without an entry")
                continue
            findings += check_entry(entry, tools)
            entries.append(entry)
            entry = None
    if entry is not None:
        findings.append(f"README.md line {entry.line}: <details> is not closed")
    return entries, findings, misplaced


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


def run(words, root):
    """The status, output and last error line of a command, run without a shell; the status is None when it did not end."""
    # Files and not pipes: a child that the command leaves behind cannot hold the check.
    with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
        process = subprocess.Popen(words, cwd=root, stdin=subprocess.DEVNULL, stdout=output, stderr=errors)
        try:
            status = process.wait(timeout=RUN_TIMEOUT)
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
        status, output, last = run(catalog, root)
    except OSError as error:
        raise Refused(f"CLI_CATALOG cannot be run: {error}")
    if status != 0:
        raise Refused(f"CLI_CATALOG ended with status {status}: {last}")
    try:
        value = json.loads(output.decode("utf-8"))
        tool = value["tool"]["name"]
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
        status, output, last = run(entry.words, root)
        if status is None:
            findings.append(f"{where}: its second line did not finish in {RUN_TIMEOUT} seconds")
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
    items, open_block = parse(read(root / "README.md"))
    body = section(items)
    entries, findings, misplaced = read_entries(body, known)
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
    findings += run_marked(entries, local, catalog, root, misplaced)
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("--scripts", required=True)
    parser.add_argument("--expect", action="append", default=[])
    parser.add_argument("--wrapper", action="append", default=[])
    parser.add_argument("--catalog-word", action="append", default=[])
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
