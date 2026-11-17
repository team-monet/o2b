#!/bin/sh
# A conflict resolver for sync.sh that asks Claude Code to resolve the conflicted files. See ../sync.md.
# Enable it on one machine:  git config o2b.syncResolver "sh '<live-checkout>/agent/operations/sync/resolve-with-claude.sh'"
# sync.sh runs it in a disposable worktree with the merge stopped at its conflicts, and sets
# O2B_SYNC_RESULT, O2B_SYNC_CONFLICTS, O2B_SYNC_BRANCH, O2B_SYNC_HOST and O2B_SYNC_BRAIN.
set -u

: "${O2B_SYNC_RESULT:?run by sync.sh}"
command -v claude >/dev/null 2>&1 || { echo "resolver: claude is not on the PATH" >&2; exit 1; }

# A scheduled run cannot renew an interactive sign-in, so it uses a long-lived token from
# `claude setup-token`. Keep it in the macOS keychain rather than in the brain or the launchd job:
#   security add-generic-password -a "$USER" -s o2b-sync-claude -w
if [ -z "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && command -v security >/dev/null 2>&1; then
	token=$(security find-generic-password -a "$USER" -s o2b-sync-claude -w 2>/dev/null) &&
		CLAUDE_CODE_OAUTH_TOKEN=$token && export CLAUDE_CODE_OAUTH_TOKEN
fi

prompt=$(cat <<EOF
You are resolving a Git merge conflict in a Markdown brain that a person and their agents share. Your working directory is a disposable worktree of that brain, with a merge of origin/$O2B_SYNC_BRANCH stopped at its conflicts. "Ours" is what the machine $O2B_SYNC_HOST wrote; "theirs" is what reached origin from elsewhere.

These files conflicted:
$O2B_SYNC_CONFLICTS

For each one, read both sides and their history (git log --merge -p -- <file>, git show :1:<file>, :2:<file>, :3:<file>), then write the merged file and stage it with git add. Touch no other file.

What matters:
- Nothing the owner decided may disappear silently. Where the two sides record different decisions, keep the later one by its date and say what the other side said.
- Where the sides add different things, keep both.
- Keep the file's own structure and voice; do not rewrite beyond what the merge needs.

Then decide who should finish it:
- auto: every side's content is kept and nothing contradicts, for example additions to different places or one side extending the other.
- review: anything was dropped, overridden or chosen between, or you are unsure.

End your reply with a line that is exactly "DECISION: auto" or "DECISION: review", followed by a short account, in plain sentences, of what each side wrote and what the merged file keeps and drops. The owner reads that account to approve the merge.
EOF
)

out=$(claude -p "$prompt" --permission-mode acceptEdits \
	--allowedTools "Read,Edit,Write,Glob,Grep,Bash(git add:*),Bash(git diff:*),Bash(git show:*),Bash(git log:*),Bash(git status:*)" \
	--output-format text) || { echo "resolver: claude failed" >&2; exit 1; }

# Everything from the decision line on is the result; the line itself becomes `auto` or `review`.
printf '%s\n' "$out" | awk '
	/^DECISION: (auto|review)[[:space:]]*$/ { found = 1; sub(/^DECISION: /, ""); sub(/[[:space:]]+$/, ""); print; next }
	found { print }
' >"$O2B_SYNC_RESULT"
[ -s "$O2B_SYNC_RESULT" ] || { echo "resolver: no decision line in claude's reply" >&2; exit 1; }
