"""The work of check-snippets.sh: read the blocks of the repository and judge them.

Arguments: verdict file, repository root, module, the Swift language modes (as "5 6"), reason file. Status 0 when it judged, with
'clean' or 'finding' written to the verdict file; 2 when it could not judge, with why in the reason file.
"""

import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from snippet_build import Build, CouldNotCheck, Misconfigured  # noqa: E402
from swift_blocks import Reader  # noqa: E402


def tracked_files(root):
    listing = subprocess.run(["git", "-C", root, "ls-files", "-z", "--", "*.md", "Sources/*.swift"],
                             capture_output=True, check=False)
    if listing.returncode != 0:
        raise CouldNotCheck(f"git could not list the files: {listing.stderr.decode(errors='replace').strip()}")
    return [name.decode("utf-8", errors="surrogateescape") for name in listing.stdout.split(b"\0") if name]


def read_blocks(root):
    reader = Reader()
    for path in tracked_files(root):
        with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
            lines = handle.read().split("\n")
        if path.endswith(".md"):
            reader.markdown(path, lines)
        else:
            reader.doc_comments(path, lines)
    return reader


def judge(root, module, modes):
    """Return 'clean' or 'finding'."""
    reader = read_blocks(root)
    for finding in reader.findings:
        print(f"check-snippets: {finding}", file=sys.stderr)
    if reader.findings:
        return "finding"
    if not reader.blocks:
        raise CouldNotCheck("the documentation has no Swift block.")
    return Build(root, module, modes).judge(reader.blocks)


def main():
    try:
        verdict_file, root, module, modes, reason_file = sys.argv[1:6]
        verdict = judge(root, module, modes.split())
        with open(verdict_file, "w", encoding="utf-8") as handle:
            handle.write(verdict)
        return 0
    except Misconfigured as error:
        reason = str(error)
        with open(f"{sys.argv[5]}.kind", "w", encoding="utf-8") as handle:
            handle.write("configuration")
    except CouldNotCheck as error:
        reason = str(error)
    except Exception as error:  # Whatever else: nothing was judged.
        reason = f"could not check: {error!r}"
    print(f"check-snippets: {reason}", file=sys.stderr)
    with open(sys.argv[5], "w", encoding="utf-8") as handle:
        handle.write(reason)
    return 2


if __name__ == "__main__":
    sys.exit(main())
