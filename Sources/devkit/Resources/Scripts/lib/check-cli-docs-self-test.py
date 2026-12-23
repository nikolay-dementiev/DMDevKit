"""The cases of `check-cli-docs --self-test`, which Scripts/check-cli-docs.sh starts with the folder of the resources.

Each case runs `run.sh check-cli-docs` in a repository that the self-test makes, so what is proved is the command as a
job runs it, with the files of that repository only.

Output: one `ok: <case>` or `FAIL: <case>` line for each case, then the count. Status 0 all passed, 1 a case failed, 2
the self-test could not run to its end.
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

BEGIN = "<!-- cli:begin -->\n"
END = "<!-- cli:end -->\n"
OF_DEVKIT = "https://github.com/nikolay-dementiev/DMDevKit/blob/main/Documentation/CLI.md"
LINT = "<details>\n<summary>lint</summary>\n\n```sh\nScripts/lint.sh\n```\n\n</details>\n"
JSON = '```json\n{"command": "count-tests"}\n```\n'
COUNT = ("<details>\n<summary>count</summary>\n\n```sh\ndevkit count-tests out\ndevkit count-tests --json out\n```\n\n"
    + JSON + "\n</details>\n")
README = f"# Lib\n\n{BEGIN}> [Reference]({OF_DEVKIT})\n\n{LINT}{COUNT}{END}"
CONF = "DEVKIT_CONF_VERSION=1\nWRAPPERS=(lint.sh count-tests.sh)\n"
LIBRARY = {"README.md": README, "devkit.conf": CONF}

# The two files of a repository that documents the commands itself, checked with --expect.
EXPECT = ["--expect", "lint", "count-tests"]
OWN = {"README.md": README.replace(OF_DEVKIT, "Documentation/CLI.md"),
    "Documentation/CLI.md": "### lint\n\n### count-tests\n"}

# A library with a tool of its own, which logs each call: the catalog, then what the marked line prints.
TOOL = ('shift\necho "$@" >> Tools/calls.log\n'
    'if [ "$1" = --help ]; then cat Tools/catalog.json; else cat Tools/out.json; fi\n')
CATALOG = '{"tool": {"name": "mytool"}, "commands": [{"name": "run"}]}'
OUTPUT = '{"command": "run", "tool": {"name": "mytool", "version": "VERSION"}, "ok": true}'
MARKED = ("<details>\n<summary>run</summary>\n\n<!-- cli:run -->\n```sh\nsh Tools/tool.sh mytool run\n"
    "sh Tools/tool.sh mytool --json run\n```\n\n```json\n" + OUTPUT.replace("VERSION", "1") + "\n```\n\n</details>\n")
MARK = "<!-- cli:run -->\n"
LOCAL = {
    "README.md": README.replace(END, "[Local](Documentation/CLI.md)\n\n" + MARKED + END),
    "devkit.conf": CONF + "CLI_CATALOG=(sh Tools/tool.sh mytool --help --json)\n",
    "Documentation/CLI.md": "### mytool run\n",
    "Tools/tool.sh": TOOL,
    "Tools/catalog.json": CATALOG,
    "Tools/out.json": OUTPUT.replace("VERSION", "2"),
}


def change(files, path, old, new):
    """The files with one text of one file replaced. A text that is not there is a broken case."""
    if old not in files[path]:
        raise ValueError(f"the self-test looks for {old!r} in {path}")
    return dict(files, **{path: files[path].replace(old, new, 1)})


def readme(old, new, files=LIBRARY):
    return change(files, "README.md", old, new)


def library_cases():
    """(name, files, arguments, status, text of the output, calls of the local tool or None)."""
    wrong_shape = [
        ("an entry with no sh block first is named", "```sh\nScripts/lint.sh\n```\n", "", "has no sh block first"),
        ("an sh block of three lines is named", "Scripts/lint.sh\n", "Scripts/lint.sh\n" * 3, "has 3 lines"),
        ("an sh block that cannot be split into words is named", "Scripts/lint.sh\n", "Scripts/lint.sh '\n",
            "cannot be read as words"),
        ("an entry that names no command is named", "Scripts/lint.sh\n", "make lint\n", "names no command"),
        ("a one line entry with another block is named", "Scripts/lint.sh\n```\n", "Scripts/lint.sh\n```\n" + JSON,
            "has one sh line and another block"),
        ("a second line that differs by more than --json is named", "--json out", "--json other",
            "its second line is not the first with --json added once"),
        ("two lines with no json block are named", JSON, "", "has two sh lines and no json block"),
        ("a json block that is not JSON is named", '"count-tests"}', '"count-tests"', "is not one JSON value"),
        ("a json block of another command is named", '"count-tests"}', '"lint"}',
            "the command of its json block is not 'count-tests'"),
        ("an example of an unknown command is named", END, "```sh\ndevkit nothing\n```\n" + END,
            "the example names an unknown command 'devkit nothing'"),
        ("a code block that is not closed is named", END, END + "```sh\n", "a code block is not closed"),
        ("an entry that is not closed is named", "</details>\n" + END, END, "<details> is not closed"),
        ("a details element inside an entry is named", LINT, "<details>\n" + LINT, "<details> inside an entry"),
        ("a closing details line with no entry is named", END, "</details>\n" + END, "</details> without an entry"),
        ("a section without the link to the reference of DMDevKit is named", "/blob/main/", "/blob/1.0.0/",
            "the section does not link " + OF_DEVKIT),
        ("an unknown command inside an entry is named", "Scripts/lint.sh\n", "Scripts/lint.sh && devkit nothing\n",
            "unknown command 'devkit nothing'"),
        ("a command beside the marks of the shell is read", END, "```sh\nX=$(devkit nothing); true\n```\n" + END,
            "unknown command 'devkit nothing'"),
        ("a comment around an entry is named", LINT, "<!--\n" + LINT + "-->\n", "a comment must end on its line"),
    ]
    cases = [
        ("a section that lists every wrapper passes", LIBRARY, [], 0, "all 2 commands are documented.", None),
        ("a wrapper with no entry is named", change(LIBRARY, "devkit.conf", "lint.sh", "lint.sh check-api.sh"), [], 1,
            "no entry for 'devkit check-api'", None),
        ("an entry for another command is named", readme("Scripts/lint.sh", "Scripts/linted.sh"), [], 1,
            "'devkit linted' is not an expected command", None),
        ("a second entry is named", readme(END, LINT + END), [], 1, "a second entry for 'devkit lint'", None),
    ]
    cases += [(name, readme(old, new), [], 1, text, None) for name, old, new, text in wrong_shape]
    cases.append(("a line that starts with inline code opens no code block", readme(END, "```x``` runs.\n" + END), [], 0,
        "all 2 commands are documented.", None))
    cases += [
        ("an open comment behind a list marker is named", readme(LINT, "- <!--\n" + LINT + "-->\n"), [], 1,
            "a comment must end on its line", None),
        ("an opener in the middle of a line hides nothing",
            readme(END, "Type <!-- here.\n\n```sh\ndevkit nothing\n```\n\n-->\n" + END), [], 1,
            "unknown command 'devkit nothing'", None),
        ("a backtick in a closed comment hides nothing", readme(BEGIN, "<!-- a ` b --> `x`\n\n" + BEGIN), [], 0,
            "all 2 commands are documented.", None),
        ("a script path behind a command is an argument",
            readme("Scripts/lint.sh\n", "Scripts/lint.sh --config Scripts/my-config.sh\n"), [], 0,
            "all 2 commands are documented.", None),
    ]
    refused = [
        ("a README without the markers is status 2", dict(LIBRARY, **{"README.md": "# Lib\n"}), "<!-- cli:begin -->"),
        ("a second end marker is status 2", readme(END, END + END), "<!-- cli:end -->"),
        ("a missing README is status 2", {"devkit.conf": CONF}, "README.md"),
        ("no WRAPPERS is status 2", {"README.md": README}, "WRAPPERS"),
        ("a WRAPPERS entry without .sh is status 2", change(LIBRARY, "devkit.conf", "lint.sh", "lint"),
            "WRAPPERS entry 'lint'"),
        ("a wrapper of a command devkit does not have is status 2",
            change(LIBRARY, "devkit.conf", "lint.sh", "other.sh"), "no command 'other'"),
        ("a refused devkit.conf is status 2", change(LIBRARY, "devkit.conf", "WRAPPERS", "BOGUS=1\nWRAPPERS"), "BOGUS"),
        ("a devkit.conf with a command that fails is status 2",
            change(LIBRARY, "devkit.conf", "WRAPPERS", "false\nWRAPPERS"), "devkit.conf did not load"),
        ("a devkit.conf that ends the shell is status 2",
            change(LIBRARY, "devkit.conf", "WRAPPERS", "exit 0\nWRAPPERS"), "devkit.conf did not load"),
    ]
    cases += [(name, files, [], 2, text, None) for name, files, text in refused]
    return cases + [("a wrong argument is status 2", LIBRARY, ["--bogus"], 2, "usage:", None)]


def other_cases():
    """The cases of --expect and of a library with a tool of its own, as library_cases."""
    reference = "Documentation/CLI.md"
    extra = change(LOCAL, "Tools/catalog.json", '{"name": "run"}', '{"name": "run"}, {"name": "extra"}')
    refused_marks = [
        ("a mark outside an entry is named, and nothing runs", END, "<!-- cli:run -->\n" + END,
            "stands outside an entry"),
        ("a mark on a devkit entry is named, and nothing runs", "<summary>lint</summary>\n",
            "<summary>lint</summary>\n<!-- cli:run -->\n", "which is for an entry of two lines"),
        ("a marked line with other first words is named, and nothing runs",
            "sh Tools/tool.sh mytool run\nsh Tools/tool.sh mytool --json run",
            "sh Tools/x.sh mytool run\nsh Tools/x.sh mytool --json run", "must start with"),
    ]
    cases = [
        ("--expect checks the README and the reference", OWN, EXPECT, 0, "all 2 commands are documented.", None),
        ("a name with no heading is named", change(OWN, reference, "### count-tests", ""), EXPECT, 1,
            "no heading '### count-tests'", None),
        ("a section without the link to the reference is named", readme(f"({reference})", "(Other.md)", OWN), EXPECT, 1,
            "the section does not link " + reference, None),
        ("an example of the reference with an unknown command is named",
            change(OWN, reference, "### lint\n", "### lint\n\n```sh\ndevkit nothing\n```\n"), EXPECT, 1,
            "unknown command 'devkit nothing'", None),
        ("the commands of the catalog are documented, and a marked example runs", LOCAL, [], 0,
            "all 3 commands are documented.", 2),
        ("a command of the catalog with no entry is named", extra, [], 1, "no entry for 'mytool extra'", 2),
        ("a command of the catalog with no heading is named", extra, [], 1, "no heading '### mytool extra'", 2),
        ("another JSON value is named", change(LOCAL, "Tools/out.json", "true", "false"), [], 1,
            "prints another JSON value", 2),
        ("a marked line that prints no JSON is named", change(LOCAL, "Tools/out.json", "true}", "true"), [], 1,
            "printed no JSON value", 2),
        ("a catalog command that fails is status 2", change(LOCAL, "Tools/tool.sh", "shift\n", "exit 3\n"), [], 2,
            "ended with status 3", 0),
        ("output that is no catalog is status 2", change(LOCAL, "Tools/catalog.json", CATALOG, "{}"), [], 2,
            "printed no catalog", 1),
        ("--expect reads no catalog and runs nothing", LOCAL, EXPECT, 1, "which is for an entry of two lines", 0),
        ("a mark with another spelling is named, and nothing runs", readme(MARK, "<!--cli:run-->\n", LOCAL), [], 1,
            "a cli:run mark", 1),
        ("a catalog with no command is status 2", change(LOCAL, "Tools/catalog.json", '[{"name": "run"}]', "[]"), [], 2,
            "printed no catalog", 1),
        ("a marked line that a signal ends is named",
            change(LOCAL, "Tools/tool.sh", "cat Tools/out.json; fi", "cat Tools/out.json; kill -KILL $$; fi"), [], 1,
            "ended by signal 9", 2),
    ]
    return cases + [(name, readme(old, new, LOCAL), [], 1, text, 1) for name, old, new, text in refused_marks]


def run_case(folder, command, files, arguments, environment):
    """The finished command in a new repository with these files, and the number of calls of the local tool."""
    subprocess.run(["git", "init", "-q", str(folder)], env=environment, check=True, stdin=subprocess.DEVNULL)
    for path, content in files.items():
        (folder / path).parent.mkdir(parents=True, exist_ok=True)
        (folder / path).write_text(content, encoding="utf-8")
    done = subprocess.run([str(command), "check-cli-docs"] + arguments, cwd=folder, env=environment, timeout=120,
        stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace")
    log = folder / "Tools/calls.log"
    return done, len(log.read_text(encoding="utf-8").splitlines()) if log.exists() else 0


def short_timeout(resources, folder):
    """A copy of the resources in which a marked line has two seconds."""
    shutil.copytree(resources, folder)
    reader = folder / "Scripts/lib/check-cli-docs.py"
    source = reader.read_text(encoding="utf-8")
    if "RUN_TIMEOUT = 600\n" not in source:
        raise ValueError("the self-test finds no RUN_TIMEOUT to shorten")
    reader.write_text(source.replace("RUN_TIMEOUT = 600\n", "RUN_TIMEOUT = 2\n"), encoding="utf-8")
    return folder / "run.sh"


class CaseNameError(Exception):
    """A name that no case has, or that two cases have: status 2, said in plain words."""


def self_test(resources, scratch, only=None):
    # The variables of a git hook would aim git init at the repository of the caller.
    local = subprocess.run(["git", "rev-parse", "--local-env-vars"], check=True, capture_output=True, text=True)
    environment = {key: value for key, value in os.environ.items() if key not in local.stdout.split()}
    slow = change(LOCAL, "Tools/tool.sh", "cat Tools/out.json", "exec sleep 30")
    cases = [(resources / "run.sh",) + case for case in library_cases() + other_cases()]
    cases.append((short_timeout(resources, scratch / "resources"), "a marked line that does not end is named", slow, [],
        1, "did not finish in 2 seconds", 2))
    names = [case[1] for case in cases]
    for name in names:
        if names.count(name) > 1:
            raise CaseNameError(f"check-cli-docs: two cases are named '{name}'")
    if only is not None:
        cases = [case for case in cases if case[1] == only]
        if not cases:
            raise CaseNameError(f"check-cli-docs: no case named '{only}'")
    failed = 0
    for number, (command, name, files, arguments, status, text, calls) in enumerate(cases):
        done, called = run_case(scratch / str(number), command, files, arguments, environment)
        output = done.stdout if status == 0 else done.stderr
        if done.returncode == status and text in output and calls in (None, called):
            print(f"ok: {name}", flush=True)
            continue
        failed += 1
        print(f"FAIL: {name}\n  expected: status {status}, '{text}', calls {calls}\n  actual:   status "
            f"{done.returncode}, calls {called}: {(done.stdout + done.stderr).strip()}", file=sys.stderr, flush=True)
    if failed:
        print(f"check-cli-docs: {failed} of {len(cases)} cases failed.", file=sys.stderr)
        return 1
    print(f"check-cli-docs: all {len(cases)} cases passed.")
    return 0


if __name__ == "__main__":
    # Status 1 means a failed case, so whatever stops the self-test is 2.
    try:
        with tempfile.TemporaryDirectory(prefix="check-cli-docs-self-test.") as directory:
            sys.exit(self_test(Path(sys.argv[1]), Path(directory), sys.argv[2] if len(sys.argv) > 2 else None))
    except CaseNameError as error:
        print(error, file=sys.stderr)
        sys.exit(2)
    except Exception as error:
        print(f"check-cli-docs: the self-test could not run to its end: {error!r}", file=sys.stderr)
        sys.exit(2)
