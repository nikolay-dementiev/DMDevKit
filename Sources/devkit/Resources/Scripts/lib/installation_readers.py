"""The decisions of check-installation on texts: manifest dumps, the README and Package.resolved. No tool is run here."""

import json
import re
from dataclasses import dataclass

from swift_blocks import Reader

APPROVAL = "needs the maintainer's approval and a change of devkit.conf in the same pull request"
ENVIRONMENT = re.compile(r"ProcessInfo|getenv|\.environment\b")
REQUIREMENT = re.compile(r'\.package\(url: "([^"]+)", from: "([^"]+)"\)')
PLATFORM = re.compile(r"\.(iOS|watchOS|macOS|tvOS|visionOS)\(\.v(\d+)(?:_(\d+))?\)")


@dataclass
class Approved:
    """One entry of INSTALL_DEPENDENCIES."""

    identity: str
    url: str
    lower: str
    upper: str
    role: str


def approvals(entries):
    """Read `identity|url|lower|upper|role` entries; ValueError names one that cannot be read."""
    found = []
    for entry in entries:
        parts = entry.split("|")
        if len(parts) != 5 or not all(parts) or parts[4] not in ("runtime", "test"):
            raise ValueError(f"INSTALL_DEPENDENCIES: '{entry}' is not identity|url|lower|upper|runtime or test")
        found.append(Approved(*parts))
    return found


def number(version):
    """A version as integers; a suffix such as -beta is not counted."""
    return tuple(int(part) for part in re.findall(r"\d+", version.split("-")[0])[:3])


def dependency_problems(dependency, approved):
    (kind, items), = dependency.items()
    entry = items[0]
    identity = entry["identity"]
    requirement = entry.get("requirement", {})
    if kind == "sourceControl":
        location = entry["location"]["remote"][0]["urlString"]
        for item in approved:
            wanted = {"range": [{"lowerBound": item.lower, "upperBound": item.upper}]}
            if (identity, location, requirement) == (item.identity, item.url, wanted):
                return []
    problems = [f"dependency '{identity}' is declared: a dependency {APPROVAL}"]
    for by in ("branch", "revision"):
        if by in requirement:
            problems.append(f"dependency '{identity}' is required by {by} {requirement[by][0]}")
    return problems


def target_problems(target):
    name, kind = target["name"], target["type"]
    problems = []
    if target.get("pluginUsages"):
        problems.append(f"target '{name}' uses a plugin: {json.dumps(target['pluginUsages'])}")
    if kind == "plugin":
        problems.append(f"target '{name}' is a plugin: a plugin {APPROVAL}")
    if kind == "binary":
        if target.get("url"):
            problems.append(f"target '{name}' is a binary fetched from {target['url']}: code that is downloaded when the "
                            f"package is resolved {APPROVAL}")
        elif not target.get("path"):
            problems.append(f"binary target '{name}' has neither a url nor a path")
    for setting in target.get("settings", []):
        if "unsafeFlags" in setting["kind"]:
            problems.append(f"target '{name}' passes unsafe flags: {json.dumps(setting['kind']['unsafeFlags'])}")
    return problems


def manifest_problems(file, dump, text, approved):
    """What one manifest file holds that nobody approved, each line beginning with the name of the file."""
    try:
        dependencies, targets = dump["dependencies"], dump["targets"]
        if not isinstance(dependencies, list) or not isinstance(targets, list):
            raise TypeError("dependencies and targets are lists")
        problems = [line for dependency in dependencies for line in dependency_problems(dependency, approved)]
        problems += [line for target in targets for line in target_problems(target)]
    except (KeyError, TypeError, AttributeError, IndexError, ValueError) as error:
        problems = [f"the manifest cannot be read: {error!r}"]
    lines = [f"{file}: {problem}" for problem in problems]
    if ENVIRONMENT.search(text):
        lines.append(f"{file} reads the environment")
    return lines


def readme_manifest(text):
    """The manifest of the README as ((block, url, version), None), or (None, finding)."""
    reader = Reader()
    reader.markdown("README.md", text.split("\n"))
    blocks = [block.text for block in reader.blocks if "Package(" in block.text]
    if len(blocks) != 1:
        return None, f"README.md has {len(blocks)} package manifests; it must have one"
    found = REQUIREMENT.findall(blocks[0])
    if len(found) != 1:
        return None, "the manifest of README.md does not ask for the package with url: and from:"
    return (blocks[0],) + found[0], None


def requirement_problems(url, version, expected, newest):
    """The URL and the version the README asks for, against INSTALL_URL and the newest release (may be empty)."""
    problems = []
    if url != expected:
        problems.append(f"README.md installs from {url}, the repository of the package is {expected}")
    if newest and version != newest:
        problems.append(f"README.md asks for version {version}, the newest release heading of CHANGELOG.md is {newest}")
    return problems


def recount_problems(held, wanted):
    """The files the tag of the copy holds against the tracked files that were to be in it."""
    if held != wanted:
        return [f"the tagged copy holds {held} of the {wanted} tracked files of the package"]
    return []


def about_the_manifest(output):
    """Whether an error of `dump-package` is about the manifest, and not about the machine."""
    return any("error:" in line and ("Package" in line or "manifest" in line.lower()) for line in output.splitlines())


def platform_problems(block, platforms):
    """The platforms of the README against those of the package (name in lower case -> version)."""
    declared = PLATFORM.findall(block)
    if not declared:
        return ["the manifest of README.md declares no platform"]
    problems = []
    for name, major, minor in declared:
        have = platforms.get(name.lower())
        version = f"{major}.{minor or 0}"
        if have is None:
            problems.append(f"README.md's manifest declares {name}, a platform the package does not declare")
        elif (number(version) + (0,))[:2] < (number(have) + (0,))[:2]:
            problems.append(f"README.md's manifest declares {name} {version}, the package needs {name} {have}")
    return problems


def described(pin):
    state = pin.get("state", {})
    return (f"  {pin.get('identity')} ({pin.get('kind')}, {state.get('version') or state.get('revision')}, "
            f"{pin.get('location')})")


def approved_pin(pin, item):
    version = pin.get("state", {}).get("version")
    return (pin.get("kind") == "remoteSourceControl" and pin.get("location") == item.url and version is not None
            and number(item.lower) <= number(version) < number(item.upper))


def pin_problems(text, copy, approved):
    """The pins of the consumer: the tagged copy and each approved runtime dependency once, and nothing else."""
    try:
        resolved = json.loads(text)
        pins = resolved["pins"]
        if resolved["version"] not in (2, 3) or not all(isinstance(pin, dict) for pin in pins):
            raise TypeError("format")
    except (ValueError, KeyError, TypeError):
        return ["Package.resolved is not of format version 2 or 3 with a list of pins, and only those are read"]
    problems = []

    def once(identity, what):
        count = sum(1 for pin in pins if pin.get("identity") == identity)
        if count == 0:
            problems.append(f"{what} is not among the resolved packages")
        elif count > 1:
            problems.append(f"{what} is pinned {count} times")

    once(copy.lower(), f"{copy}, the tagged copy,")
    runtime = {item.identity: item for item in approved if item.role == "runtime"}
    for identity in runtime:
        once(identity, f"{identity}, an approved dependency of the package,")
    others = [pin for pin in pins if pin.get("identity") != copy.lower()
              and not (pin.get("identity") in runtime and approved_pin(pin, runtime[pin.get("identity")]))]
    if others:
        problems.append("the consumer of README.md's manifest does not resolve this package and the approved dependencies "
                        "only:\n" + "\n".join(described(pin) for pin in others))
    return problems
