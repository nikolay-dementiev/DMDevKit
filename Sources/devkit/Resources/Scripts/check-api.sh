#!/bin/bash
#
# Compares the public interface of the library with the committed baseline.
#
#   devkit check-api               compare, exit 1 on any difference
#   devkit check-api --update      rewrite the baseline from the current sources
#   devkit check-api --since <ref> print the lines the baseline lost, changed or gained since
#                                  a git ref, such as a release tag, without a compiler
#   devkit check-api --since <ref> --summary
#                                  the same as Markdown for a job summary; exit 0 for any delta
#   devkit check-api --self-test [<case name>]
#                                  run the normalisation on the cases in the Fixtures/API/normalizer
#                                  folder of DMDevKit, no compiler needed; with a case name, that case alone
#
# Any difference fails. A removed or changed line breaks the public contract: it needs a new major
# version. The check cannot tell a line that a new compiler reworded from a line that the code
# changed, so both count. An added line is additive only after a review. A new case of a public
# enum (a switch over it stops compiling), a protocol requirement without a default implementation
# (every type that conforms to it stops compiling) and an overload that makes an existing call
# ambiguous are breaking and need a new major version; a requirement with a default implementation
# is additive only when its name is new to the protocol and to its extensions. This check cannot
# see which of them an added line is. Nor does --since see the order
# of the members of a type, so the order of the cases of an enum, which decides allCases and the
# raw values that are not written out, is invisible to it. So are the order and the repetition of
# the statements in the body of an inlinable function, which no baseline of these packages holds
# today. Run with --update and commit the baseline together with the change, so the whole API
# delta is readable in the diff of one file.
#
# The interface text depends on the compiler and the SDK. CI runs this check on one
# pinned Xcode; after a toolchain change the baseline may need --update with no API change.
#
# The library is compiled for the iOS simulator at the iOS version that its Package.swift declares as its platform
# (18.0 for .iOS(.v18)), so a public signature that uses a newer symbol without @available fails here as it fails in the
# build. A package with no Package.swift or no iOS platform is compiled at 17.0; a manifest that cannot be read is exit 2.
#
# Settings: MODULE and SOURCE_DIR of devkit.conf are required; SWIFT_FLAGS, LIBRARY_EVOLUTION (no unless it says yes),
# DEPENDENCIES and PREPARE are as the library needs them. --since and --self-test read none of them.
#
# Output is the verdict on standard output; for a difference, the explanation and a unified diff are on standard error.
# The work files are in .build/devkit/check-api. A comparison and --update need xcrun with the iOS simulator SDK.
#
# Example:
#
#   devkit check-api --since 1.1.0
#
# Exit codes: 0 the same interface, 1 a different interface, 2 the check could not run.
# With --since: 0 the same, or lines were only added, or the ref holds no baseline; 1 a line was
# removed or changed; 2 the comparison could not run (no such ref, no baseline in the working
# tree). Under --json the result says which of the 0 cases it was: "delta" is "none", "added" or
# "removed", and "baseline" is "missing" when the ref holds none (the interface was not recorded,
# and there is no delta then).

set -euo pipefail

# Functions imported from the caller's environment could replace a tool this script trusts (git, python3, diff):
# only the functions it defines itself count.
while IFS= read -r FUNCTION; do unset -f "$FUNCTION"; done < <(compgen -A function)

if [ -z "${DEVKIT_REPO_ROOT:-}" ] || [ -z "${DEVKIT_RESOURCES:-}" ] || [ -z "${DEVKIT_WORK:-}" ]; then
    echo "check-api: run it as 'devkit check-api'" >&2
    exit 2
fi
ROOT="$DEVKIT_REPO_ROOT"
BASELINE="$ROOT/Fixtures/API/public-interface.txt"
WORK="$DEVKIT_WORK/check-api"

mkdir -p "$WORK"

# shellcheck source=SCRIPTDIR/lib/devkit-result.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-result.sh"

# Header comments carry the compiler version and flags; imports are not API; an empty
# line only marks where a source file ended. The compiler emits declarations in the
# order of the source files, so the top-level declarations are sorted: moving a type to
# another file must not look like an API change. An attribute that the compiler prints
# on a line of its own, such as @available, stays with the declaration below it, and a
# compiler condition (#if ... #endif) stays one block with what it guards: moving either
# to another declaration is an API change. A declaration whose own access level is
# private, fileprivate, internal or package is not API: it is dropped with its attribute
# lines and its block, by indentation, as stated below. A build without library evolution
# prints such stored properties.
normalize() {
    # grep numbers every line in the C locale: in a UTF-8 locale it leaves out a line that holds a
    # byte that is no UTF-8 sequence, and the reader would never see that line. Exit 1 is a file
    # without lines; any other failure, such as a file it cannot read, stops the normalisation.
    # The single quotes hand the Python program to python3 unexpanded. skipcq: SH-2016
    # shellcheck disable=SC2016
    { LC_ALL=C grep -n '^' "$1" || [ $? -eq 1 ]; } | python3 -c '
import re
import sys

def balance(text, opening, closing):
    # Counts the brackets of the arguments of an attribute, outside string literals.
    total, in_string, position = 0, False, 0
    while position < len(text):
        character = text[position]
        if in_string:
            if character == "\\":
                position += 1
            elif character == "\"":
                in_string = False
        elif character == "\"":
            in_string = True
        elif character == opening:
            total += 1
        elif character == closing:
            total -= 1
        position += 1
    return total

def skip_attributes(line):
    """The rest of the line after its leading attributes, arguments included."""
    position, end = 0, len(line)
    while True:
        while position < end and line[position].isspace():
            position += 1
        if position >= end or line[position] != "@":
            return line[position:]
        position += 1
        while position < end and (line[position].isalnum() or line[position] in "_."):
            position += 1
        if position < end and line[position] == "(":
            start = position
            while position < end:
                position += 1
                if balance(line[start:position], "(", ")") == 0:
                    break

def attributes_only(line):
    return skip_attributes(line).strip() == ""

HIDDEN = {"private", "fileprivate", "internal", "package"}

def hidden_declaration(line):
    for word in skip_attributes(line).split():
        if word in HIDDEN:
            return True
        if not word.isidentifier() or word in ("var", "let", "func", "init", "subscript", "case",
                                              "struct", "class", "enum", "protocol", "extension",
                                              "typealias", "actor", "associatedtype", "deinit"):
            return False
    return False

# Every line read must sit where the interface printer puts it, and a declaration that is not
# API is dropped by its indentation, never by counting its braces. The printer puts the members
# of a block two spaces deeper than the line that opens it and the closing brace at the
# indentation of that line; the body of an inlinable declaration it prints as written in the
# source, so a line of that body, its closing brace included, may sit at any indentation. A
# hidden declaration at indentation N goes with every following line indented deeper than N
# and, when its line ends with {, with the next line at indentation N that is exactly }. Any
# other line must be at the member level of the innermost open block, or be its closing brace;
# a compiler directive may sit anywhere. A line out of place stops the check with exit 2 and
# names its number, and so does a directive still open at the end.
#
# Each line from a hidden declaration to the end of its drop is checked for shape, and the
# shape is used only to refuse. The first line is a declaration; each line after it is a
# declaration, an accessor, a case, a line of attributes, a compiler directive or a lone { or }.
# A declaration has a declaration keyword after its attributes and modifiers, access levels
# among them, no = outside parentheses but the one of a typealias or an associatedtype, which
# names a type, and only plain single-line strings, numbers, nil, true, false or dotted members
# with balanced parentheses as default arguments. No checked line holds """, #, /* or */, the
# delimiters of text that spans lines. Any other line is a statement of a serialised body: the
# check stops with exit 2 and names its number. The shape decides nothing else: no brace is
# counted, and the drop still goes by indentation alone.
#
# Why this closes the family. A public member is lost only inside the drop of a hidden line
# that sits shallower, every line between them deeper than that line. Were the hidden line
# text of a multiline literal, the literal would close after it and before the member, which
# stands outside every body: on a line inside the drop, whose delimiter stops the check, or on
# a line no deeper than the hidden one, which ends the drop first. So the hidden line is code,
# and code of a body never passes as a hidden declaration: a local declaration takes no access
# level, the compiler nests no type in a body, a default argument or an initial value that the
# interface prints, and a statement, even one that starts with a variable named package, has no
# declaration keyword where a declaration has one. A hidden declaration of the printer drops
# nothing past its own block, because the printer puts the line after that block at its
# indentation or shallower. A crafted line that the shape accepts changes nothing, because
# nothing on it is counted.
DIRECTIVES = ("#if", "#elseif", "#else", "#endif")
DECLARATIONS = {"var", "let", "func", "init", "deinit", "subscript", "struct", "class", "enum",
                "protocol", "extension", "typealias", "associatedtype", "actor"}
ACCESS_LEVELS = {"open", "public", "package", "internal", "fileprivate", "private"}
MODIFIERS = {"static", "final", "override", "required", "convenience", "dynamic", "lazy",
             "optional", "mutating", "nonmutating", "indirect", "weak", "unowned", "nonisolated",
             "isolated", "consuming", "borrowing", "__consuming", "distributed", "prefix",
             "postfix", "infix"}
ACCESSORS = {"get", "set", "_read", "_modify", "unsafeAddress", "unsafeMutableAddress"}
SPANNING = ("\"\"\"", "/*", "*/", "#")
WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
RAW_IDENTIFIER = re.compile(r"`[^`]*`")
OPERATOR_CHARACTERS = set("/=-+!*%<>&|^~?.")
NUMBER = re.compile(r"-?(0[xX][0-9A-Fa-f_]+|0[bB][01_]+|0[oO][0-7_]+|[0-9][0-9_]*(\.[0-9][0-9_]*)?([eE][+-]?[0-9]+)?)$")
PLAIN_STRING = re.compile(r"\"([^\"\\]|\\[^(])*\"$")
STRING = re.compile(r"\"([^\"\\]|\\.)*\"")
MEMBER = re.compile(r"\.?[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*(\(.*\))?$")

def indentation(line):
    return len(line) - len(line.lstrip())

def leading_keyword(line):
    """The first word after the attributes and the modifiers of a line, access levels included."""
    text = skip_attributes(line).lstrip()
    while True:
        word = WORD.match(text)
        if not word:
            return ""
        text = text[word.end():]
        if word.group() not in ACCESS_LEVELS and word.group() not in MODIFIERS:
            return word.group()
        if text.startswith("("):
            text = text[text.find(")") + 1:] if ")" in text else ""
        text = text.lstrip()

def assignments(text):
    """Each = that assigns a value, with the depth of the brackets around it."""
    found, depth, in_string, position = [], 0, False, 0
    while position < len(text):
        character = text[position]
        if in_string:
            if character == "\\":
                position += 1
            elif character == "\"":
                in_string = False
        elif text.startswith("//", position):
            break
        elif character == "\"":
            in_string = True
        elif character in "([":
            depth += 1
        elif character in ")]":
            depth -= 1
        elif character == "=":
            before = text[position - 1] if position > 0 else " "
            after = text[position + 1] if position + 1 < len(text) else " "
            if before not in OPERATOR_CHARACTERS and after not in OPERATOR_CHARACTERS:
                found.append((position, depth))
        position += 1
    return found

def default_value(text, start):
    """The default argument that starts at `start`: up to the next comma or closing bracket."""
    depth, in_string, position = 0, False, start
    while position < len(text):
        character = text[position]
        if in_string:
            if character == "\\":
                position += 1
            elif character == "\"":
                in_string = False
        elif character == "\"":
            in_string = True
        elif character in "([":
            depth += 1
        elif character in ")]":
            if depth == 0:
                break
            depth -= 1
        elif character == "," and depth == 0:
            break
        position += 1
    return text[start:position].strip()

def modelled_default(value):
    if value in ("nil", "true", "false") or NUMBER.match(value) or PLAIN_STRING.match(value):
        return True
    outside = STRING.sub("\"\"", value)
    if not MEMBER.match(outside) or "\\(" in value:
        return False
    if any(character in outside for character in "`/#{}\\"):
        return False
    return balance(outside, "(", ")") == 0

def readable_in_a_hidden_block(line):
    text = line.strip()
    directive = text.startswith(DIRECTIVES)
    if any(delimiter in (text[1:] if directive else text) for delimiter in SPANNING):
        return False
    if directive or text in ("{", "}") or attributes_only(line):
        return True
    keyword = leading_keyword(line)
    if keyword in ACCESSORS or keyword == "case":
        return True
    if keyword not in DECLARATIONS:
        return False
    # A raw identifier may hold a bracket or an =, and it never holds a backquote.
    code = RAW_IDENTIFIER.sub("x", skip_attributes(line))
    for position, depth in assignments(code):
        if depth > 0:
            if not modelled_default(default_value(code, position + 1)):
                return False
        elif keyword not in ("typealias", "associatedtype"):
            return False
    return True

def refuse(number, line):
    sys.exit("check-api: line " + str(number) + " is a statement of a serialised body: " + line.strip())

def public_lines(lines):
    kept, held, blocks, conditions, position = [], [], [], 0, 0
    while position < len(lines):
        number, line = lines[position]
        position += 1
        directive = line.lstrip()
        if directive.startswith(DIRECTIVES):
            if directive.startswith("#if"):
                conditions += 1
            elif directive.startswith("#endif"):
                conditions -= 1
            kept.extend(held)
            held = []
            kept.append(line)
            continue
        level = indentation(line)
        if blocks and level == blocks[-1] and line.strip() == "}":
            blocks.pop()
            kept.extend(held)
            held = []
            kept.append(line)
            continue
        if level != (blocks[-1] + 2 if blocks else 0):
            sys.exit("check-api: line " + str(number) + " is not where the interface printer puts it: " + line.strip())
        if line.strip() and attributes_only(line):
            held.append(line)
            continue
        if hidden_declaration(line):
            if leading_keyword(line) not in DECLARATIONS or not readable_in_a_hidden_block(line):
                refuse(number, line)
            held = []
            while position < len(lines) and indentation(lines[position][1]) > level:
                if not readable_in_a_hidden_block(lines[position][1]):
                    refuse(*lines[position])
                position += 1
            if (line.rstrip().endswith("{") and position < len(lines)
                    and indentation(lines[position][1]) == level and lines[position][1].strip() == "}"):
                position += 1
            continue
        kept.extend(held)
        held = []
        kept.append(line)
        if line.rstrip().endswith("{"):
            blocks.append(level)
    if conditions != 0:
        sys.exit("check-api: a compiler directive is still open at the end of the interface")
    return kept + held

# grep numbers every line of the interface, and the text is cut at the line feed alone, so that
# each piece but the empty one after the last line feed is one numbered line. str.splitlines
# would cut at more characters, among them the line breaks below, which grep leaves inside a
# line: text after one of them, in a string of a body, would read as a line of its own under a
# number the text wrote itself. The check refuses each of them on any line, comments and imports
# included, and it never uses str.splitlines. The interface is read as bytes and decoded as
# UTF-8, and written as UTF-8, whatever the locale says: a locale that took its bytes for other
# characters would let a line separator pass.
LINE_BREAK = re.compile("[\r\x0b\x0c\x85\N{LINE SEPARATOR}\N{PARAGRAPH SEPARATOR}]")
# The interface printer of Swift 6.4 qualifies a name with a module selector, Swift::UInt, and an inherited
# member as Type.Module::member, where earlier printers wrote Swift.UInt and Type.member. The baselines and
# the interfaces of old release tags are dotted, so the selector is read as the dotted spelling. The first
# rule goes first: Module::Type.Module::member is Module.Type.member, and a lone "::" -> "." would keep
# the second module name.
SELECTOR_AFTER_DOT = re.compile(r"\.[A-Za-z_][A-Za-z0-9_]*::")
SELECTOR = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)::")

def selectors_as_dots(code):
    return SELECTOR.sub(r"\1.", SELECTOR_AFTER_DOT.sub(".", code))

def outside_literals(line, number):
    """The line with the selector rewrite applied to its code only. The text of a string literal is left as it is, since
    a default argument "a::b" is not a name. An interpolation inside a literal is code again, and a literal inside that
    is scanned in turn. A literal that does not end on its line, as the start of a multi-line literal in a body, stays as
    it is to the end of the line, and the lines of a body are refused or hidden after this."""
    def literal_from(start, hashes):
        opening = "#" * hashes + "\""
        closing = "\"" + "#" * hashes
        escape = "\\" + "#" * hashes
        text, position = opening, start + len(opening)
        while position < len(line):
            if line.startswith(closing, position):
                return text + closing, position + len(closing)
            if line.startswith(escape + "(", position):
                inner, position = code_from(position + len(escape) + 1, True)
                text += escape + "(" + inner
            elif line.startswith(escape, position):
                text += line[position:position + len(escape) + 1]
                position += len(escape) + 1
            else:
                text += line[position]
                position += 1
        return text, position

    def code_from(position, in_interpolation):
        pieces, code, depth = [], "", 0
        while position < len(line):
            if line.startswith("//", position):
                code, position = code + line[position:], len(line)
                break
            character = line[position]
            if character == ")" and in_interpolation and depth == 0:
                pieces.append(selectors_as_dots(code))
                return "".join(pieces) + ")", position + 1
            if character == "(":
                depth += 1
            elif character == ")" and depth > 0:
                depth -= 1
            elif character in ("#", "\""):
                probe = position
                while probe < len(line) and line[probe] == "#":
                    probe += 1
                if probe < len(line) and line[probe] == "\"":
                    pieces.append(selectors_as_dots(code))
                    literal, position = literal_from(position, probe - position)
                    pieces.append(literal)
                    code = ""
                else:
                    code, position = code + line[position:probe], probe
                continue
            code += character
            position += 1
        pieces.append(selectors_as_dots(code))
        return "".join(pieces), position

    return code_from(0, False)[0]

try:
    text = sys.stdin.buffer.read().decode("utf-8")
except UnicodeDecodeError as error:
    sys.exit("check-api: the interface is not valid UTF-8: " + str(error))
sys.stdout.reconfigure(encoding="utf-8")

numbered = []
records = text.split("\n")
if records.pop() != "":
    sys.exit("check-api: the numbered text is not ended by a line feed")
for record in records:
    number, colon, line = record.partition(":")
    if not colon or not (number.isascii() and number.isdigit()):
        sys.exit("check-api: not a line numbered by grep: " + record[:60])
    found = LINE_BREAK.search(line)
    if found:
        sys.exit("check-api: line " + number + " holds a line break other than a line feed: U+"
                 + format(ord(found.group()), "04X"))
    if line and not line.startswith(("//", "import ")):
        line = outside_literals(line, number)
        numbered.append((int(number), line))

blocks, current, conditions = [], [], 0
for line in public_lines(numbered):
    starts_declaration = bool(line) and not line[0].isspace() and line != "}"
    if starts_declaration and current and conditions == 0 and not all(attributes_only(held) for held in current):
        blocks.append("\n".join(current))
        current = []
    current.append(line)
    directive = line.lstrip()
    if directive.startswith("#if"):
        conditions += 1
    elif directive.startswith("#endif"):
        conditions -= 1
if current:
    blocks.append("\n".join(current))
print("\n".join(sorted(blocks)))
'
}

# Prints what two normalised interface texts do not share: the removed or changed lines, then the
# added ones. A changed line is both. A line is identified by its text, the attributes that the
# printer put on lines of their own above it, and the declarations around it, the outermost
# first. A branch of a compiler condition is one of those declarations, and it holds every
# condition above it: the else branch of one condition is not the else branch of another. So the
# member of one type is never matched by the same text in another type, and a member that moves
# under another attribute or condition is a removal and an addition. Neither the order of the
# members of a type nor the number of extensions that hold them is a difference: the lines are
# compared as a set, and a type has one opening line however many extensions hold it. A closing
# line follows from its opening line and is not compared. A member that moves from a type to an
# extension of it is reported as removed and added, and so is a conformance that moves from the
# header of a type.
# Status 0 the texts are the same, 1 a line was removed or changed, 3 lines were only added, 2 the
# texts could not be compared. The heading of the added lines says what no line can show: an added
# line may still add a case to a public enum, break a conformer of a protocol or make an existing
# call ambiguous.
delta() {
    python3 -c '
import sys

def read(path):
    with open(path, encoding="utf-8") as handle:
        return [line for line in handle.read().split("\n") if line.strip()]

def skip_attributes(text):
    """The text after its leading attributes, their arguments included."""
    position, end = 0, len(text)
    while True:
        while position < end and text[position].isspace():
            position += 1
        if position >= end or text[position] != "@":
            return text[position:]
        position += 1
        while position < end and (text[position].isalnum() or text[position] in "_."):
            position += 1
        if position < end and text[position] == "(":
            depth, in_string = 0, False
            while position < end:
                character = text[position]
                position += 1
                if in_string:
                    if character == "\\":
                        position += 1
                    elif character == "\"":
                        in_string = False
                elif character == "\"":
                    in_string = True
                elif character == "(":
                    depth += 1
                elif character == ")":
                    depth -= 1
                    if depth == 0:
                        break

def entries(lines):
    """Each line to compare: the declarations around it and the line itself, with the attributes
    that the printer put on lines of their own above it."""
    stack, held, found = [], [], []
    for line in lines:
        text = line.strip()
        if text.startswith("@") and not skip_attributes(text).strip():
            held.append(line)
            continue
        directive = text.startswith(("#if", "#else", "#endif"))
        if held and (directive or text == "}"):
            found.extend((tuple(stack), attribute) for attribute in held)
            held = []
        context = tuple(stack)
        if text.startswith("#if"):
            found.append((context, line))
            stack.append(("#", line))
        elif text.startswith("#else"):
            if not stack or stack[-1][0] != "#":
                raise ValueError("a branch of a condition is not inside that condition: " + text)
            condition = stack.pop()[1] + "\n" + line
            found.append((tuple(stack), condition))
            stack.append(("#", condition))
        elif text.startswith("#endif"):
            if stack and stack[-1][0] == "#":
                stack.pop()
        elif text == "}":
            if not stack:
                raise ValueError("a block ends where none began")
            if stack[-1][0] == "{":
                stack.pop()
        else:
            declaration = "\n".join(held + [line])
            held = []
            found.append((context, declaration))
            if line.rstrip().endswith("{"):
                stack.append(("{", declaration))
    # An end that met the wrong frame was skipped above and left that frame open, which stops here.
    if stack:
        raise ValueError("a block or a condition is still open at the end of the interface")
    found.extend((tuple(stack), attribute) for attribute in held)
    return found

def difference(first, second):
    """The entries of the first that the second lacks, in the order of the first."""
    present, seen, lacking = set(second), set(), []
    for key in first:
        if key not in present and key not in seen:
            seen.add(key)
            lacking.append(key)
    return lacking

def show(sign, keys):
    for context, text in keys:
        homes = [line.split("\n")[-1] for kind, line in context if kind == "{"]
        note = "   (in " + skip_attributes(homes[-1]).strip()[:100] + ")" if homes else ""
        parts = text.split("\n")
        for part in parts[:-1]:
            print(sign + " " + part)
        print(sign + " " + parts[-1] + note)

def main():
    old, new = entries(read(sys.argv[1])), entries(read(sys.argv[2]))
    removed, added = difference(old, new), difference(new, old)
    sys.stdout.reconfigure(encoding="utf-8")
    if removed:
        print("Removed or changed (breaking: a new major version):")
        show("-", removed)
    if added:
        print("Added (review each: a case of a public enum, a protocol requirement without a default implementation and an overload that makes an existing call ambiguous are breaking and need a new major version; a requirement with a default implementation is additive only when its name is new to the protocol and to its extensions):")
        show("+", added)
    return 1 if removed else 3 if added else 0

try:
    status = main()
except Exception as error:
    print("check-api: the two interfaces could not be compared: " + str(error), file=sys.stderr)
    sys.exit(2)
sys.exit(status)
' "$1" "$2"
}

# Each case holds two interface texts and says whether they must normalise to the same
# text. A change to normalize() that hides an API change, or reports one that is not
# there, fails one of them.
if [ "${1:-}" = "--self-test" ]; then
    if [ "$#" -gt 2 ]; then
        echo "usage: devkit check-api --self-test [<case name>]" >&2
        exit 2
    fi
    # A case name runs that case alone, with the same line and status as in the full run. A name that two cases have would let a
    # named run stand for either of them, so the names are checked in every run. A case that is not the one asked for is skipped,
    # and the setup between cases, which a later case may stand on, still happens.
    SELF_FILTER=0 SELF_ONLY="" SELF_NAMES="" SELF_SKIP=0 SELF_RAN=0
    if [ "$#" -eq 2 ]; then
        SELF_FILTER=1
        SELF_ONLY="$2"
    fi
    self_case() {
        if grep -q -x -F -- "$1" <<< "$SELF_NAMES"; then
            echo "check-api: self-test: two cases are named '$1'" >&2
            exit 2
        fi
        SELF_NAMES="$SELF_NAMES$1"$'\n'
        SELF_SKIP=0
        if [ "$SELF_FILTER" -eq 1 ] && [ "$1" != "$SELF_ONLY" ]; then
            SELF_SKIP=1
        else
            SELF_RAN=$((SELF_RAN + 1))
        fi
    }
    CASES="$DEVKIT_RESOURCES/Fixtures/API/normalizer"
    FAILED=0
    for CASE in "$CASES"/*.txt; do
        NAME="$(basename "$CASE" .txt)"
        self_case "$NAME"
        [ "$SELF_SKIP" -eq 0 ] || continue
        if ! grep -qx -- '--- A ---' "$CASE" || ! grep -qx -- '--- B ---' "$CASE"; then
            echo "check-api: FAIL $NAME: the case needs a line '--- A ---' and a line '--- B ---'" >&2
            FAILED=1
            continue
        fi
        EXPECTED="$(sed -n 's/^# expect: //p' "$CASE")"
        # awk reads the cases as bytes, so that no locale stops it on a character of a case.
        LC_ALL=C awk '/^--- A ---$/ { part = "A"; next } /^--- B ---$/ { part = "B"; next } part == "A"' "$CASE" > "$WORK/case-a.txt"
        LC_ALL=C awk '/^--- B ---$/ { part = "B"; next } part == "B"' "$CASE" > "$WORK/case-b.txt"
        # A case that expects an error passes when the normalisation of its text A fails with
        # the message the case names: a crash, or another error, must not stand in for it.
        if [ "$EXPECTED" = "error" ]; then
            MESSAGE="$(sed -n 's/^# message: //p' "$CASE")"
            if [ -z "$MESSAGE" ]; then
                echo "check-api: FAIL $NAME: an error case needs a line '# message: <text of the error>'" >&2
                FAILED=1
            elif normalize "$WORK/case-a.txt" > /dev/null 2> "$WORK/case-a.error"; then
                echo "check-api: FAIL $NAME: expected an error, the normalisation of A succeeded" >&2
                FAILED=1
            elif ! grep -qF -- "$MESSAGE" "$WORK/case-a.error"; then
                echo "check-api: FAIL $NAME: expected the error '$MESSAGE', the normalisation said: $(head -c 300 "$WORK/case-a.error")" >&2
                FAILED=1
            else
                echo "check-api: ok   $NAME"
            fi
            continue
        fi
        if ! normalize "$WORK/case-a.txt" > "$WORK/case-a.normalized" || ! normalize "$WORK/case-b.txt" > "$WORK/case-b.normalized"; then
            echo "check-api: FAIL $NAME: the normalisation stopped with an error" >&2
            FAILED=1
            continue
        fi
        if cmp -s "$WORK/case-a.normalized" "$WORK/case-b.normalized"; then ACTUAL="same"; else ACTUAL="different"; fi
        if [ "$ACTUAL" = "$EXPECTED" ]; then
            echo "check-api: ok   $NAME"
        else
            echo "check-api: FAIL $NAME: expected $EXPECTED, the normalised texts are $ACTUAL" >&2
            FAILED=1
        fi
    done
    # A file that cannot be read is an error, not an interface without declarations.
    self_case unreadable-input
    if [ "$SELF_SKIP" -eq 1 ]; then
        :
    elif normalize "$WORK/no-such-interface.txt" > /dev/null 2>&1; then
        echo "check-api: FAIL unreadable-input: the normalisation of a missing file succeeded" >&2
        FAILED=1
    else
        echo "check-api: ok   unreadable-input"
    fi
    # A file the check cannot read exactly stops the normalisation with a message of its own,
    # whatever the locale of the caller. grep prints a notice in place of the lines of a file with
    # a NUL byte, and the notice holds no line number; the path of the second file holds a colon,
    # so its notice has a part before the colon that is no number either.
    expect_refused() {
        self_case "$2"
        [ "$SELF_SKIP" -eq 0 ] || return 0
        if (export LC_ALL="${4:-C}"; normalize "$1") > /dev/null 2> "$WORK/$2.error"; then
            echo "check-api: FAIL $2: the normalisation succeeded" >&2
            FAILED=1
        elif ! grep -qF -- "$3" "$WORK/$2.error"; then
            echo "check-api: FAIL $2: expected '$3', the normalisation said: $(head -c 300 "$WORK/$2.error")" >&2
            FAILED=1
        else
            echo "check-api: ok   $2"
        fi
    }
    printf 'public struct First {\n  public func keep()\n}\n\000' > "$WORK/binary-input.txt"
    expect_refused "$WORK/binary-input.txt" binary-input "not a line numbered by grep"
    mkdir -p "$WORK/colon:dir"
    printf 'public struct First {\n  public func keep()\n}\n\000' > "$WORK/colon:dir/binary-input.txt"
    expect_refused "$WORK/colon:dir/binary-input.txt" binary-input-with-a-colon "not a line numbered by grep"
    # The byte 0377 starts no UTF-8 sequence, whatever the locale of the caller.
    printf 'public struct First {\n  public func keep(s: Swift.String = "\377")\n}\n' > "$WORK/invalid-utf8.txt"
    expect_refused "$WORK/invalid-utf8.txt" invalid-utf8 "the interface is not valid UTF-8"
    # In a UTF-8 locale grep leaves out a line that starts with a byte that is no UTF-8 sequence, so
    # the normalisation must number the lines in the C locale to see that line at all.
    printf 'public struct First {\n\377  public func keep()\n}\n' > "$WORK/invalid-utf8-first.txt"
    expect_refused "$WORK/invalid-utf8-first.txt" invalid-utf8-at-a-line-start "the interface is not valid UTF-8" en_US.UTF-8
    # The text is written as UTF-8 whatever the output stream encodes. PYTHONIOENCODING sets that
    # stream, and no locale changes it: a character that Latin-1 cannot hold comes out as the same
    # UTF-8 bytes in both runs.
    printf 'public struct Price {\n  public func show(symbol: Swift.String = "\342\202\254")\n}\n' > "$WORK/euro-sign.txt"
    self_case output-encoding
    if [ "$SELF_SKIP" -eq 1 ]; then
        :
    elif normalize "$WORK/euro-sign.txt" > "$WORK/euro-sign.expected" && (export PYTHONIOENCODING=latin-1; normalize "$WORK/euro-sign.txt") > "$WORK/euro-sign.latin1" 2> "$WORK/euro-sign.error" && cmp -s "$WORK/euro-sign.expected" "$WORK/euro-sign.latin1"; then
        echo "check-api: ok   output-encoding"
    else
        echo "check-api: FAIL output-encoding: the Latin-1 stream differs or stopped: $(head -c 300 "$WORK/euro-sign.error")" >&2
        FAILED=1
    fi
    # The delta that --since prints: each case is two interface texts, the status that delta must
    # return for them, and the sections it must print. A run that prints a section the case does
    # not name, or leaves one out, fails the case.
    expect_delta() {
        local name="$1" expected_status="$2" expected_sections="$3" status=0 sections=""
        self_case "$name"
        [ "$SELF_SKIP" -eq 0 ] || return 0
        printf '%b' "$4" > "$WORK/delta-old.txt"
        printf '%b' "$5" > "$WORK/delta-new.txt"
        if ! normalize "$WORK/delta-old.txt" > "$WORK/delta-old.normalized" || ! normalize "$WORK/delta-new.txt" > "$WORK/delta-new.normalized"; then
            echo "check-api: FAIL $name: the normalisation stopped with an error" >&2
            FAILED=1
            return
        fi
        delta "$WORK/delta-old.normalized" "$WORK/delta-new.normalized" > "$WORK/$name.out" 2> "$WORK/$name.error" || status=$?
        if grep -q '^Removed or changed' "$WORK/$name.out"; then
            sections="removed"
        fi
        if grep -q '^Added' "$WORK/$name.out"; then
            sections="${sections:+$sections }added"
        fi
        if [ "$status" = "$expected_status" ] && [ "${sections:-none}" = "$expected_sections" ]; then
            echo "check-api: ok   $name"
        else
            echo "check-api: FAIL $name: expected status $expected_status and sections '$expected_sections', got status $status and '${sections:-none}': $(head -c 300 "$WORK/$name.error")" >&2
            FAILED=1
        fi
    }
    FIRST='public struct First {\n  public func keep()\n}\n'
    SECOND='public struct Second {\n  public func keep()\n}\n'
    expect_delta delta-reordered-declarations 0 none "$FIRST$SECOND" "$SECOND$FIRST"
    expect_delta delta-member-added 3 added "$FIRST" 'public struct First {\n  public func keep()\n  public func more()\n}\n'
    expect_delta delta-type-added 3 added "$FIRST" "$FIRST$SECOND"
    expect_delta delta-protocol-requirement-added 3 added 'public protocol Source {\n  func read() -> Swift.Int\n}\n' 'public protocol Source {\n  func read() -> Swift.Int\n  func write()\n}\n'
    expect_delta delta-member-removed 1 removed 'public struct First {\n  public func keep()\n  public func drop()\n}\n' "$FIRST"
    expect_delta delta-signature-changed 1 "removed added" "$FIRST" 'public struct First {\n  public func keep(flag: Swift.Bool = true)\n}\n'
    expect_delta delta-type-replaced 1 "removed added" "$FIRST" "$SECOND"
    # A line is the same line only inside the same declaration. A removed line whose text is found
    # again further on, in a block that sorts later, is still a removal.
    expect_delta delta-removal-hidden-by-a-later-block 1 "removed added" 'public enum Direction {\n  case up\n  case down\n}\n' 'public enum Direction {\n  case up\n}\npublic enum Edge {\n  case down\n}\n'
    expect_delta delta-accessor-removed-and-property-added 1 "removed added" 'public struct Box {\n  public var first: Swift.Int {\n    get\n    set\n  }\n}\n' 'public struct Box {\n  public var first: Swift.Int {\n    get\n  }\n  public var second: Swift.Int {\n    get\n    set\n  }\n}\n'
    expect_delta delta-member-moved-to-another-type 1 "removed added" 'public struct First {\n  public func keep()\n}\npublic struct Second {\n  public func other()\n}\n' 'public struct First {\n}\npublic struct Second {\n  public func other()\n  public func keep()\n}\n'
    expect_delta delta-attribute-removed-from-one-declaration 1 "removed added" 'public struct First {\n  @available(iOS 17.0, *)\n  public func one()\n  @available(iOS 17.0, *)\n  public func two()\n}\n' 'public struct First {\n  public func one()\n  @available(iOS 17.0, *)\n  public func two()\n}\n'
    # The order of the members of a type, and the number of extensions that hold them, are no API.
    expect_delta delta-members-reordered-in-a-type 0 none 'public struct First {\n  public func one()\n  public func two()\n}\n' 'public struct First {\n  public func two()\n  public func one()\n}\n'
    expect_delta delta-extensions-merged 0 none 'extension First {\n  public func one()\n}\nextension First {\n  public func two()\n}\n' 'extension First {\n  public func one()\n  public func two()\n}\n'
    # An attribute belongs to the declaration below it, and a branch of a condition to the conditions
    # above it: moving a member under another attribute or another condition narrows its availability.
    expect_delta delta-member-moved-under-an-attribute 1 "removed added" '@available(iOS 18.0, *)\nextension First {\n  public func one()\n}\nextension First {\n  public func two()\n}\n' '@available(iOS 18.0, *)\nextension First {\n  public func one()\n  public func two()\n}\n'
    expect_delta delta-attribute-swapped-between-members 1 "removed added" 'public struct First {\n  @available(*, unavailable)\n  public func legacy()\n  public func current()\n}\n' 'public struct First {\n  public func legacy()\n  @available(*, unavailable)\n  public func current()\n}\n'
    expect_delta delta-member-moved-to-the-else-of-another-condition 1 "removed added" '#if os(iOS)\npublic func one()\n#else\npublic func two()\n#endif\n#if os(macOS)\npublic func three()\n#else\npublic func four()\n#endif\n' '#if os(iOS)\npublic func one()\n#else\n#endif\n#if os(macOS)\npublic func three()\n#else\npublic func four()\npublic func two()\n#endif\n'
    # A condition that straddles a block cannot come from the compiler. The delta stops with status 2
    # instead of comparing the lines against a nesting that the text does not have.
    expect_delta delta-condition-straddling-a-block 2 none '#if os(iOS)\npublic struct S : P {\n  public func f()\n#else\n  public func g()\n#endif\n}\n' '#if os(iOS)\npublic struct S : P {\n  public func f()\n  public func g()\n#else\n#endif\n}\n'
    expect_delta delta-block-ending-inside-a-condition 2 none 'public struct S {\n#if os(iOS)\n  public func f()\n}\n#endif\n' 'public struct S {\n#if os(iOS)\n  public func f()\n  public func g()\n}\n#endif\n'
    expect_delta delta-condition-ending-inside-a-block 2 none '#if os(iOS)\npublic struct S {\n  public func f()\n#endif\n}\n' '#if os(iOS)\npublic struct S {\n  public func f()\n  public func g()\n#endif\n}\n'
    expect_delta delta-block-left-open 2 none 'public struct S {\n  public func f()\n' 'public struct S {\n  public func f()\n  public func g()\n'
    expect_delta delta-block-ending-where-none-began 2 none 'public struct S {\n  public func f()\n}\n}\n' 'public struct S {\n  public func f()\n  public func g()\n}\n}\n'
    expect_delta delta-branch-outside-a-condition 2 none 'public func one()\n#else\npublic func two()\n' 'public func one()\n#else\npublic func two()\npublic func three()\n'
    # --since reads the baselines of the repository it is given, so these cases run the script against
    # a scratch repository with two commits: one without a baseline and one with it.
    # A status alone would also match a crash, so each case names a text of its output as well. The
    # scratch repository is kept apart from the environment of the caller: GIT_DIR and the other
    # variables that git lists with rev-parse --local-env-vars would point git at the repository or
    # the object store of the caller, and a global setting of hooks, signing or ignored files would
    # stop the scratch commits.
    GIT_LOCAL_VARIABLES=()
    for VARIABLE in $(git rev-parse --local-env-vars); do
        GIT_LOCAL_VARIABLES+=(-u "$VARIABLE")
    done
    expect_since() {
        local name="$1" expected_status="$2" expected_text="$3" status=0
        shift 3
        self_case "$name"
        [ "$SELF_SKIP" -eq 0 ] || return 0
        env -u DEVKIT_RESULT ${GIT_LOCAL_VARIABLES[@]+"${GIT_LOCAL_VARIABLES[@]}"} DEVKIT_REPO_ROOT="$SCRATCH" DEVKIT_WORK="$SCRATCH/.build/devkit" \
            "$DEVKIT_RESOURCES/Scripts/check-api.sh" --since "$@" > "$WORK/$name.out" 2> "$WORK/$name.error" || status=$?
        if [ "$status" = "$expected_status" ] && grep -q -F -- "$expected_text" "$WORK/$name.out" "$WORK/$name.error"; then
            echo "check-api: ok   $name"
        else
            echo "check-api: FAIL $name: expected status $expected_status and '$expected_text', got $status: $(head -c 300 "$WORK/$name.out" "$WORK/$name.error")" >&2
            FAILED=1
        fi
    }
    scratch_git() {
        env ${GIT_LOCAL_VARIABLES[@]+"${GIT_LOCAL_VARIABLES[@]}"} GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
            git -C "$SCRATCH" -c init.defaultBranch=main -c user.name=check-api -c user.email=check-api@example.invalid \
            -c commit.gpgsign=false -c tag.gpgSign=false -c core.hooksPath=/dev/null "$@"
    }
    SCRATCH="$WORK/since-repository"
    rm -rf "$SCRATCH"
    mkdir -p "$SCRATCH/Fixtures/API"
    scratch_git init -q
    printf 'a repository without a baseline\n' > "$SCRATCH/README"
    scratch_git add -f README
    scratch_git commit -q -m "no baseline"
    scratch_git tag no-baseline
    SCRATCH_BASELINE="$SCRATCH/Fixtures/API/public-interface.txt"
    printf 'public struct First {\n  public func keep()\n}\n' > "$SCRATCH_BASELINE"
    scratch_git add -f Fixtures
    scratch_git commit -q -m "baseline"
    scratch_git tag recorded
    expect_since since-same 0 "the same declarations" recorded
    printf 'public struct First {\n  public func keep()\n  public func more()\n}\n' > "$SCRATCH_BASELINE"
    expect_since since-added 0 "Added" recorded
    # The heading of the added lines is the reminder that a reviewer reads: what in them breaks.
    expect_since since-added-names-an-enum-case 0 "case of a public enum" recorded
    expect_since since-added-names-a-requirement-without-a-default 0 "without a default implementation" recorded
    expect_since since-added-says-when-a-default-is-additive 0 "its name is new to the protocol" recorded
    printf 'public struct First {\n}\n' > "$SCRATCH_BASELINE"
    expect_since since-removed 1 "Removed or changed" recorded
    printf 'public struct First {\n  public func keep()\n}\n' > "$SCRATCH_BASELINE"
    expect_since since-unknown-ref 2 "is not a commit" no-such-ref
    expect_since since-ref-that-looks-like-an-option 2 "usage" -x
    expect_since since-ref-without-a-baseline 0 "holds no baseline" no-baseline
    rm "$SCRATCH_BASELINE"
    expect_since since-no-baseline-in-the-working-tree 2 "no baseline at" recorded
    expect_since since-no-baseline-anywhere 2 "no baseline at" no-baseline
    if [ "$SELF_FILTER" -eq 1 ] && [ "$SELF_RAN" -eq 0 ]; then
        echo "check-api: self-test: no case named '$SELF_ONLY'" >&2
        exit 2
    fi
    exit "$FAILED"
fi

# The baseline at an earlier ref against the baseline of the working tree, without a compiler.
# The baseline of the working tree is the interface of the library only while the comparison
# below passes, which CI runs on every commit.
if [ "${1:-}" = "--since" ]; then
    # --summary is the delta as Markdown for a job summary: a heading, an empty line and the text of --since indented by four
    # spaces, so that no line of a fork's baseline can close a code fence. It ends 0 for any delta, since the comparison of the job
    # is the one that fails; it ends 2 only when the comparison could not run.
    if [ "${3:-}" = "--summary" ]; then
        SUMMARY_STATUS=0
        # A name of its own, so that two runs that summarise at once never read each other's text.
        SUMMARY_FILE="$(mktemp "$WORK/summary-delta.XXXXXX")" || exit 2
        env -u DEVKIT_RESULT "$0" --since "${2:-}" > "$SUMMARY_FILE" 2>&1 || SUMMARY_STATUS=$?
        echo "### Public interface against the base of the pull request"
        echo
        sed 's/^/    /' "$SUMMARY_FILE"
        if [ "$SUMMARY_STATUS" -eq 0 ] || { [ "$SUMMARY_STATUS" -eq 1 ] && grep -q '^Removed or changed' "$SUMMARY_FILE"; }; then
            rm -f "$SUMMARY_FILE"
            exit 0
        fi
        cat "$SUMMARY_FILE" >&2
        rm -f "$SUMMARY_FILE"
        exit 2
    fi
    REF="${2:-}"
    case "$REF" in
        '' | -*)
            echo "usage: devkit check-api --since <git ref>" >&2
            exit 2
            ;;
    esac
    BASELINE_PATH="${BASELINE#"$ROOT"/}"
    if ! git -C "$ROOT" rev-parse --verify --quiet "$REF^{commit}" > /dev/null; then
        echo "check-api: $REF is not a commit of this repository. If it is a tag, fetch it: git fetch --tags." >&2
        exit 2
    fi
    if [ ! -f "$BASELINE" ]; then
        echo "check-api: no baseline at $BASELINE_PATH. Run with --update." >&2
        exit 2
    fi
    if ! LISTING="$(git -C "$ROOT" ls-tree --name-only "$REF" -- "$BASELINE_PATH")"; then
        echo "check-api: could not list the files of $REF." >&2
        exit 2
    fi
    if [ -z "$LISTING" ]; then
        echo "check-api: $REF holds no baseline at $BASELINE_PATH: its interface was not recorded."
        devkit_result_write --string baseline missing
        exit 0
    fi
    if ! git -C "$ROOT" show "$REF:$BASELINE_PATH" > "$WORK/since-baseline.txt"; then
        echo "check-api: could not read $BASELINE_PATH at $REF." >&2
        exit 2
    fi
    if ! normalize "$WORK/since-baseline.txt" > "$WORK/since-old.txt" || ! normalize "$BASELINE" > "$WORK/since-new.txt"; then
        echo "check-api: a baseline could not be normalised." >&2
        exit 2
    fi
    STATUS=0
    delta "$WORK/since-old.txt" "$WORK/since-new.txt" > "$WORK/since.delta" || STATUS=$?
    # The status of delta is its own (0 the same, 1 removed or changed, 3 only added), not that of the script.
    case "$STATUS" in
        0)
            echo "check-api: the baseline at $REF and the baseline of the working tree have the same declarations."
            devkit_result_write --string delta none
            exit 0
            ;;
        1)
            echo "check-api: the baseline of the working tree differs from the baseline at $REF."
            cat "$WORK/since.delta"
            devkit_result_write --string delta removed
            exit 1
            ;;
        3)
            echo "check-api: the baseline of the working tree differs from the baseline at $REF."
            cat "$WORK/since.delta"
            devkit_result_write --string delta added
            exit 0
            ;;
        *)
            echo "check-api: the comparison of the baselines stopped with status $STATUS." >&2
            exit 2
            ;;
    esac
fi

# The settings of the repository. Only the compile modes need them: --self-test and --since end above.
# MODULE and SOURCE_DIR are required, the arrays are empty when the file leaves them out, and
# LIBRARY_EVOLUTION is "no" unless the file says "yes".
# shellcheck source=SCRIPTDIR/lib/devkit-conf.sh
. "$DEVKIT_RESOURCES/Scripts/lib/devkit-conf.sh"
devkit_conf_load || exit $?
for KEY in MODULE SOURCE_DIR; do
    if [ -z "${!KEY-}" ]; then
        echo "check-api: devkit.conf must set $KEY" >&2
        exit 2
    fi
done
LIBRARY_EVOLUTION="${LIBRARY_EVOLUTION:-no}"
INTERFACE="$WORK/$MODULE.swiftinterface"
CURRENT="$WORK/public-interface.txt"

# The files of a module are passed in one fixed order. A plain sort follows the locale
# of the machine, and the order of the files is the order in which the compiler emits
# the declarations.
swift_sources() {
    find "$ROOT/$1" -name '*.swift' | LC_ALL=C sort
}

# The compiler is called for the iOS simulator, a platform the packages are released
# for. It is called directly, because a module that shares its name with one of its
# types cannot pass the interface verifier that a build through xcodebuild always runs.
# Exit 1 says that the interface differs. An SDK that cannot be located is not that.
if ! SDK_PATH="$(xcrun --sdk iphonesimulator --show-sdk-path)" || [ ! -d "$SDK_PATH" ]; then
    echo "check-api: the iOS simulator SDK cannot be located." >&2
    exit 2
fi

# The iOS version is the one the package declares for its own platform, so that a library which uses an iOS 18 symbol
# without @available fails here as it fails in its build. The manifest is the one source: no setting repeats it. A package
# with no Package.swift, or with no iOS platform in it, keeps 17.0. A manifest that cannot be read is not guessed.
IOS_VERSION="17.0"
if [ -f "$ROOT/Package.swift" ]; then
    if ! MANIFEST="$(xcrun swift package --package-path "$ROOT" dump-package 2> "$WORK/dump-package.log")"; then
        echo "check-api: Package.swift cannot be read, so the iOS version of the package is not known. See ${WORK#"$ROOT"/}/dump-package.log" >&2
        tail -5 "$WORK/dump-package.log" >&2
        exit 2
    fi
    # The single quotes hand the Python program to python3 unexpanded. skipcq: SH-2016
    if ! IOS_VERSION="$(printf '%s' "$MANIFEST" | python3 -c '
import json, re, sys
platforms = json.load(sys.stdin).get("platforms") or []
versions = [p.get("version", "") for p in platforms if p.get("platformName") == "ios"]
if not versions:
    print("17.0")
elif re.fullmatch(r"[0-9]+(\.[0-9]+)?", versions[0]):
    print(versions[0] if "." in versions[0] else versions[0] + ".0")
else:
    sys.exit(1)
')"; then
        echo "check-api: the iOS platform of Package.swift has a version that is not N or N.M." >&2
        exit 2
    fi
fi
TARGET="arm64-apple-ios${IOS_VERSION}-simulator"

# Bash 3.2, the version macOS ships, treats an empty array as unbound under set -u, hence
# the ${name[@]+"${name[@]}"} form for arrays that may be empty.
if [ "${#PREPARE[@]}" -gt 0 ]; then
    if ! (cd "$ROOT" && "${PREPARE[@]}") > "$WORK/prepare.log" 2>&1; then
        echo "check-api: the preparation (${PREPARE[*]}) failed. See ${WORK#"$ROOT"/}/prepare.log" >&2
        tail -5 "$WORK/prepare.log" >&2
        exit 2
    fi
fi

for DEPENDENCY in ${DEPENDENCIES[@]+"${DEPENDENCIES[@]}"}; do
    DEPENDENCY_MODULE="${DEPENDENCY%%|*}"
    REST="${DEPENDENCY#*|}"
    DEPENDENCY_DIR="${REST%%|*}"
    read -r -a DEPENDENCY_FLAGS <<< "${REST#*|}"
    DEPENDENCY_SOURCES=()
    while IFS= read -r file; do
        DEPENDENCY_SOURCES+=("$file")
    done < <(swift_sources "$DEPENDENCY_DIR")
    if [ "${#DEPENDENCY_SOURCES[@]}" -eq 0 ]; then
        echo "check-api: no Swift source in $DEPENDENCY_DIR for the dependency $DEPENDENCY_MODULE." >&2
        exit 2
    fi
    if ! xcrun --sdk iphonesimulator swiftc \
        -target "$TARGET" -sdk "$SDK_PATH" -I "$WORK" \
        -module-name "$DEPENDENCY_MODULE" \
        ${DEPENDENCY_FLAGS[@]+"${DEPENDENCY_FLAGS[@]}"} \
        -emit-module -emit-module-path "$WORK/$DEPENDENCY_MODULE.swiftmodule" \
        "${DEPENDENCY_SOURCES[@]}" \
        > "$WORK/swiftc-$DEPENDENCY_MODULE.log" 2>&1; then
        echo "check-api: the dependency $DEPENDENCY_MODULE does not compile. See ${WORK#"$ROOT"/}/swiftc-$DEPENDENCY_MODULE.log" >&2
        grep -E "error:" "$WORK/swiftc-$DEPENDENCY_MODULE.log" | sort -u | head -20 >&2 || true
        exit 2
    fi
done

SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(swift_sources "$SOURCE_DIR")
if [ "${#SOURCES[@]}" -eq 0 ]; then
    echo "check-api: no Swift source in $SOURCE_DIR. Check SOURCE_DIR in the settings." >&2
    exit 2
fi

EVOLUTION_FLAGS=()
if [ "$LIBRARY_EVOLUTION" = "yes" ]; then
    EVOLUTION_FLAGS=(-enable-library-evolution)
fi

# The interface of an earlier run must not stand in for this one.
rm -f "$INTERFACE"
if ! xcrun --sdk iphonesimulator swiftc \
    -target "$TARGET" -sdk "$SDK_PATH" -I "$WORK" \
    -module-name "$MODULE" \
    -package-name "$MODULE" \
    ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} \
    ${EVOLUTION_FLAGS[@]+"${EVOLUTION_FLAGS[@]}"} \
    -emit-module -emit-module-path "$WORK/$MODULE.swiftmodule" \
    -emit-module-interface-path "$INTERFACE" \
    -no-verify-emitted-module-interface \
    "${SOURCES[@]}" \
    > "$WORK/swiftc.log" 2>&1; then
    echo "check-api: the library does not compile. See ${WORK#"$ROOT"/}/swiftc.log" >&2
    grep -E "error:" "$WORK/swiftc.log" | sort -u | head -20 >&2 || true
    exit 2
fi

if ! normalize "$INTERFACE" > "$CURRENT"; then
    echo "check-api: the interface ${INTERFACE#"$ROOT"/} could not be normalised." >&2
    exit 2
fi

# Every package here has public API: an interface without a declaration means the check went
# wrong, so it is neither saved nor compared.
if ! grep -q '[^[:space:]]' "$CURRENT"; then
    echo "check-api: the public interface is empty: the check could not read it." >&2
    exit 2
fi

if [ "${1:-}" = "--update" ]; then
    mkdir -p "$(dirname "$BASELINE")"
    cp "$CURRENT" "$BASELINE"
    echo "check-api: baseline updated: ${BASELINE#"$ROOT"/}"
    printf '{"updated":true}\n' > "$WORK/updated.json"
    devkit_result_write --raw "$WORK/updated.json"
    exit 0
fi

if [ ! -f "$BASELINE" ]; then
    echo "check-api: no baseline at ${BASELINE#"$ROOT"/}. Run with --update." >&2
    exit 2
fi

# The baseline goes through the same normalization, so the comparison does not depend on
# the order of the declarations in either file.
if ! normalize "$BASELINE" > "$WORK/baseline.txt"; then
    echo "check-api: the baseline ${BASELINE#"$ROOT"/} could not be normalised." >&2
    exit 2
fi

if diff -u --label "$(basename "$BASELINE")" --label "current interface" "$WORK/baseline.txt" "$CURRENT" > "$WORK/api.diff"; then
    echo "check-api: the public interface matches the baseline."
    devkit_result_write --string delta none
    exit 0
fi

echo "check-api: the public interface differs from the baseline." >&2
echo "  A '-' line was removed or changed: that breaks the public contract and needs a new major version." >&2
echo "  A '+' line is new public API. A case of a public enum, a protocol requirement without a default implementation and an overload" >&2
echo "  that makes an existing call ambiguous are breaking and need a new major version; a requirement with a default implementation is additive only" >&2
echo "  when its name is new to the protocol and to its extensions. When the line is additive, run devkit check-api --update and commit the baseline." >&2
cat "$WORK/api.diff" >&2
# A removed or changed line is a '-' line of the diff; the two header lines of the diff are no line of the interface.
# One process reads the whole diff: a reader that stops at the first '-' line would end its writer with SIGPIPE, which
# pipefail turns into a status that is not the answer.
if awk 'NR > 2 && /^-/ { found = 1 } END { exit !found }' "$WORK/api.diff"; then
    devkit_result_write --string delta removed
else
    devkit_result_write --string delta added
fi
exit 1
