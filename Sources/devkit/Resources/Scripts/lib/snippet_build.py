"""Builds the blocks of check-snippets, each in a context of its own, and judges the logs.

A block with `Package(` is a manifest and is evaluated; one that imports UIKit or SwiftUI is a library target built for iOS;
any other is the main file of a command-line tool. A build proves something only when the log shows that every target was
compiled in this run and that the warning of a canary target was seen.
"""

import json
import os
import re
import shutil
import subprocess
import sys

IOS_IMPORT = re.compile(r"^\s*(@\w+(\([^)]*\))?\s+)*import\s+(UIKit|SwiftUI)\b", re.MULTILINE)
WARNING = re.compile(r"/Sources/Snippet\d+(Swift5)?/[^:]+:\d+:\d+: warning:")
BLOCK_ERROR = re.compile(r"/Sources/Snippet\d+(Swift5)?/")
BLOCK_NAME = re.compile(r"/Sources/(Snippet\d+)(?:Swift5)?/")
PLACED_ERROR = re.compile(r"^(/[^:]+):\d+:\d+: (fatal )?error:")
CANARY_WARNING = re.compile(r"/Sources/SnippetCanary/[^:]+:\d+:\d+: warning:")
# Xcode names the scheme of a package after the package, so the iOS one is named after the product it is built by.
PACKAGE_NAMES = {"tool": "SnippetTools", "ios": "Snippets"}
CANARY = "SnippetCanary"
CANARY_CODE = "var neverChanged = 1\nprint(neverChanged)\n"
MAP_NOTE = "Snippet numbers map to their files and lines in .build/check-snippets/lines.txt"


class CouldNotCheck(Exception):
    """Nothing can be said about the checkout."""


class Misconfigured(CouldNotCheck):
    """A value of devkit.conf is wrong."""


def quoted(text):
    """A Swift string literal: letters outside ASCII stay as they are, because Swift has no \\uXXXX escape."""
    return json.dumps(text, ensure_ascii=False)


class Build:
    """One run: the generated packages of the blocks, their builds, and what the logs prove."""

    def __init__(self, root, module, modes):
        unknown = [mode for mode in modes if mode not in ("5", "6")]
        if unknown:
            raise Misconfigured(f"SNIPPET_SWIFT_MODES holds '{unknown[0]}', and the modes are 5 and 6")
        self.root, self.module, self.modes = root, module, modes
        self.work = os.path.join(root, ".build", "check-snippets")
        self.findings = []
        self.could_not = []

    def judge(self, blocks):
        platforms = self.platforms()
        shutil.rmtree(self.work, ignore_errors=True)
        os.makedirs(self.work)
        width = max(2, len(str(len(blocks))))
        named = [(f"Snippet{number:0{width}d}", block) for number, block in enumerate(blocks, 1)]
        with open(os.path.join(self.work, "lines.txt"), "w", encoding="utf-8") as handle:
            handle.writelines(f"{name} {block.path}:{block.line}\n" for name, block in named)
        kinds = {"manifest": [], "tool": [], "ios": []}
        for name, block in named:
            kinds[self.kind(block, platforms)].append((name, block))
        if sum(len(group) for group in kinds.values()) != len(blocks):
            raise CouldNotCheck(f"{len(blocks)} blocks were found, but not as many were set up to build")
        for name, block in kinds["manifest"]:
            self.evaluate(name, block)
        for kind, label in (("tool", "the blocks for a command-line tool"), ("ios", "the blocks for iOS")):
            if kinds[kind]:
                self.build(kind, label, kinds[kind], platforms)
        return self.verdict(blocks, kinds)

    def kind(self, block, platforms):
        if "Package(" in block.text:
            return "manifest"
        if IOS_IMPORT.search(block.text):
            if "ios" not in platforms:
                self.findings.append(f"{block.path}:{block.line}: imports an iOS framework, and the package declares no iOS")
            return "ios"
        return "tool" if "macos" in platforms else "ios"

    def platforms(self):
        result = self.run(["swift", "package", "dump-package", "--package-path", self.root])
        if result.returncode != 0:
            raise CouldNotCheck(f"the package of the repository does not evaluate: {result.stderr[-2000:]}")
        try:
            found = {item["platformName"]: item["version"] for item in json.loads(result.stdout)["platforms"]}
        except (ValueError, KeyError, TypeError) as error:
            raise CouldNotCheck(f"the platforms of the package cannot be read: {error!r}") from error
        if "ios" not in found and "macos" not in found:
            raise CouldNotCheck("the package declares no iOS and no macOS platform, so there is nothing to build the blocks for")
        return found

    def run(self, command, cwd=None):
        """Run with the two streams apart: in one pipe the lines of a compiler cut each other."""
        environment = dict(os.environ, NO_COLOR="1")
        return subprocess.run(command, cwd=cwd, env=environment, stdin=subprocess.DEVNULL, capture_output=True,
                              encoding="utf-8", errors="replace", check=False)

    def log_of(self, result):
        return f"{result.stdout}\n{result.stderr}\n"

    def evaluate(self, name, block):
        folder = os.path.join(self.work, "manifests", name)
        self.write(folder, "Package.swift", block.text)
        result = self.run(["swift", "package", "dump-package", "--package-path", folder])
        if result.returncode != 0:
            lines = "\n".join(self.log_of(result).strip().splitlines()[:20])
            self.findings.append(f"the manifest at {block.path}:{block.line} does not evaluate:\n{lines}")

    def write(self, folder, name, text):
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, name), "w", encoding="utf-8") as handle:
            handle.write(text)

    def generate(self, kind, blocks, platforms):
        folder = os.path.join(self.work, kind)
        targets = []
        for name, block in blocks:
            for mode in self.modes:
                target = name if mode == "6" else f"{name}Swift5"
                file = "main.swift" if kind == "tool" else f"{target}.swift"
                self.write(os.path.join(folder, "Sources", target), file, block.text)
                targets.append((target, mode, block))
        # The variable is in a function: a global of main.swift gives no warning.
        canary = os.path.join(folder, "Sources", CANARY)
        self.write(canary, f"{CANARY}.swift", "public func snippetCanary() {\n" + CANARY_CODE + "}\n")
        if kind == "tool":
            self.write(canary, "main.swift", "snippetCanary()\n")
        self.write(folder, "Package.swift", self.manifest(kind, targets, platforms))
        return folder, targets

    def manifest(self, kind, targets, platforms):
        product = f".product(name: {quoted(self.module)}, package: {quoted(self.module)})"
        declaration = ".executableTarget" if kind == "tool" else ".target"
        lines = []
        for target, mode, _ in targets:
            settings = ", swiftSettings: [.swiftLanguageMode(.v5)]" if mode == "5" else ""
            lines.append(f"    {declaration}(name: {quoted(target)}, dependencies: [{product}]{settings}),")
        lines.append(f"    {declaration}(name: {quoted(CANARY)}),")
        if kind == "tool":
            platform = f".macOS({quoted(platforms['macos'])})"
            products = ""
        else:
            platform = f".iOS({quoted(platforms['ios'])})" if "ios" in platforms else ""
            names = ", ".join(quoted(target) for target, _, _ in targets) + f", {quoted(CANARY)}"
            products = f"products: [.library(name: \"Snippets\", targets: [{names}])],\n"
        return (
            "// swift-tools-version: 6.0\nimport PackageDescription\n\nlet package = Package(\n"
            f"name: \"{PACKAGE_NAMES[kind]}\",\nplatforms: [{platform}],\n{products}"
            f"dependencies: [.package(name: {quoted(self.module)}, path: {quoted(self.root)})],\n"
            "targets: [\n" + "\n".join(lines) + "\n])\n"
        )

    def command(self, kind, folder, target=None):
        if kind == "tool":
            scratch = os.path.join(self.root, ".build", "check-snippets-tools")
            command = ["swift", "build", "-v", "--package-path", folder, "--scratch-path", scratch]
            return command + (["--target", target] if target else []), None
        derived = os.path.join(self.root, ".build", "check-snippets-ios")
        return ["xcodebuild", "build", "-scheme", "Snippets", "-destination", "generic/platform=iOS Simulator",
                "-derivedDataPath", derived, "-skipPackagePluginValidation",
                "-IDEBuildingContinueBuildingAfterErrors=YES", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=NO"], folder

    def build(self, kind, label, blocks, platforms):
        folder, targets = self.generate(kind, blocks, platforms)
        command, cwd = self.command(kind, folder)
        result = self.run(command, cwd)
        log = self.log_of(result)
        self.write(self.work, f"{kind}.log", log)
        if result.returncode == 0:
            self.prove(kind, targets, log)
            return
        # `swift build` stops at the first target that fails, so each is built alone to name every broken block, but only
        # when the first build named one: a dependency that cannot be reached is not tried once for each block.
        if kind == "tool" and self.block_errors(log) and not self.outside_errors(log):
            log += "".join(self.log_of(self.run(self.command(kind, folder, target)[0])) for target, _, _ in targets)
            self.write(self.work, f"{kind}.log", log)
        outside = self.outside_errors(log)
        errors = self.block_errors(log)
        if outside:
            self.could_not.append("the package or a dependency does not build, so no block is judged:\n"
                                  + "\n".join(outside[:20]))
        elif errors:
            self.findings.append(f"{label} do not build:\n" + "\n".join(errors[:20]) + self.where(blocks, errors))
        else:
            tail = "\n".join(log.splitlines()[-15:])
            self.could_not.append(f"the build could not run:\n{tail}")

    def block_errors(self, log):
        return sorted({line for line in log.splitlines() if "error:" in line and BLOCK_ERROR.search(line)})

    def outside_errors(self, log):
        """Errors with a place outside the generated blocks: what failed is not a document."""
        found = set()
        for line in log.splitlines():
            placed = PLACED_ERROR.match(line)
            if placed and not BLOCK_ERROR.search(placed.group(1)):
                found.add(line)
        return sorted(found)

    def where(self, blocks, lines):
        """The file and line of each block that the lines name."""
        named = {found.group(1) for line in lines for found in BLOCK_NAME.finditer(line)}
        places = sorted({f"{name} {block.path}:{block.line}" for name, block in blocks if name in named})
        return "".join(f"\n{place}" for place in places) + f"\n{MAP_NOTE}"

    def prove(self, kind, targets, log):
        lines = log.splitlines()
        for target, _, block in targets + [(CANARY, "6", None)]:
            if kind == "tool":
                compiled = any(f" -module-name {target} " in line for line in lines)
            else:
                source = f"/Sources/{target}/{target}.swift"
                compiled = any(line.startswith("SwiftCompile ") and source in line for line in lines)
            if not compiled:
                where = f", {block.path}:{block.line}," if block else ""
                self.could_not.append(f"{target}{where} was not compiled in this run")
        if not CANARY_WARNING.search(log):
            self.could_not.append(f"the canary's warning is not in .build/check-snippets/{kind}.log: "
                                  "the search for warnings is broken")
        warnings = sorted({line for line in lines if WARNING.search(line)})
        if warnings:
            blocks = [(target.removesuffix("Swift5"), block) for target, _, block in targets]
            self.findings.append("a block has a warning:\n" + "\n".join(warnings) + self.where(blocks, warnings))

    def verdict(self, blocks, kinds):
        for message in self.findings + self.could_not:
            print(f"check-snippets: {message}", file=sys.stderr)
        if self.findings:
            return "finding"
        if self.could_not:
            raise CouldNotCheck("the check could not be made")
        modes = " and ".join(f"Swift {mode}" for mode in sorted(self.modes, reverse=True))
        suffix = f", in {modes} mode" if len(self.modes) > 1 else ""
        files = ", ".join(sorted({block.path for block in blocks}))
        print(f"check-snippets: {len(blocks)} Swift blocks build without a warning, {len(kinds['manifest'])} manifest, "
              f"{len(kinds['tool'])} for a command-line tool, {len(kinds['ios'])} for iOS{suffix}, from {files}.")
        return "clean"
