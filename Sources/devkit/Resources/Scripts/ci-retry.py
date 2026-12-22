#!/usr/bin/env python3
#
# Decides whether a CI run that failed should be started again, because GitHub gave some of its jobs no machine.
#
#   devkit ci-retry --event <event> --workflow-name <name> --payload-attempt <n> --max-reruns <n>
#                   --run <run.json> --jobs <jobs.json> --annotations <folder> [--newer <runs.json>] [--summary <file>]
#   devkit ci-retry --self-test
#
# It reads files and writes nothing to GitHub; a workflow fetches the answers of the REST API with `gh api` and acts on the
# decision. The files are the run (fetched after the event, so that its attempt is the live one), the jobs of the attempt that
# the event names (all pages, with total_count), one file <job id>.json in the folder for each job that was cancelled before
# its first step (the annotations of its check run), and, for pull_request and push, the newest runs of the same workflow.
#
# Standard output is two lines, in the form that $GITHUB_OUTPUT takes: decision=retry|hands-off and reason=<slug>.
# --summary writes the table of the jobs and the reason as Markdown, for the job summary of the workflow. Under devkit --json the
# result is {"decision", "reason", "attempt", "jobs": [{"name", "conclusion", "steps", "verdict"}]}.
#
# A run is retried only when every rule holds, in this order (the reason of the first one that does not is the answer):
#   workflow-not-ci        the run is not of the workflow named by --workflow-name
#   event-not-listed       the event is not pull_request, push, schedule or workflow_dispatch
#   not-failure            the conclusion of the run is not failure (cancelled, success, anything else)
#   attempt-changed        the attempt of the run is not the one of the event: a newer attempt exists
#   attempt-limit          the attempt is more than --max-reruns: the run has been started again that many times
#   real-failure           a job that is not green ran steps, or ended in another way than cancelled
#   unknown-cancel         a job was cancelled before its first step without the known annotation of a lost machine
#   no-lost-job            no job is red: nothing to start again
#   newer-run              (pull_request and push) a run of the same workflow, branch and event with a larger run number exists
# Otherwise the decision is retry with the reason lost-machine. The annotation that proves a lost machine is the one of level
# failure with the text "The job was not acquired by Runner of type hosted even after multiple attempts".
#
# An answer that is incomplete or cannot be read (a missing or empty file, text that is not JSON, fewer jobs than total_count,
# jobs of another attempt than the event names, no annotations for a cancelled job, no list of newer runs where it is needed)
# is an error and never a retry.
#
# Needs python3.
#
# Example:
#
#   devkit ci-retry --event pull_request --workflow-name CI --payload-attempt 1 --max-reruns 3 \
#       --run run.json --jobs jobs.json --annotations annotations --newer newer.json --summary summary.md
#
# Exit codes: 0 a decision was made (retry and hands-off both), 2 wrong usage, not run through devkit, or an answer that is
# incomplete or cannot be read.
"""Decide whether a CI run that lost macOS jobs is started again."""

import argparse
import json
import os
import sys
import tempfile

KNOWN_TEXT = "The job was not acquired by Runner of type hosted even after multiple attempts"
EVENTS = ("pull_request", "push", "schedule", "workflow_dispatch")
FILTERED_EVENTS = ("pull_request", "push")
GREEN = ("success", "skipped")
NEXT_ATTEMPT_NOTE = (
    "rerun started for attempt {next}; if attempt {next} loses jobs again no further automatic rerun is certain: "
    "run the failed jobs again by hand"
)


class AnswerError(Exception):
    """An answer of the API that is incomplete or cannot be read."""


def read_json(path, what):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except OSError as error:
        raise AnswerError(f"cannot read {what} {path}: {error.strerror or error}") from error
    except ValueError as error:
        raise AnswerError(f"{what} {path} is not JSON: {error}") from error


def field(document, name, kinds, what):
    if not isinstance(document, dict) or name not in document:
        raise AnswerError(f"{what} has no {name}")
    value = document[name]
    if isinstance(value, bool) or not isinstance(value, kinds):
        raise AnswerError(f"{what} has a {name} of the wrong kind")
    return value


def parse_run(document):
    return {
        "name": field(document, "name", str, "the run"),
        "event": field(document, "event", str, "the run"),
        "branch": field(document, "head_branch", str, "the run"),
        "attempt": field(document, "run_attempt", int, "the run"),
        "number": field(document, "run_number", int, "the run"),
        "conclusion": field(document, "conclusion", (str, type(None)), "the run"),
    }


def parse_jobs(document, payload_attempt):
    total = field(document, "total_count", int, "the jobs")
    entries = field(document, "jobs", list, "the jobs")
    if len(entries) != total:
        raise AnswerError(f"the jobs hold {len(entries)} of {total}: a page is missing")
    jobs = []
    for entry in entries:
        job = {
            "id": field(entry, "id", int, "a job"),
            "name": field(entry, "name", str, "a job"),
            "conclusion": field(entry, "conclusion", (str, type(None)), "a job"),
            "steps": len(field(entry, "steps", list, "a job")),
            "attempt": field(entry, "run_attempt", int, "a job"),
        }
        if job["attempt"] != payload_attempt:
            raise AnswerError(f"job {job['name']} is of attempt {job['attempt']}, the event names attempt {payload_attempt}")
        if job["conclusion"] is None:
            raise AnswerError(f"job {job['name']} has no conclusion yet")
        jobs.append(job)
    return jobs


def parse_annotations(document, job):
    if not isinstance(document, list):
        raise AnswerError(f"the annotations of job {job['name']} are not a list")
    return [
        (field(item, "annotation_level", str, "an annotation"), field(item, "message", str, "an annotation"))
        for item in document
    ]


def judge_jobs(jobs, folder):
    """The verdict of each job: green, lost, real-failure or unknown-cancel, and the annotations found for a cancelled one."""
    verdicts, found = {}, {}
    for job in jobs:
        if job["conclusion"] in GREEN:
            verdicts[job["id"]] = "green"
        elif job["conclusion"] != "cancelled" or job["steps"] > 0:
            verdicts[job["id"]] = "real-failure"
        else:
            path = os.path.join(folder, f"{job['id']}.json")
            annotations = parse_annotations(read_json(path, f"the annotations of job {job['name']}"), job)
            found[job["id"]] = annotations
            proven = any(level == "failure" and message == KNOWN_TEXT for level, message in annotations)
            verdicts[job["id"]] = "lost" if proven else "unknown-cancel"
    return verdicts, found


def has_newer_run(run, document):
    for other in field(document, "workflow_runs", list, "the newer runs"):
        same = (
            field(other, "name", str, "a run") == run["name"]
            and field(other, "event", str, "a run") == run["event"]
            and field(other, "head_branch", str, "a run") == run["branch"]
        )
        if same and field(other, "run_number", int, "a run") > run["number"]:
            return True
    return False


def decide(settings, run, jobs, folder, newer):
    """Returns (decision, reason, verdicts, annotations found). The annotation files are read when the jobs are judged."""
    unjudged = {job["id"]: "not-judged" for job in jobs}
    if run["name"] != settings["workflow_name"]:
        return "hands-off", "workflow-not-ci", unjudged, {}
    if settings["event"] not in EVENTS:
        return "hands-off", "event-not-listed", unjudged, {}
    if run["event"] != settings["event"]:
        raise AnswerError(f"the run is of the event {run['event']}, the event names {settings['event']}")
    if run["conclusion"] != "failure":
        return "hands-off", "not-failure", unjudged, {}
    if run["attempt"] != settings["payload_attempt"]:
        return "hands-off", "attempt-changed", unjudged, {}
    if run["attempt"] > settings["max_reruns"]:
        return "hands-off", "attempt-limit", unjudged, {}
    verdicts, found = judge_jobs(jobs, folder)
    kinds = set(verdicts.values())
    for reason in ("real-failure", "unknown-cancel"):
        if reason in kinds:
            return "hands-off", reason, verdicts, found
    if "lost" not in kinds:
        return "hands-off", "no-lost-job", verdicts, found
    if run["event"] in FILTERED_EVENTS:
        if newer is None:
            raise AnswerError("the list of newer runs is needed for this event and was not given")
        if has_newer_run(run, newer):
            return "hands-off", "newer-run", verdicts, found
    return "retry", "lost-machine", verdicts, found


def cell(text):
    return str(text).replace("|", "\\|").replace("\n", " ")


def summary_text(run, jobs, decision, reason, verdicts, found):
    lines = [
        f"### CI retry: {decision} ({reason})", "",
        f"Attempt {run['attempt']} of run {run['number']} of {run['name']}.", "",
        "| Job | Conclusion | Steps | Verdict |", "| --- | --- | --- | --- |",
    ]
    for job in jobs:
        lines.append(f"| {cell(job['name'])} | {job['conclusion']} | {job['steps']} | {verdicts[job['id']]} |")
    if reason == "unknown-cancel":
        lines += ["", "A job was cancelled before its first step without the known annotation. What it carries:"]
        for job in jobs:
            for level, message in found.get(job["id"], []) if verdicts[job["id"]] == "unknown-cancel" else []:
                lines.append(f"- {cell(job['name'])}: {level}: {message}")
    if decision == "retry":
        lines += ["", NEXT_ATTEMPT_NOTE.format(next=run["attempt"] + 1)]
    return "\n".join(lines) + "\n"


def write_result(object_):
    path = os.environ.get("DEVKIT_RESULT")
    if path:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(json.dumps(object_, ensure_ascii=False) + "\n")


def positive(text):
    value = int(text)
    if value < 1:
        raise argparse.ArgumentTypeError("must be 1 or more")
    return value


def not_negative(text):
    value = int(text)
    if value < 0:
        raise argparse.ArgumentTypeError("must be 0 or more")
    return value


def parse_arguments(argv):
    parser = argparse.ArgumentParser(prog="devkit ci-retry", description=__doc__)
    parser.add_argument("--event", required=True)
    parser.add_argument("--workflow-name", required=True)
    parser.add_argument("--payload-attempt", required=True, type=positive)
    parser.add_argument("--max-reruns", required=True, type=not_negative)
    parser.add_argument("--run", required=True)
    parser.add_argument("--jobs", required=True)
    parser.add_argument("--annotations", required=True)
    parser.add_argument("--newer")
    parser.add_argument("--summary")
    return parser.parse_args(argv)


def run_decision(arguments):
    settings = {
        "event": arguments.event,
        "workflow_name": arguments.workflow_name,
        "payload_attempt": arguments.payload_attempt,
        "max_reruns": arguments.max_reruns,
    }
    run = parse_run(read_json(arguments.run, "the run"))
    jobs = parse_jobs(read_json(arguments.jobs, "the jobs"), settings["payload_attempt"])
    newer = read_json(arguments.newer, "the newer runs") if arguments.newer else None
    decision, reason, verdicts, found = decide(settings, run, jobs, arguments.annotations, newer)
    if arguments.summary:
        with open(arguments.summary, "w", encoding="utf-8") as handle:
            handle.write(summary_text(run, jobs, decision, reason, verdicts, found))
    write_result({
        "decision": decision,
        "reason": reason,
        "attempt": run["attempt"],
        "jobs": [
            {"name": job["name"], "conclusion": job["conclusion"], "steps": job["steps"], "verdict": verdicts[job["id"]]}
            for job in jobs
        ],
    })
    print(f"decision={decision}\nreason={reason}")


def self_test():
    """A decision on built-in answers; the tests of the repository hold the real ones and the mutants."""
    base = {"name": "CI", "event": "pull_request", "head_branch": "b", "run_attempt": 1, "run_number": 5, "conclusion": "failure"}
    lost = {"id": 1, "name": "lost", "conclusion": "cancelled", "steps": [], "run_attempt": 1}
    green = {"id": 2, "name": "green", "conclusion": "success", "steps": [{}], "run_attempt": 1}
    failed = dict(green, id=3, name="failed", conclusion="failure")
    newer = {"workflow_runs": [{"name": "CI", "event": "pull_request", "head_branch": "b", "run_number": 6}]}
    nothing = {"workflow_runs": []}
    settings = {"event": "pull_request", "workflow_name": "CI", "payload_attempt": 1, "max_reruns": 3}
    # (expected decision and reason, run, jobs, text of the annotation of the lost job, newer runs, settings changed)
    cases = [
        (("retry", "lost-machine"), base, [lost, green], KNOWN_TEXT, nothing, {}),
        (("hands-off", "unknown-cancel"), base, [lost, green], "another text", nothing, {}),
        (("hands-off", "real-failure"), base, [failed, lost], KNOWN_TEXT, nothing, {}),
        (("hands-off", "not-failure"), dict(base, conclusion="cancelled"), [lost], KNOWN_TEXT, nothing, {}),
        (("hands-off", "attempt-limit"), dict(base, run_attempt=4), [dict(lost, run_attempt=4)], KNOWN_TEXT, nothing,
            {"payload_attempt": 4}),
        (("hands-off", "newer-run"), base, [lost, green], KNOWN_TEXT, newer, {}),
        (("hands-off", "no-lost-job"), base, [green], KNOWN_TEXT, nothing, {}),
    ]
    with tempfile.TemporaryDirectory() as folder:
        for number, (expected, run, jobs, text, others, changed) in enumerate(cases, start=1):
            with open(os.path.join(folder, "1.json"), "w", encoding="utf-8") as handle:
                json.dump([{"annotation_level": "failure", "message": text}], handle)
            parsed = parse_jobs({"total_count": len(jobs), "jobs": jobs}, run["run_attempt"])
            got = decide(dict(settings, **changed), parse_run(run), parsed, folder, others)[:2]
            if got != expected:
                print(f"ci-retry: self-test case {number} gave {got}, expected {expected}", file=sys.stderr)
                return 1
    print(f"ci-retry: self-test passed ({len(cases)} cases)")
    return 0


def main():
    if not os.environ.get("DEVKIT_REPO_ROOT"):
        print("ci-retry: run it as 'devkit ci-retry'", file=sys.stderr)
        return 2
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    arguments = parse_arguments(sys.argv[1:])
    try:
        run_decision(arguments)
    except (AnswerError, OSError) as error:
        message = str(error.strerror or error) if isinstance(error, OSError) else str(error)
        print(f"ci-retry: {message}", file=sys.stderr)
        write_result({"devkit_error": {"kind": "environment", "message": f"ci-retry: {message}"}})
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
