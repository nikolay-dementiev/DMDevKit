#!/usr/bin/env python3
"""The result object of `devkit lint`, from the json reporter of SwiftLint.

    lint-result.py <report file> <files linted> [<files analyzed>]

Prints one line: {"files": N, "analyzed": M, "violations": [{"file", "line", "column", "severity", "rule", "message"}]}.
The keys of the rows are those of devkit, frozen with the release: they do not follow a rename in a release of SwiftLint,
which changes this mapping only. "analyzed" is there only when the third argument is. Severity is "error" or "warning". A
report that is not a list of objects is status 2 and prints nothing.
"""
import json
import sys


def row(entry):
    column = entry.get("character")
    return {
        "file": entry["file"],
        "line": entry["line"],
        "column": column if isinstance(column, int) else None,
        "severity": str(entry["severity"]).lower(),
        "rule": entry["rule_id"],
        "message": entry["reason"],
    }


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit("usage: lint-result.py <report file> <files linted> [<files analyzed>]")
    try:
        with open(sys.argv[1], encoding="utf-8") as handle:
            report = json.load(handle)
        if not isinstance(report, list) or not all(isinstance(entry, dict) for entry in report):
            raise ValueError("the report is not a list of objects")
        result = {"files": int(sys.argv[2])}
        if len(sys.argv) == 4:
            result["analyzed"] = int(sys.argv[3])
        result["violations"] = [row(entry) for entry in report]
    except (OSError, ValueError, KeyError) as error:
        print("lint-result: the report of SwiftLint cannot be read: " + repr(error), file=sys.stderr)
        sys.exit(2)
    print(json.dumps(result, separators=(",", ":")))


main()
