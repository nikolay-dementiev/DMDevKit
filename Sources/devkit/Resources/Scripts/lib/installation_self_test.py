"""`check-installation --self-test [<case>]`: the decisions of installation_readers on texts carried here."""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import installation_readers as readers  # noqa: E402

URL = "https://example.com/Dep.git"
APPROVED = readers.approvals([f"dep|{URL}|1.0.0|2.0.0|runtime", "view|https://example.com/View|0.1.0|0.2.0|test"])
RANGE = {"range": [{"lowerBound": "1.0.0", "upperBound": "2.0.0"}]}


def dependency(requirement, url=URL):
    entry = {"identity": "dep", "location": {"remote": [{"urlString": url}]}, "requirement": requirement}
    return {"sourceControl": [entry]}


def manifest(dependencies=(), targets=(), text=""):
    dump = {"dependencies": list(dependencies), "targets": list(targets)}
    return readers.manifest_problems("Package.swift", dump, text, APPROVED)


def target(kind="regular", **more):
    return dict({"name": "T", "type": kind, "settings": []}, **more)


def readme(body='.package(url: "u", from: "1.0.0")'):
    return f"```swift\nlet p = Package(dependencies: [{body}])\n```\n"


def pin(identity, version="1.5.0", location=URL, kind="remoteSourceControl"):
    state = {"revision": "r"} if version is None else {"revision": "r", "version": version}
    return {"identity": identity, "kind": kind, "location": location, "state": state}


def pins(*items, version=3):
    return readers.pin_problems(json.dumps({"version": version, "pins": list(items)}), "Lib", APPROVED)


def says(problems, text):
    return any(text in problem for problem in problems)


GOOD = [pin("lib", location="file:///x"), pin("dep")]

CASES = {
    "the approved dependency passes": lambda: manifest([dependency(RANGE)]) == [],
    "another range is a finding": lambda: says(
        manifest([dependency({"range": [{"lowerBound": "1.1.0", "upperBound": "2.0.0"}]})]), "is declared"),
    "a branch is named": lambda: says(manifest([dependency({"branch": ["main"]})]), "required by branch main"),
    "another address is a finding": lambda: says(manifest([dependency(RANGE, url="https://fork/Dep.git")]), "is declared"),
    "a dependency by path is a finding": lambda: says(manifest([{"fileSystem": [{"identity": "dep"}]}]), "is declared"),
    "a plugin usage is a finding": lambda: says(manifest(targets=[target(pluginUsages=[{"plugin": ["p"]}])]), "uses a plugin"),
    "a plugin target is a finding": lambda: says(manifest(targets=[target("plugin")]), "is a plugin"),
    "a binary from a url is a finding": lambda: says(manifest(targets=[target("binary", url="u")]), "fetched from"),
    "a binary with a path passes": lambda: manifest(targets=[target("binary", path="p")]) == [],
    "a binary with neither is a finding": lambda: says(manifest(targets=[target("binary")]), "neither a url nor a path"),
    "an unsafe flag is a finding": lambda: says(
        manifest(targets=[target(settings=[{"kind": {"unsafeFlags": {"_0": ["-x"]}}}])]), "unsafe flags"),
    "an environment read is a finding": lambda: says(manifest(text="getenv(\"X\")"), "reads the environment"),
    "a dump of another shape is a finding": lambda: says(
        readers.manifest_problems("Package.swift", {"dependencies": "x", "targets": []}, "", APPROVED), "cannot be read"),
    "a readme with no manifest is a finding": lambda: "has 0 package manifests" in readers.readme_manifest("text")[1],
    "a readme with two manifests is a finding": lambda: "has 2" in readers.readme_manifest(readme() + readme())[1],
    "a requirement that is not from is a finding": lambda: "url: and from:" in readers.readme_manifest(
        readme('.package(url: "u", exact: "1.0.0")'))[1],
    "an address that is not the repository's is a finding": lambda: says(
        readers.requirement_problems("a", "1.0.0", "b", "1.0.0"), "installs from"),
    "a version that is not the newest is a finding": lambda: says(
        readers.requirement_problems("a", "1.0.0", "a", "1.1.0"), "asks for version"),
    "a copy that holds fewer files is a finding": lambda: says(readers.recount_problems(1, 2), "holds 1 of the 2"),
    "a full disk is not the manifest's fault": lambda: not readers.about_the_manifest("error: no space left on device"),
    "an error of a manifest is about it": lambda: readers.about_the_manifest("/x/Package.swift:1:1: error: expected ','"),
    "a floor below the package's is a finding": lambda: says(
        readers.platform_problems(".iOS(.v17)", {"ios": "18.0"}), "the package needs"),
    "versions are compared as numbers": lambda: readers.platform_problems(".iOS(.v18)", {"ios": "9.0"}) == [],
    "a platform the package lacks is a finding": lambda: says(
        readers.platform_problems(".watchOS(.v10)", {"ios": "18.0"}), "does not declare"),
    "no platform is a finding": lambda: says(readers.platform_problems("", {"ios": "18.0"}), "declares no platform"),
    "the copy and the runtime dependency pass": lambda: pins(*GOOD) == [],
    "a missing copy is a finding": lambda: says(pins(pin("dep")), "the tagged copy, is not among"),
    "a doubled copy is a finding": lambda: says(pins(GOOD[0], GOOD[0], GOOD[1]), "is pinned 2 times"),
    "a missing runtime dependency is a finding": lambda: says(pins(GOOD[0]), "an approved dependency of the package"),
    "a version at the upper bound is a finding": lambda: says(pins(GOOD[0], pin("dep", "2.0.0")), "does not resolve"),
    "a pin by branch is a finding": lambda: says(pins(GOOD[0], pin("dep", None)), "does not resolve"),
    "a pin from another place is a finding": lambda: says(pins(GOOD[0], pin("dep", location="x")), "does not resolve"),
    "a local pin of a dependency is a finding": lambda: says(
        pins(GOOD[0], pin("dep", kind="localSourceControl")), "does not resolve"),
    "a library of the tests that reaches a consumer is a finding": lambda: says(
        pins(*GOOD, pin("view", "0.1.0", "https://example.com/View")), "  view ("),
    "another format of the pins is a finding": lambda: says(pins(*GOOD, version=1), "format version 2 or 3"),
}


def main(arguments):
    names = list(CASES)
    if arguments:
        names = [name for name in names if name == arguments[0]]
        if not names:
            print(f"check-installation: no such case: {arguments[0]}", file=sys.stderr)
            return 2
    failed = []
    for name in names:
        try:
            if not CASES[name]():
                failed.append(name)
        except Exception as error:  # A case that cannot run has not passed.
            failed.append(f"{name}: {error!r}")
    for name in failed:
        print(f"FAIL: {name}", file=sys.stderr)
    if failed:
        print(f"check-installation: self-test: {len(failed)} of {len(names)} checks failed", file=sys.stderr)
        return 1
    print(f"check-installation: self-test: {len(names)} checks ok")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as error:  # Nothing was proved.
        print(f"check-installation: self-test could not run: {error!r}", file=sys.stderr)
        sys.exit(2)
