"""The work of check-installation.sh: the manifests, the README, a tagged copy, its consumer and the pins it resolved.

Arguments: verdict file, reason file, repository root, work folder, probe folder, module, install URL, newest release
version (may be empty), state of the changelog (ok, finding, unreadable), its messages file, the approved dependencies.
Status 0 when it judged, with 'clean' or 'finding' in the verdict file; 2 when something could not be checked.
"""

import json
import os
import re
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import installation_readers as readers  # noqa: E402

ERROR_LINE = re.compile(r"error:|cannot be used|unstable|unsafe")


class CouldNotCheck(Exception):
    """Nothing more can be said."""


class Misconfigured(CouldNotCheck):
    """A value of devkit.conf is wrong."""


def run(command, environment=None):
    return subprocess.run(command, env=dict(os.environ, NO_COLOR="1", **(environment or {})), stdin=subprocess.DEVNULL,
                          capture_output=True, encoding="utf-8", errors="replace", check=False)


def must(command, environment=None):
    result = run(command, environment)
    if result.returncode != 0:
        raise CouldNotCheck(f"'{' '.join(command[:3])} ...' ended with status {result.returncode}: {result.stderr.strip()}")
    return result


def tracked(root, *specs):
    listing = must(["git", "-C", root, "ls-files", "-z", "--", *specs])
    return [name for name in listing.stdout.split("\0") if name]


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def read(path, name):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as error:
        raise CouldNotCheck(f"{name} cannot be read: {error.strerror}") from error


class Check:
    def __init__(self, root, work, probe, module, url, version, approved):
        self.root, self.work, self.probe = root, work, probe
        self.module, self.url, self.version, self.approved = module, url, version, approved
        self.findings, self.unchecked = [], []
        self.result = {"manifests": [], "version": "", "copy": "", "build": "", "findings": self.findings}

    def finding(self, *lines):
        for line in lines:
            self.findings.append(line)
            print(f"check-installation: {line}", file=sys.stderr)

    def skip(self, check, why):
        self.unchecked.append(f"{check}: {why}")
        print(f"check-installation: not run: {check}: {why}", file=sys.stderr)

    def tools_version(self):
        found = re.search(r"Swift (\d+)\.(\d+)", must(["swift", "package", "--version"]).stdout)
        if not found:
            raise CouldNotCheck("the version of the Swift tools cannot be read")
        return int(found.group(1)), int(found.group(2))

    def dump(self, folder, file):
        result = run(["swift", "package", "--package-path", folder, "dump-package"])
        if result.returncode == 0:
            try:
                return json.loads(result.stdout)
            except ValueError as error:
                self.finding(f"{file}: the manifest cannot be read: {error}")
                return None
        log = os.path.join(folder, "dump.log")
        write(log, result.stdout + result.stderr)
        if not readers.about_the_manifest(result.stdout + result.stderr):
            raise CouldNotCheck(f"{file} could not be evaluated: {result.stderr.strip()[-600:]}")
        errors = [line for line in (result.stdout + result.stderr).splitlines() if "error:" in line]
        self.finding(f"{file} does not evaluate, see {log}:\n" + "\n".join(errors[:5]))
        return None

    def manifests(self, files):
        """The M rules on every manifest file; returns the dump of Package.swift, or None."""
        tools = self.tools_version()
        root_dump, before = None, len(self.findings)
        for file in files:
            text = read(os.path.join(self.root, file), file)
            declared = re.match(r"//\s*swift-tools-version:\s*(\d+)\.(\d+)", text)
            if declared and (int(declared.group(1)), int(declared.group(2))) > tools:
                self.skip(file, f"{file} needs swift-tools-version {declared.group(1)}.{declared.group(2)}, the tools here "
                                f"are {tools[0]}.{tools[1]}, so it cannot be checked")
                continue
            folder = os.path.join(self.work, "manifests", f"{file}.d")
            write(os.path.join(folder, "Package.swift"), text)
            try:
                dump = self.dump(folder, file)
            except CouldNotCheck as error:
                self.skip(file, str(error))
                continue
            if dump is None:
                continue
            self.finding(*readers.manifest_problems(file, dump, text, self.approved))
            if file == "Package.swift":
                root_dump = dump
        self.result["manifests"] = files
        if len(self.findings) == before and not self.unchecked:
            print("check-installation: no dependency but the approved ones, no plugin, no downloaded binary, no unsafe flag "
                  f"and no environment read in {', '.join(files)}.")
        return root_dump

    def readme(self, platforms):
        """The R rules; returns (block, url, version) of the README's manifest, or None."""
        manifest, problem = readers.readme_manifest(read(os.path.join(self.root, "README.md"), "README.md"))
        if problem:
            self.finding(problem)
            return None
        block, url, version = manifest
        self.finding(*readers.requirement_problems(url, version, self.url, self.version))
        if platforms is None:
            self.skip("the platforms of the README", "Package.swift was not evaluated")
        else:
            self.finding(*readers.platform_problems(block, platforms))
        return manifest

    def tagged_copy(self, url, version):
        """The T1 and T2 rules; returns the folder of the copy."""
        name = url.rstrip("/").rsplit("/", 1)[-1]
        name = name[:-4] if name.endswith(".git") else name
        if not name or name in (".", "..", "consumer", "build", "cache", "config", "security"):
            raise CouldNotCheck(f"no package name can be taken from the URL {url}")
        self.result["copy"], folder = name, os.path.join(self.probe, name)
        files = tracked(self.root, ":(glob)Package*.swift", "Sources")
        for file in files:
            target = os.path.join(folder, file)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            try:
                shutil.copy2(os.path.join(self.root, file), target, follow_symlinks=False)
            except OSError as error:
                raise CouldNotCheck(f"{file} could not be copied: {error.strerror}") from error
        quiet = {"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}
        git = ["git", "-C", folder]
        for setting in ("user.name=probe", "user.email=probe@example.invalid", "commit.gpgsign=false", "tag.gpgSign=false",
                        "core.hooksPath=/dev/null", "core.excludesFile=/dev/null"):
            git += ["-c", setting]
        for step in (["init", "-q"], ["add", "-A"], ["commit", "-q", "-m", "copy"], ["tag", version]):
            must(git + step, quiet)
        held = must(git + ["ls-tree", "-r", "--name-only", "-z", "HEAD"], quiet).stdout.split("\0")
        held = [item for item in held if item]
        self.finding(*readers.recount_problems(len(held), len(files)))
        return folder

    def consumer(self, block, url, copy):
        """The T3 rule; returns the folder of the consumer, or None."""
        folder = os.path.join(self.probe, "consumer")
        write(os.path.join(folder, "Package.swift"), block.replace(f'url: "{url}"', f'url: "file://{copy}"'))
        result = run(["swift", "package", "--package-path", folder, "dump-package"])
        if result.returncode != 0:
            if not readers.about_the_manifest(result.stdout + result.stderr):
                raise CouldNotCheck(f"the manifest of README.md could not be evaluated: {result.stderr.strip()[-600:]}")
            lines = "\n".join((result.stdout + result.stderr).splitlines()[:10])
            self.finding(f"the manifest of README.md does not evaluate:\n{lines}")
            return None
        targets = json.loads(result.stdout)["targets"]
        if not targets:
            self.finding("the manifest of README.md has no target to build")
            return None
        stub = f"import {self.module}\n"
        for target in targets:
            kind, name = target["type"], target["name"]
            parts = ("Tests", name, f"{name}.swift") if kind == "test" else (
                "Sources", name, "main.swift" if kind == "executable" else f"{name}.swift")
            write(os.path.join(folder, *parts), stub)
        return folder

    def destination(self, platforms):
        if "macos" in platforms:
            self.result["build"] = "host"
            return "the host", []
        if "ios" not in platforms:
            raise CouldNotCheck("the package declares neither macOS nor iOS, so the consumer cannot be built by this check")
        sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"])
        if sdk.returncode != 0 or not sdk.stdout.strip():
            raise CouldNotCheck("the SDK of the iOS simulator cannot be found")
        floor = platforms["ios"]
        self.result["build"] = "ios-simulator"
        return f"the iOS {floor} simulator", ["--sdk", sdk.stdout.strip(), "--triple", f"arm64-apple-ios{floor}-simulator"]

    def build(self, folder, options):
        """The B rules; True when the consumer was built."""
        command = ["swift", "build", "--package-path", folder, "--scratch-path", os.path.join(self.probe, "build")]
        for option in ("cache", "config", "security"):
            command += [f"--{option}-path", os.path.join(self.probe, option)]
        result = run(command + options)
        log_path = os.path.join(self.work, "build.log")
        write(log_path, result.stdout + "\n" + result.stderr)
        if result.returncode == 0:
            return True
        lines = (result.stdout + "\n" + result.stderr).splitlines()
        first = next((index for index, line in enumerate(lines) if ERROR_LINE.search(line)), None)
        excerpt = lines[first:first + 20] if first is not None else [line for line in lines if line][-15:]
        self.finding(f"the manifest of README.md does not resolve or build by version. See {log_path}\n"
                     + "\n".join(line[:300] for line in excerpt))
        return False

    def pins(self, folder, name):
        try:
            with open(os.path.join(folder, "Package.resolved"), encoding="utf-8") as handle:
                text = handle.read()
        except OSError as error:
            return [f"Package.resolved cannot be read: {error.strerror}"]
        return readers.pin_problems(text, name, self.approved)

    def consume(self, manifest, platforms):
        """From the tagged copy to the pins: each step needs the one before it."""
        if manifest is None:
            self.skip("the tagged copy, the build and the pins", "the README gives no manifest to point at a copy")
            return
        block, url, version = manifest
        self.result["version"] = version
        copy = self.tagged_copy(url, version)
        folder = self.consumer(block, url, copy)
        if folder is None or platforms is None:
            self.skip("the build and the pins", "there is no consumer to build")
            return
        where, options = self.destination(platforms)
        if not self.build(folder, options):
            self.skip("the pins", "the consumer was not built")
            return
        problems = self.pins(folder, self.result["copy"])
        self.finding(*problems)
        if not problems:
            runtime = ", ".join(item.identity for item in self.approved if item.role == "runtime") or "nothing else"
            print(f"check-installation: the manifest of README.md, pointed at a copy tagged {version}, resolves and builds "
                  f"for {where}, and the consumer resolves this package and {runtime}.")


def judge(arguments):
    root, work, probe, module, url, version, changelog, messages = arguments[:8]
    try:
        approved = readers.approvals(arguments[8:])
    except ValueError as error:
        raise Misconfigured(str(error)) from error
    check = Check(root, work, probe, module, url, version, approved)
    try:
        files = tracked(root, ":(glob)Package.swift", ":(glob)Package@swift-*.swift")
        if "Package.swift" not in files:
            raise CouldNotCheck("the repository has no Package.swift")
        dump = check.manifests(files)
        platforms = None
        if dump is not None:
            try:
                platforms = {item["platformName"]: item["version"] for item in dump["platforms"]}
            except (KeyError, TypeError) as error:
                check.finding(f"Package.swift: the manifest cannot be read: {error!r}")
        said = read(messages, "the messages of the changelog")
        if changelog == "finding":
            for line in said.splitlines():
                prefix = "check-installation: "
                check.finding(line[len(prefix):] if line.startswith(prefix) else line)
        elif changelog == "unreadable":
            check.skip("the version of the README", said.strip())
        manifest = check.readme(platforms)
        try:
            check.consume(manifest, platforms)
        except CouldNotCheck as error:
            check.skip("the build of the README's manifest", str(error))
    finally:
        report = os.environ.get("DEVKIT_RESULT")
        if report:
            write(report, json.dumps(check.result, separators=(",", ":")) + "\n")
    if check.findings:
        return "finding"
    if check.unchecked:
        raise CouldNotCheck("a check could not be run")
    return "clean"


def main():
    verdict_file, reason_file = sys.argv[1:3]
    try:
        verdict = judge(sys.argv[3:])
        with open(verdict_file, "w", encoding="utf-8") as handle:
            handle.write(verdict)
        return 0
    except Misconfigured as error:
        reason = str(error)
        with open(f"{reason_file}.kind", "w", encoding="utf-8") as handle:
            handle.write("configuration")
    except (CouldNotCheck, ValueError) as error:
        reason = str(error)
    except Exception as error:  # Whatever else: nothing was judged.
        reason = f"could not check: {error!r}"
    print(f"check-installation: {reason}", file=sys.stderr)
    with open(reason_file, "w", encoding="utf-8") as handle:
        handle.write(reason)
    return 2


if __name__ == "__main__":
    sys.exit(main())
