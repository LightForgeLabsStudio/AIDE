---
name: aide-deliver
description: Launch Workflow Orchestrator delivery for an issue or plan in Lightborn or The Seeds We Sow on Windows.
---

# AIDE delivery

Accept an issue number or plan document and use the current project as the target. Claude invocation: `/aide-deliver 157`; Codex invocation: `$aide-deliver 157`.

1. Read the issue and its linked decisions/dependencies. Resolve any material scope ambiguity before launching.
2. Run `scripts/launch.ps1 -Issue NUMBER -Target PROJECT_PATH -CheckOnly` from this skill folder. For a document use `-Plan DOC_PATH` instead of `-Issue`, with an absolute path or a path relative to the calling directory. It checks committed target adapters, installed shared workflow, intake, tools, and reviewer setup without submitting a job.
   The GitHub App opens the PR and the connected human account posts the independent workflow review. The launcher checks both identities with `wo github doctor` and explicitly selects their roles. The project review helper is for manual reviews.
   Project model bindings in `.orchestrator/models/` are authoritative. Authenticate their configured drivers/models; do not infer a Claude reviewer or require Claude sign-in when both roles use Pi.
3. Explain the starting commit. Orchestrator creates an isolated worktree from target HEAD and excludes uncommitted changes. It does not fetch latest main automatically. Do not switch or reset a user's occupied checkout. If a newer base is needed, prepare an explicitly named clean source checkout from origin/main.
4. Run the same script without `-CheckOnly` to submit the job once. Record its job ID and follow that existing job to completion:
   - **Codex:** run `wo job follow JOB_ID` once, keep the returned command-session ID, and wait on that same session with `write_stdin`. If handing monitoring to the user, give them a runnable command, for example in PowerShell: `& "$env:USERPROFILE\.local\bin\wo.exe" job follow 'JOB_ID' --poll-interval 5`.
   - **Claude:** run `wo job follow JOB_ID` as one background task, then wait for or read that same task handle.
   Do not launch another follow process because a wait returned no output or a client detached. If no session/task handle can be resumed, inspect the existing job before starting any replacement.
5. Report the resulting draft PR, validation, review verdict, and outstanding human acceptance. The workflow never merges. Never submit a duplicate job after a timeout or detached client; inspect the existing job first.

Install a Workflow Orchestrator build containing `curated:implement_and_pr_review`. Use `uv tool install workflow-orchestrator` for a release or `uv tool install --force --from WO_CHECKOUT workflow-orchestrator` for a local build. For Seeds, supply `-Godot` with the pinned Godot 4.6.3 console executable if `GODOT` does not name it. Check that the persistent runtime inherited the tool paths and engine setting. Restart it if idle and its environment is stale.
