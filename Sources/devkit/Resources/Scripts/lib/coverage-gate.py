"""Judge an xccov report against the floor of the coverage gate (called by coverage-gate.sh).

Arguments: verdict file, report, target, floor, source directory, number of file exclusions, the file exclusions, the type
exclusions. Status 0 when it judged, with 'pass' or 'below' written to the verdict file; 2 for anything that is not a
measurement.
"""

import json
import re
import sys
from fractions import Fraction


class NoMeasurement(Exception):
    """The report or the settings do not allow a verdict."""


class Misconfigured(NoMeasurement):
    """A value of devkit.conf is wrong."""


def whole(entry, key):
    value = entry[key]
    if type(value) is not int:
        raise TypeError(f"'{key}' is not a whole number")
    return value


def split_exclusion(text):
    name, separator, why = text.partition("|")
    if not separator or not name or not why:
        raise Misconfigured(f"an exclusion reads '<name>|<why>', not '{text}'")
    return name, why


def target_entry(report, wanted):
    targets = report["targets"]
    matches = [entry for entry in targets if entry["name"].split(".")[0] == wanted]
    if len(matches) != 1:
        names = ", ".join(sorted(entry["name"] for entry in targets))
        raise NoMeasurement(f"the report has {len(matches)} targets named {wanted}, not one. Targets: {names}.")
    return matches[0]


def functions_of(file_entry):
    functions = file_entry.get("functions")
    if not functions:
        if whole(file_entry, "executableLines") > 0:
            raise NoMeasurement(f"the report lists no functions for {file_entry['name']}.")
        return []
    return [(item["name"], whole(item, "executableLines"), whole(item, "coveredLines")) for item in functions]


def exclude_files(files, source_dir, exclusions):
    kept, notes = list(files), []
    for text in exclusions:
        path, why = split_exclusion(text)
        suffix = f"/{source_dir}/{path}"
        gone = [entry for entry in kept if entry["path"].endswith(suffix)]
        if not gone:
            raise NoMeasurement(f"the excluded file {path} is not in the report. Remove its exclusion.")
        kept = [entry for entry in kept if entry not in gone]
        lines = sum(item["executableLines"] for entry in gone for item in entry.get("functions") or [])
        notes.append(f"  left out: {path} ({lines} lines): {why}")
    return kept, notes


def measure(report, wanted, source_dir, file_exclusions, type_exclusions):
    files = target_entry(report, wanted)["files"]
    kept, notes = exclude_files(files, source_dir, file_exclusions)
    patterns = []
    for text in type_exclusions:
        name, why = split_exclusion(text)
        patterns.append((name, why, re.compile(rf"(^|[^A-Za-z0-9_]){re.escape(name)}\.")))
    left_out = {name: [0, 0] for name, _, _ in patterns}

    covered = executable = own_covered = own_executable = 0
    missing = []
    for entry in kept:
        file_covered, file_executable = whole(entry, "coveredLines"), whole(entry, "executableLines")
        here_covered = here_executable = 0
        for name, lines, hit in functions_of(entry):
            match = next((item for item in patterns if item[2].search(name)), None)
            if match:
                left_out[match[0]][0] += 1
                left_out[match[0]][1] += lines
                file_covered -= hit
                file_executable -= lines
                continue
            here_covered += hit
            here_executable += lines
        covered += here_covered
        executable += here_executable
        own_covered += file_covered
        own_executable += file_executable
        if here_executable > here_covered:
            missing.append((entry["name"], here_executable - here_covered, here_executable))

    for name, why, _ in patterns:
        count, lines = left_out[name]
        if not count:
            raise NoMeasurement(f"the excluded type {name} has no function in the report. Remove its exclusion.")
        notes.append(f"  left out: {lines} lines of the functions of {name}: {why}")
    return covered, executable, (own_covered, own_executable), notes, sorted(missing)


def run(arguments):
    """Print the figures and return the verdict, 'pass' or 'below'."""
    report_path, wanted, floor_text, source_dir, count = arguments[:5]
    split = 5 + int(count)
    file_exclusions, type_exclusions = arguments[5:split], arguments[split:]
    with open(report_path, encoding="utf-8") as handle:
        report = json.load(handle)
    covered, executable, own, notes, missing = measure(report, wanted, source_dir, file_exclusions, type_exclusions)
    if executable <= 0:
        raise NoMeasurement(f"{wanted} has no executable lines in the report.")
    floor = Fraction(floor_text)
    percent = 100 * covered / executable
    print(f"coverage-gate: {wanted} {percent:.2f} % of lines ({covered} of {executable}), floor {float(floor):g} %.")
    for line in notes:
        print(line)
    if own != (covered, executable):
        print(f"  the files' own totals say {own[0]} of {own[1]}")
    for name, lines, total in missing:
        print(f"  {name}: {lines} of {total} lines not covered")
    if covered * 100 < floor * executable:
        sys.stdout.flush()
        print(f"coverage-gate: below the floor of {float(floor):g} %.", file=sys.stderr)
        return "below"
    return "pass"


def main():
    try:
        verdict = run(sys.argv[2:])
        with open(sys.argv[1], "w", encoding="utf-8") as handle:
            handle.write(verdict)
        return 0
    except Misconfigured as error:
        print(f"coverage-gate: {error}", file=sys.stderr)
        with open(f"{sys.argv[1]}.kind", "w", encoding="utf-8") as handle:
            handle.write("configuration")
    except NoMeasurement as error:
        print(f"coverage-gate: {error}", file=sys.stderr)
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print(f"coverage-gate: the coverage report has an unexpected form: {error}", file=sys.stderr)
    except Exception as error:  # Whatever else: no verdict.
        print(f"coverage-gate: could not judge the report: {error!r}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
