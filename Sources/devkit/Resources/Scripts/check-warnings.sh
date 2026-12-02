#!/bin/bash
#
# Fails when a build log holds a warning that points into this repository's own files.
#
#   devkit check-warnings <xcodebuild log> [--expect-compiled <pathspec>]...
#
# The build setting that turns warnings into errors cannot be used for a package: Xcode builds the
# dependencies with warnings suppressed, and the compiler refuses the two flags together. So the
# log of the build is checked instead. A warning inside a dependency's checkout (.build/) is not
# this repository's to fix and does not count. A warning is a line that starts with the path of a
# file of the repository, as xcodebuild prints it, as SwiftPM prints it (the real path) or with
# the link that macOS keeps for /tmp and /var, and goes on with line, column and `warning:`. A
# note that quotes a warning, and a warning that does not start its line, do not count.
#
# No warning means something only if the build compiled. A log that never names the repository is
# the wrong log, and a log that shows no Swift file of the repository compiled (a second run on a
# built tree) proves nothing: both are exit 2. A file is compiled when a line that starts with
# SwiftCompile, or a compiler invocation with -primary-file, names it outside .build/.
#
# --expect-compiled <pathspec> (repeatable) lists the tracked files that match with git ls-files,
# and every one of them must be named by a line that starts with SwiftCompile: a scheme that lost a
# target would build, and have no warning in it, and pass. A pathspec that matches no tracked
# file is exit 2, so that a typo cannot pass.
#
# Standard output has each warning as file:line:column: warning: message, with the file relative to
# the repository, or one line when there is none. Under devkit --json the result is
#   {"warnings":[{"file":..,"line":..,"column":..,"message":..}],"compiled":<count of files>,"missing":[..]}
#
# Exit codes: 0 no warning in the files of the repository, and every expected file compiled;
# 1 a warning, or an expected file that the log does not show compiled; 2 wrong usage, no such
# log, a log that is not a build of this repository or that compiled nothing, or run outside
# devkit.

set -euo pipefail

echo "check-warnings: not written yet" >&2
exit 2
