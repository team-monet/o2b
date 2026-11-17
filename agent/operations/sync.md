# Auto-sync

**Governing parent:** [Operations guide](README.md).
**Scope:** A live brain written from more than one machine or actor. Installing it is the owner's decision; once installed, the owner has authorized it to commit, pull, and push the live checkout.

## What it does

[sync.sh](sync/sync.sh) runs on a schedule in the live checkout. Each run:

1. Refuses a checkout without an `upstream` remote. A development checkout has none, so the shared framework is never auto-published.
2. Skips while Git is busy (a lock, merge, rebase, or cherry-pick in progress) or HEAD is detached.
3. Commits every change as `sync: <host>`. If an added line matches a common credential format, it unstages, commits nothing, and alerts.
4. Fetches the current branch from `origin` and merges it. It merges rather than rebases so commit IDs recorded in notes stay valid.
5. Pushes when the checkout is ahead.
6. At the end of a run that completes, runs [runtime sync](skill-discovery.md#runtime-sync), which keeps this machine's agent runtimes in step with the brain's skills and agent definitions, and alerts once when the problems it reports change.

On a merge conflict it aborts the merge and alerts once per remote revision. Local commits wait until a person merges by hand; the next run then pushes the result. A machine in that state cannot push its own work, and its alert never leaves the machine. So the run also adds one file on top of `origin`, as a commit pushed alone: `agent/work/sync-conflict-<host>.md`. Its `for_you` names the host and where to merge, and the file lists the conflicting paths. Every other machine pulls it within one interval, so it shows on the owner's [snapshot](../work/README.md#snapshot) and reaches anything that sweeps `for_you`. The machine also commits the same file locally, so the hand merge takes it without a conflict unless the copy on `origin` changed since that machine last ran. While the conflict stands, each run restores the notice on `origin` if it was edited or deleted elsewhere. The first run on that machine that merges cleanly removes it.

### Conflict resolver

A machine can also have the conflict resolved for it. Set `git config o2b.syncResolver '<command>'` in its live checkout, a per-machine setting that sync never commits. On a conflict, after the notice, the run starts that command once per revision of `origin` that others left. It runs in a disposable worktree outside the live checkout, with the merge stopped at its conflicts, so no session sees a half-merged brain. The command resolves and stages the conflicted files and writes a result: `auto` or `review`, then a short account of what each side wrote and what the merge keeps and drops.

The sync trusts none of that. It drops the attempt, alerts, and leaves the conflict to a person when the resolver changes any path Git had merged by itself, leaves a conflict marker or an unmerged path, writes a possible credential, or gives no decision or account. It holds an `auto` merge for review when any line either side added is missing from the result. What passes is kept as the merge commit `refs/o2b-sync/resolution` and then:

- `auto` is applied at once and pushed, and the run alerts on that machine that it resolved a conflict on its own. The merge commit carries the account.
- `review` waits for the owner. The notice gains a **Proposed merge** section with the account and how to inspect it, and its `for_you` asks the owner to accept it. Running `sh <live-checkout>/agent/operations/sync/sync.sh accept` on that machine applies it and pushes. Merging by hand instead also clears it.

A proposal that no longer merges into the branch is dropped, and the resolver tries again. When `origin` moves on while the conflict stands, the resolver gets another try at the new revision.

[resolve-with-claude.sh](sync/resolve-with-claude.sh) is a resolver that asks Claude Code to do it, keeping the later dated decision where the two sides disagree and both sides' additions otherwise, and choosing `review` whenever it drops, overrides or chooses anything. A scheduled run cannot renew an interactive sign-in, so it needs a long-lived token from `claude setup-token` in the macOS keychain under the service `o2b-sync-claude`, or in `CLAUDE_CODE_OAUTH_TOKEN`. To enable it on a machine:

```sh
security add-generic-password -a "$USER" -s o2b-sync-claude -w
git config o2b.syncResolver "sh '$PWD/agent/operations/sync/resolve-with-claude.sh'"
```

Run both in the live checkout. The first prompts for the token.

## Install

On macOS, run the installer from the live checkout. The optional argument is the interval in seconds (default 300):

```sh
agent/operations/sync/install-macos.sh
```

It writes the per-user launchd job `local.o2b.sync`, runs it once immediately, uses the installer's `PATH`, which must reach `git` and, for runtime sync, `python3` (3.9 or later), and logs to `~/Library/Logs/o2b-sync.log`. Rerun it to change the interval. To remove it:

```sh
launchctl bootout "gui/$(id -u)/local.o2b.sync"
rm ~/Library/LaunchAgents/local.o2b.sync.plist
```

Elsewhere, schedule `sh <live-checkout>/agent/operations/sync/sync.sh` with cron or a systemd timer. Install it on every machine that writes to the brain.

Before relying on it, run [test.sh](sync/test.sh) on the host; it exercises sync against throwaway repositories. Then confirm the first scheduled run in the log, since the scheduler's credentials and `PATH` can differ from an interactive shell.

## Limits

- It commits whatever is on disk, including an actor's unfinished edits; other machines see them within one interval. Actors may still make deliberate commits.
- The credential check matches common token formats only. An `sk-` key is missed when hyphens break its body into runs shorter than 20 characters, which happens to a random 100-character body about once in 16,000. Text still blocks the commit when `sk-` is followed, in one unbroken run of letters, digits, `_` and `-`, by 20 or more letters, digits or underscores in a row, such as an id or a snake_case name after `sk-`. Keep secrets outside the brain.
- Without a conflict resolver it resolves no conflicts. With one, its checks are mechanical: they catch a lost line, not a lost meaning, so an `auto` merge is only as sound as the resolver's judgement, and every merge it applies is a commit a person can revert. A clean text merge can still combine contradictory edits in different places, so semantic conflicts need the same review as before.
- Alerts use macOS notifications when available, otherwise the log; only a merge conflict also reaches other machines, through its notice. Offline and authentication failures are logged and retried silently, as is a notice whose push fails.
- Run one syncer per checkout. Do not also run an editor's Git plugin on a timer.
- Conflict notices are named by `hostname -s`, so give each machine its own short host name. A machine renamed while in conflict leaves its old notice for a person to delete.
- Framework updates are still prepared in a review checkout under [updates.md](updates.md); the sync then brings the published result into the live checkout.
