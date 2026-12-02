# shellcheck shell=bash
# The result object of a command, for `devkit --json`.
#
# Source this file. When devkit runs a command with --json it sets DEVKIT_RESULT to a file; a script describes its outcome
# there as one JSON object, and devkit embeds the object as "result" in the envelope. Without --json DEVKIT_RESULT is
# not set and every function here does nothing, so a script runs the same either way.
#
#   devkit_result_write ARGUMENT...      replace the content of the file; the arguments, in the order they are given:
#     --int KEY NUMBER                     "KEY": a whole number
#     --string KEY TEXT                    "KEY": a string
#     --strings KEY FILE                   "KEY": a list of strings, one per line of FILE (an empty file is an empty list)
#     --rows KEY SPEC FILE                 "KEY": a list of objects, one per line of FILE; the fields of a line are
#                                          separated by tabs; SPEC is NAME:TYPE,NAME:TYPE with TYPE str or int
#     --raw FILE                           the object is FILE, copied as it is; no other argument may go with it
#   devkit_result_error KIND MESSAGE     replace the content of the file with the error of the command; KIND is usage,
#                                        configuration, environment or internal. devkit reads it when the script exits 2.
#
# Quoting and escaping are done by the json module of python3, never by hand. The file is written once, after every
# argument has been checked, so a refused call leaves it as it was. A refused call prints one line that starts with
# devkit-result: on standard error and returns 2.

_devkit_result_program() {
    cat <<'PY'
import json
import os
import re
import sys


def refuse(message):
    sys.stderr.write("devkit-result: " + message + "\n")
    sys.exit(2)


def lines_of(path):
    try:
        # A byte that is not UTF-8 becomes U+FFFD, as in the text of the envelope: a warning must not vanish for it.
        with open(path, encoding="utf-8", errors="replace", newline="") as handle:
            text = handle.read()
    except OSError as error:
        refuse("cannot read " + path + ": " + str(error))
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return lines


def rows_of(key, spec, path):
    fields = []
    for part in spec.split(","):
        name, separator, kind = part.partition(":")
        if not separator or not name or kind not in ("str", "int"):
            refuse("--rows " + key + ": '" + part + "' is not NAME:str or NAME:int")
        fields.append((name, kind))
    rows = []
    for number, line in enumerate(lines_of(path), start=1):
        cells = line.split("\t", len(fields) - 1)
        if len(cells) != len(fields):
            refuse("--rows " + key + ": line " + str(number) + " has " + str(len(cells)) + " fields, expected " + str(len(fields)))
        row = {}
        for (name, kind), cell in zip(fields, cells):
            row[name] = whole_number(cell, "--rows " + key + " line " + str(number) + " " + name) if kind == "int" else cell
        rows.append(row)
    return rows


def whole_number(text, what):
    if re.fullmatch(r"-?[0-9]+", text) is None:
        refuse(what + ": '" + text + "' is not a whole number")
    return int(text)


def take(arguments, count, option):
    if len(arguments) < count:
        refuse(option + " needs " + str(count) + " arguments")
    return arguments[:count], arguments[count:]


def clean(text):
    # An argument reaches python as the bytes the shell passed, a byte that is not UTF-8 as a lone surrogate that no file
    # can hold. It becomes U+FFFD, as a byte of a file does in lines_of.
    return text.encode("utf-8", errors="surrogateescape").decode("utf-8", errors="replace")


def write_object(path, text):
    # The whole document is encoded before the file is opened: opening it for writing empties it, and a document that
    # cannot be encoded must leave the file as it was.
    try:
        data = text.encode("utf-8")
    except UnicodeEncodeError as error:
        refuse("the result cannot be encoded as UTF-8: " + str(error))
    try:
        with open(path, "wb") as handle:
            handle.write(data)
    except OSError as error:
        refuse("cannot write " + path + ": " + str(error))


mode, target, arguments = sys.argv[1], sys.argv[2], sys.argv[3:]

if mode == "error":
    if len(arguments) != 2:
        refuse("devkit_result_error needs a kind and a message")
    kind, message = arguments
    if kind not in ("usage", "configuration", "environment", "internal"):
        refuse("the kind '" + kind + "' is not usage, configuration, environment or internal")
    write_object(target, json.dumps({"devkit_error": {"kind": kind, "message": clean(message)}}, ensure_ascii=False) + "\n")
    sys.exit(0)

result = {}
raw = None
while arguments:
    option, arguments = arguments[0], arguments[1:]
    if option == "--raw":
        (path,), arguments = take(arguments, 1, option)
        raw = path
        continue
    if option == "--int":
        (key, value), arguments = take(arguments, 2, option)
        entry = whole_number(value, "--int " + key)
    elif option == "--string":
        (key, value), arguments = take(arguments, 2, option)
        entry = value
    elif option == "--strings":
        (key, path), arguments = take(arguments, 2, option)
        entry = lines_of(path)
    elif option == "--rows":
        (key, spec, path), arguments = take(arguments, 3, option)
        entry = rows_of(key, spec, path)
    else:
        refuse("unknown argument '" + option + "'")
    key = clean(key)
    if key in result:
        refuse("the key '" + key + "' is given twice")
    result[key] = clean(entry) if isinstance(entry, str) else entry

if raw is not None:
    if result:
        refuse("--raw goes alone")
    try:
        with open(raw, "rb") as handle:
            data = handle.read()
        with open(target, "wb") as handle:
            handle.write(data)
    except OSError as error:
        refuse("cannot copy " + raw + ": " + str(error))
    sys.exit(0)

write_object(target, json.dumps(result, ensure_ascii=False) + "\n")
PY
}

_devkit_result_run() {
    if [ -z "${DEVKIT_RESULT:-}" ]; then
        return 0
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        echo "devkit-result: python3 is not on PATH, the result cannot be written" >&2
        return 2
    fi
    local program
    program=$(_devkit_result_program)
    python3 -I -B -c "$program" "$@"
}

devkit_result_write() {
    _devkit_result_run write "${DEVKIT_RESULT:-}" "$@"
}

devkit_result_error() {
    _devkit_result_run error "${DEVKIT_RESULT:-}" "$@"
}
