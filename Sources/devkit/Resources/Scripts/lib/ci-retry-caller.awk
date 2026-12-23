# Reads the workflow of a repository that calls the reusable workflow ci-retry.yml of DMDevKit and prints one line for each
# fault. No output means it holds. Run by `devkit ci-changes --check-retry-caller`.
#
# It is a list of what is allowed; every other line is a fault, because a line the check cannot read could hide a job with
# rights, a step or a shell. A caller holds, in block form and at these indents:
#   name: <text>
#   on:              two triggers: workflow_run (workflows: [<names>], types: [completed]) and pull_request (paths: [<paths>])
#   permissions:     exactly `actions: write` and `checks: read`
#   jobs:            only jobs that call ci-retry.yml, each with the keys name, if, uses and with
# `uses:` is nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@ and 40 lowercase hexadecimal characters. `with:` has only
# dry-run (true or false), workflow-name, max-reruns, run-id and devkit-sha. A live job (dry-run: false) has an `if:` on one line
# that starts with `github.event_name == 'workflow_run' &&` and holds no `||`, and no run-id.

function fault(text) { print text }

function trim(text) {
    sub(/[ \t]+#.*$/, "", text)
    sub(/^[ \t]+/, "", text)
    sub(/[ \t\r]+$/, "", text)
    return text
}

function indent_of(text) {
    match(text, /^ */)
    return RLENGTH
}

function not_allowed(text) {
    fault("the line \"" text "\" is not allowed in a caller: it holds only the permissions, the triggers and jobs that call " \
        "ci-retry.yml, in block form")
}

# end_job: judge the job that has just ended.
function end_job(   guard) {
    if (job == "") return
    if (!job_uses) fault("the job '" job "' does not call ci-retry.yml")
    if (job_live) {
        guard = "github.event_name == 'workflow_run' &&"
        if (substr(job_if, 1, length(guard)) != guard || index(job_if, "||") > 0) {
            fault("the job '" job "' is live (dry-run: false): a live job needs an if: that starts with " guard \
                " and has no ||")
        }
        if (job_run_id) fault("the job '" job "' is live and passes run-id: a live call takes no run-id")
    }
    job = ""
}

BEGIN { top = ""; job = ""; key = "" }

{
    line = $0
    sub(/\r$/, "", line)
    if (line ~ /^[ \t]*#/ || line ~ /^[ \t]*$/) next
    text = trim(line)
    if (line ~ /\t/) { not_allowed(text); next }
    level = indent_of(line)

    if (level == 0) {
        if (top == "jobs") end_job()
        key = ""
        if (text ~ /^name: .+$/) { top = "name"; next }
        if (text == "on:") { top = "on"; seen_on = 1; trigger = ""; next }
        if (text == "permissions:") { top = "permissions"; seen_permissions = 1; next }
        if (text == "jobs:") { top = "jobs"; next }
        if (text ~ /^on:/) { top = "on"; fault("on is written inline; write the triggers as a block"); next }
        if (text ~ /^permissions:/) {
            top = "permissions"
            seen_permissions = 1
            inline_permissions = 1
            fault("permissions is written inline ('" substr(text, 14) "'); write exactly actions: write and checks: read as a block")
            next
        }
        top = ""
        not_allowed(text)
        next
    }

    if (top == "on") {
        if (level == 2) {
            if (text !~ /^[a-z_]+:$/) { trigger = ""; not_allowed(text); next }
            trigger = substr(text, 1, length(text) - 1)
            if (trigger != "workflow_run" && trigger != "pull_request") {
                fault("the trigger '" trigger "' is not one of workflow_run and pull_request")
                trigger = ""
            } else {
                triggers = triggers " " trigger
            }
            next
        }
        if (level == 4 && trigger == "workflow_run" && text ~ /^types: \[completed\]$/) { wr_types = 1; next }
        if (level == 4 && trigger == "workflow_run" && text ~ /^workflows: \[[A-Za-z0-9 ._,-]+\]$/) { wr_workflows = 1; next }
        if (level == 4 && trigger == "pull_request" && text ~ /^paths: \[.+\]$/) { pr_paths = 1; next }
        if (trigger != "") not_allowed(text)
        next
    }

    if (top == "permissions") {
        if (level == 2) { entries = entries "|" text; count++ } else not_allowed(text)
        next
    }

    if (top == "jobs") {
        if (level == 2) {
            end_job()
            if (text !~ /^[A-Za-z_][A-Za-z0-9_-]*:$/) { not_allowed(text); next }
            job = substr(text, 1, length(text) - 1)
            job_uses = 0; job_live = 0; job_run_id = 0; job_if = ""; key = ""
            next
        }
        if (job == "") { not_allowed(text); next }
        if (level == 4) {
            key = ""
            if (text ~ /^name: .+$/) next
            if (text ~ /^if: .+$/) { job_if = substr(text, 5); next }
            if (text == "with:") { key = "with"; next }
            if (text ~ /^uses: /) {
                job_uses = 1
                uses++
                value = substr(text, 7)
                expected = "nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@"
                sha = substr(value, length(expected) + 1)
                if (substr(value, 1, length(expected)) != expected || length(sha) != 40 || sha !~ /^[0-9a-f]+$/) {
                    fault("the job '" job "' calls '" value "'; it must be " expected "<40 lowercase hex characters>")
                }
                next
            }
            not_allowed(text)
            next
        }
        if (level == 6 && key == "with") {
            if (text ~ /^dry-run: /) {
                value = substr(text, 10)
                if (value != "true" && value != "false") {
                    fault("the job '" job "' passes dry-run: " value "; it must be the word true or the word false")
                } else if (value == "false") {
                    job_live = 1
                }
                next
            }
            if (text ~ /^workflow-name: [A-Za-z0-9 ._-]+$/) next
            if (text ~ /^max-reruns: [0-9]+$/) next
            if (text ~ /^run-id: "?[0-9]+"?$/) { job_run_id = 1; next }
            if (text ~ /^devkit-sha: [0-9a-f]+$/ && length(text) == 12 + 40) next
        }
        not_allowed(text)
        next
    }

    not_allowed(text)
}

END {
    if (top == "jobs") end_job()
    if (!seen_permissions) fault("there is no top-level permissions block")
    if (seen_permissions && count > 0) {
        split(entries, parts, "|")
        has_actions = 0
        has_checks = 0
        for (i in parts) {
            if (parts[i] == "actions: write") has_actions = 1
            if (parts[i] == "checks: read") has_checks = 1
        }
        if (count != 2 || !has_actions || !has_checks) {
            fault("permissions must be exactly actions: write and checks: read; it is:" entries)
        }
    } else if (seen_permissions && count == 0 && !inline_permissions) {
        fault("permissions must be exactly actions: write and checks: read; it is empty")
    }
    if (!seen_on || triggers !~ /workflow_run/) fault("the workflow has no trigger workflow_run")
    if (triggers ~ /workflow_run/ && (!wr_types || !wr_workflows)) {
        fault("workflow_run must list the workflow and be 'types: [completed]'")
    }
    if (triggers ~ /pull_request/ && !pr_paths) fault("pull_request is allowed only with a paths filter on the file of the caller")
    if (uses == 0) fault("no job calls ci-retry.yml")
}
