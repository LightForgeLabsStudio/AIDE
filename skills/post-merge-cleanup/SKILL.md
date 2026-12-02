---
name: post-merge-cleanup
description: Clean up task-owned worktrees after a verified PR merge, including Workflow Orchestrator and manual deliveries.
---

# Post-merge cleanup

Run after merging a PR or when asked to clean up an already merged delivery.

## Inputs

- Merged PR URL and the repository that owns the worktrees.
- Delivery handoff with task-owned checkout paths, any Workflow Orchestrator job IDs, and evidence paths. Recover missing paths from the recorded job or session before making changes.

## Workflow

1. **Verify the merge.** Query the PR and confirm it is merged. For GitHub, use `gh pr view <PR> --json state,mergeCommit`. Stop if the merge is unverified.
2. **Identify the checkouts.** Match exact resolved paths from the delivery handoff or job metadata to `git worktree list --porcelain` in the owning repository. Include task-owned job, source, and verification checkouts. Use job IDs to inspect the corresponding runtime records and skip any job that can still use its checkout.
3. **Preserve evidence.** Copy task logs, playtest captures, and other requested evidence stored inside the checkouts to a durable location outside them. Verify the copies and report their paths.
4. **Check each candidate.** Inspect tracked and untracked changes, initialized submodules, and local commits. Clear a checkout for removal only once its commits are accounted for by the merged PR or another retained ref and any local files worth retaining are saved. Stop on unexpected changes, ambiguous ownership, or a lock. Preserve the developer checkout and all Workflow Orchestrator job records.
5. **Remove exact paths.** From outside each target, run `git -C <owning-repo> worktree remove <absolute-path>`. If initialized submodules are the only reason Git refuses removal, verify their local changes and evidence before using `--force` on that exact checkout. Treat other errors as blockers and report them without deleting parent directories, branches, or job history.
6. **Verify the result.** Re-list worktrees and check that each target directory is gone. For an unregistered path, distinguish an absent path from a directory left by a failed removal. Retry removal of that exact directory only after verifying it is empty and the lock is gone. Report directories that remain.

A rerun reports paths that are both unregistered and absent as already removed.

## Output

- Merged PR and merge commit.
- Removed and already-absent worktrees by path.
- Remaining worktrees or directories with the reason each remains.
- Paths to preserved evidence.
