# Reads the workflow of a repository that calls the reusable workflow ci-retry.yml of DMDevKit and prints one line for each way
# that it could give the call more than the rights it needs or put text of an event into a shell. No output means it holds.
# Run by `devkit ci-changes --check-retry-caller`; the shapes are those of the caller in the header of ci-retry.yml, compared
# whole and at their indent, as --check-workflow does.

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

# end_job: a job that passes dry-run: false must run on the event workflow_run only, once a trial trigger exists.
function end_job() {
    if (job != "" && live[job] && !event_guard[job]) unguarded_live = unguarded_live " " job
}

BEGIN { top = ""; job = ""; in_block = 0 }

{
    line = $0
    sub(/\r$/, "", line)
    if (line ~ /^[ \t]*#/ || line ~ /^[ \t]*$/) next

    # The text of a shell block ends at the first line that is not indented more than its key.
    if (in_block && indent_of(line) <= block_indent) in_block = 0
    if (in_block || line ~ /(^|[ -])run:/) {
        if (line ~ /\$\{\{[^}]*(github\.event|inputs\.|github\.head_ref)/) {
            fault("the line \"" trim(line) "\" puts text of an event or an input into a shell")
        }
    }
    if (!in_block && line ~ /^ *(- )?run:[ \t]*[|>][-+]?[ \t]*$/) {
        in_block = 1
        match(line, /run:/)
        block_indent = RSTART - 1
    }

    if (line ~ /workflow_run\.head_|pull_request\.head|github\.head_ref/) {
        fault("the line \"" trim(line) "\" names the head of another run or pull request, whose files must not be trusted")
    }

    if (line ~ /^[A-Za-z_"][A-Za-z0-9_"-]*:/) {
        if (top == "jobs") end_job()
        top = line
        sub(/:.*$/, "", top)
        gsub(/"/, "", top)
        rest = trim(substr(line, index(line, ":") + 1))
        job = ""
        if (top == "permissions") {
            seen_permissions = 1
            if (rest != "") fault("permissions is written inline ('" rest "'); it must be a block of exactly actions: write and checks: read")
        }
        if (top == "on" && rest != "") fault("on is written inline ('" rest "'); write the triggers as a block")
        next
    }

    if (top == "permissions") {
        entries = entries "|" trim(line)
        count++
        next
    }

    if (top == "on") {
        if (line ~ /^  [A-Za-z_]+:/) {
            trigger = trim(line)
            sub(/:.*$/, "", trigger)
            triggers = triggers " " trigger
            if (trigger != "workflow_run" && trigger != "pull_request" && trigger != "workflow_dispatch") {
                fault("the trigger '" trigger "' is not one of workflow_run, pull_request and workflow_dispatch")
            }
            next
        }
        if (trigger == "workflow_run" && trim(line) ~ /^types: *\[ *completed *\]$/) wr_types = 1
        if (trigger == "workflow_run" && trim(line) ~ /^workflows: *\[.+\]$/) wr_workflows = 1
        if (trigger == "pull_request" && trim(line) ~ /^paths:/) pr_paths = 1
        next
    }

    if (top == "jobs") {
        if (line ~ /^  [A-Za-z_][A-Za-z0-9_-]*:[ \t]*$/) {
            end_job()
            job = trim(line)
            sub(/:$/, "", job)
            next
        }
        if (line ~ /^ +permissions:/) fault("the job '" job "' sets its own permissions; the caller has them once, at the top")
        if (line ~ /^    if:/ && index(line, "github.event_name == 'workflow_run'") > 0) event_guard[job] = 1
        if (line ~ /^ +dry-run:/) {
            value = trim(substr(line, index(line, ":") + 1))
            if (value != "true" && value != "false") {
                fault("the job '" job "' passes dry-run: " value "; it must be the word true or the word false")
            }
            if (value == "false") live[job] = 1
        }
        if (line ~ /ci-retry\.yml/ && line ~ /^ *uses:/) {
            uses++
            value = trim(substr(line, index(line, ":") + 1))
            expected = "nikolay-dementiev/DMDevKit/.github/workflows/ci-retry.yml@"
            sha = substr(value, length(expected) + 1)
            if (substr(value, 1, length(expected)) != expected || length(sha) != 40 || sha !~ /^[0-9a-f]+$/) {
                fault("the job '" job "' calls '" value "'; it must be " expected "<40 lowercase hex characters>")
            }
        }
    }
}

END {
    if (top == "jobs") end_job()
    if (!seen_permissions) fault("there is no top-level permissions block")
    if (seen_permissions) {
        split(entries, parts, "|")
        has_actions = 0
        has_checks = 0
        for (i in parts) {
            if (parts[i] == "actions: write") has_actions = 1
            if (parts[i] == "checks: read") has_checks = 1
        }
        if (count != 2 || !has_actions || !has_checks) {
            fault("permissions must be exactly actions: write and checks: read; it is" (count == 0 ? " empty" : ":" entries))
        }
    }
    if (triggers !~ /workflow_run/) fault("the workflow has no trigger workflow_run")
    if (triggers ~ /workflow_run/ && (!wr_types || !wr_workflows)) {
        fault("workflow_run must list the workflow and be 'types: [completed]'")
    }
    if (triggers ~ /pull_request/ && !pr_paths) fault("pull_request is allowed only with a paths filter on the file of the caller")
    if (unguarded_live != "" && (triggers ~ /pull_request/ || triggers ~ /workflow_dispatch/)) {
        fault("the jobs" unguarded_live " pass dry-run: false but also run on a trial trigger; guard them with github.event_name == 'workflow_run'")
    }
    if (uses == 0) fault("no job calls ci-retry.yml")
}
