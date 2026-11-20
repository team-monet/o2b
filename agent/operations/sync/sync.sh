#!/bin/sh
# Commit, merge, and push a live brain checkout. See ../sync.md.
set -u

self=$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")
root=$(git -C "$(dirname "$self")" rev-parse --show-toplevel) || exit 1
cd "$root" || exit 1

log() { printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*"; }
alert() {
	log "ATTENTION: $*"
	if command -v osascript >/dev/null 2>&1; then
		osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "O2B sync"' -e 'end run' "$*" >/dev/null 2>&1
	fi
	return 0
}

# Only a live brain has an upstream remote. A development checkout must never auto-publish the framework.
if ! git remote get-url upstream >/dev/null 2>&1; then
	log "refusing: $root has no upstream remote, so it is not a live brain"
	exit 2
fi

branch=$(git symbolic-ref --quiet --short HEAD) || { log "skip: detached HEAD"; exit 0; }
git_dir=$(git rev-parse --absolute-git-dir) || exit 1
host=$(hostname -s)
notice="agent/work/sync-conflict-$host.md"
# A merge prepared by the optional conflict resolver waits here until it is applied or replaced.
resolution=refs/o2b-sync/resolution

# One run at a time, so a scheduled run and the owner's `accept` never interleave. A rerun of this
# run (exec, below) keeps the process id and so keeps the lock.
lock="$git_dir/o2b-sync.lock"
busy_lock() { log "skip: another sync run ($1) is in progress"; [ "${2:-}" = accept ] && exit 1; exit 0; }
# Succeeds when this run holds the lock, ends the run when a live sync holds it, and fails when the
# lock is stale: left by a run that was killed, or naming a process id since reused.
take_lock() {
	mkdir "$lock" 2>/dev/null && return 0
	holder=$(cat "$lock/pid" 2>/dev/null)
	[ "$holder" = "$$" ] && return 0
	if [ -n "$holder" ] && ps -p "$holder" -o command= 2>/dev/null | grep -q 'sync\.sh'; then
		busy_lock "$holder" "$1"
	elif [ -z "$holder" ] && [ -z "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
		busy_lock "starting" "$1"
	fi
	return 1
}
if ! take_lock "${1:-}"; then
	# One run at a time takes a stale lock over, under a guard it holds until its own process id is
	# in the new lock. A run that waited behind it then sees a live holder rather than the stale lock.
	guard="$lock.takeover"
	if ! mkdir "$guard" 2>/dev/null; then
		# A guard older than a minute was left by a run killed mid-takeover; clear it for the next run.
		[ -n "$(find "$guard" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rmdir "$guard" 2>/dev/null
		busy_lock "taking over" "${1:-}"
	fi
	trap 'rmdir "$guard" 2>/dev/null' EXIT
	if ! take_lock "${1:-}"; then
		log "taking over a stale sync lock (${holder:-no pid})"
		rm -rf "$lock"
		mkdir "$lock" 2>/dev/null || busy_lock "taking over" "${1:-}"
	fi
	echo $$ >"$lock/pid"
	rmdir "$guard"
	trap - EXIT
fi
echo $$ >"$lock/pid"
resolver_pid="" watchdog="" wt=""
trap 'rm -rf "$lock"' EXIT
# Stopped mid-run (launchd bootout, logout): end a running resolver and its worktree with this run.
trap 'stop_resolver; exit 143' INT TERM

for f in index.lock MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
	if [ -e "$git_dir/$f" ]; then
		log "skip: git busy ($f)"
		[ "${1:-}" = accept ] && exit 1
		exit 0
	fi
done

# `sync.sh accept <commit>` is the owner's approval of the merge the resolver proposed; the run then
# applies it. It names the commit the notice showed, so a proposal replaced since is never applied.
if [ "${1:-}" = accept ]; then
	proposed=$(git rev-parse -q --verify "$resolution^{commit}") || { log "nothing to accept: no proposed merge"; exit 1; }
	given=$(git rev-parse -q --verify "${2:-}^{commit}" 2>/dev/null)
	if [ "$given" != "$proposed" ]; then
		log "refusing: the proposed merge is now $(git rev-parse --short=12 "$proposed"), not '${2:-}'; read the notice again"
		exit 1
	fi
	echo "$proposed" >"$git_dir/o2b-sync-accepted"
	log "accepted proposed merge $(git rev-parse --short "$proposed")"
fi

# Common credential formats only; this is a tripwire, not a secret scanner. An sk- key body is a long
# random run, while a slug is short words joined by hyphens, so sk- needs 20 characters in a row
# without a hyphen. sk- right after a slash starts a URL path segment or file name, not a key, so it
# is let through however long it runs.
secrets='((^|[^/])sk-[A-Za-z0-9_-]*[A-Za-z0-9_]{20,}|ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abpr]-[A-Za-z0-9-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)'

if [ -n "$(git status --porcelain)" ]; then
	git add -A || exit 1
	hits=$(git diff --cached -U0 --no-color --no-ext-diff |
		awk '/^\+\+\+ /{f=substr($0,7); next} /^\+/{print f "\t" $0}' |
		grep -E "$secrets" | cut -f1 | sort -u | tr '\n' ' ')
	if [ -n "$hits" ]; then
		git reset -q
		alert "Possible credential in: $hits- nothing committed until it is removed"
		exit 1
	fi
	git commit -q -m "sync: $host" || exit 1
	log "committed $(git rev-parse --short HEAD)"
fi

# The text depends only on the host, the checkout and the conflicting files, so every run that
# meets the same conflict writes the same blob.
notice_text() {
	files=$(printf '%s\n' "$1" | sed 's/.*/- `&`/')
	proposal=""
	if pending=$(git rev-parse -q --verify "$resolution^{commit}") && [ "$(decision_of "$pending")" = review ]; then
		accept="sh '$self' accept $pending"
		for_you=$(printf 'Brain sync on %s stopped at a merge conflict - review the proposed merge below and accept it with `%s` there, or merge origin/%s by hand in %s there' \
			"$host" "$accept" "$branch" "$root" | sed "s/'/''/g")
		proposal=$(cat <<EOF

## Proposed merge

The conflict resolver prepared merge \`$(git rev-parse --short=12 "$pending")\` on \`$host\` and left it for review, because it may drop or override what one side wrote. Its account:

$(summary_of "$pending" | sed 's/^/> /')

To see it: \`git -C '$root' show --cc $(git rev-parse --short=12 "$pending")\` on \`$host\`. To accept it there:

    $accept
EOF
)
	else
		for_you=$(printf 'Brain sync on %s stopped at a merge conflict - merge origin/%s by hand in %s there' \
			"$host" "$branch" "$root" | sed "s/'/''/g")
	fi
	cat <<EOF
---
for_you: '$for_you'
---
# Sync conflict on $host

**Governing parent:** [Auto-sync](../operations/sync.md).

Auto-sync on \`$host\` cannot merge \`origin/$branch\` into \`$root\`, so edits made there reach no other machine. Merge it by hand on that machine:

    cd '$root' && git merge origin/$branch

These files conflicted:

$files
$proposal

The first sync there that merges cleanly removes this file.
EOF
}

stop_resolver() {
	if [ -n "$watchdog" ]; then
		# Past the limit the watchdog is already ending the resolver; let it finish.
		if [ -n "${result:-}" ] && [ -e "$result.timeout" ]; then wait "$watchdog" 2>/dev/null; else kill_tree "$watchdog"; fi
	fi
	[ -n "$resolver_pid" ] && kill_tree "$resolver_pid" 2
	if [ -n "$wt" ]; then
		git worktree remove --force "$wt" 2>/dev/null
		rm -rf "$(dirname "$wt")"
		git worktree prune
	fi
	return 0
}

tree_of() {
	for child in $(pgrep -P "$1" 2>/dev/null); do tree_of "$child"; done
	echo "$1"
}
# Ends a process and its descendants. With a grace period, whatever ignores TERM for that long is
# then killed outright, so a resolver cannot outlive its limit by ignoring the signal.
kill_tree() {
	pids=$(tree_of "$1")
	kill $pids 2>/dev/null
	[ -n "${2:-}" ] || return 0
	sleep "$2"
	kill -9 $pids $(tree_of "$1") 2>/dev/null
	return 0
}

decision_of() { git cat-file commit "$1" | sed -n 's/^O2B-Resolution: //p' | tail -1; }
summary_of() {
	git log -1 --format=%b "$1" | grep -v '^O2B-Resolution:' |
		awk '{l[NR]=$0} END {n=NR; while (n > 0 && l[n] ~ /^[[:space:]]*$/) n--; for (i = 1; i <= n; i++) print l[i]}'
}

# Optional, per machine: `git config o2b.syncResolver '<command>'` names a program that resolves a
# conflicted merge. It runs once per remote revision, in a disposable worktree outside the live
# checkout, with the merge stopped at its conflicts. It edits and stages the conflicted files and
# writes O2B_SYNC_RESULT: a first line `auto` or `review`, then a short account of what each side
# wrote and what the merge keeps. The sync trusts none of it: the merge must leave every other path
# as Git merged it, no conflict marker or possible credential in the result, and `auto` stands only
# when every line either side added survives. Otherwise it waits for the owner as `review`.
# A proposal applies while it still merges with both this branch and origin.
proposal_stands() {
	git merge-tree --write-tree "$1" HEAD >/dev/null 2>&1 &&
		git merge-tree --write-tree "$1" "$remote" >/dev/null 2>&1
}
# A waiting proposal that no longer applies, because this branch or origin moved against it, is
# dropped before the notice is written, so the owner is never asked to accept a merge that cannot
# apply, and the resolver gets another try. Without merge-tree --write-tree (Git before 2.38) the
# proposal is kept and the resolver runs once per origin revision instead.
drop_stale_proposal() {
	pending=$(git rev-parse -q --verify "$resolution^{commit}") || return 0
	git merge-tree --write-tree HEAD HEAD >/dev/null 2>&1 || return 0
	proposal_stands "$pending" && return 0
	git update-ref -d "$resolution"
	rm -f "$git_dir/o2b-sync-accepted" "$git_dir/o2b-sync-resolver-tried"
	log "dropped proposed merge $(git rev-parse --short "$pending"): it no longer merges with this branch or origin"
}
run_resolver() {
	# Returns 0 only when it prepared a merge on this run.
	resolver=$(git config --get o2b.syncResolver) || return 2
	# A proposal still waiting for the owner stands while it still applies, so the merge the owner
	# reads in the notice is the one they accept.
	if pending=$(git rev-parse -q --verify "$resolution^{commit}") && proposal_stands "$pending"; then
		return 2
	fi
	[ "$(cat "$git_dir/o2b-sync-resolver-tried" 2>/dev/null)" = "$key" ] && return 2
	echo "$key" >"$git_dir/o2b-sync-resolver-tried"
	work=$(mktemp -d) || return 1
	wt="$work/merge"
	result="$work/result"
	git worktree add -q --detach "$wt" HEAD || { rm -rf "$work"; return 1; }
	resolve_in "$wt" "$result" "$resolver"
	status=$?
	[ $status -eq 0 ] || alert "Conflict resolver on $host prepared no merge - see the sync log; merge by hand as the notice says"
	git worktree remove --force "$wt" 2>/dev/null
	rm -rf "$work"
	git worktree prune
	wt=""
	return $status
}

resolve_in() {
	wt=$1 result=$2 resolver=$3
	ours=$(git -C "$wt" rev-parse HEAD)
	git -C "$wt" merge -q --no-edit "$remote" >/dev/null 2>&1 && { log "resolver: merge was clean in the worktree"; return 1; }
	git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null || return 1
	base=$(git merge-base "$ours" "$remote") || return 1
	conflicted=$(git -C "$wt" -c core.quotePath=false diff --name-only --diff-filter=U)
	# Every path Git merged by itself, with its blob; the resolver may not touch these.
	merged() { git -C "$wt" -c core.quotePath=false ls-files -s | awk -F '\t' '{split($1, m, " "); if (m[3] == 0) print}' | sort; }
	untouched=$(merged)
	log "resolver: running for $(printf '%s\n' "$conflicted" | wc -l | tr -d ' ') conflicted file(s)"
	limit=$(git config --get o2b.syncResolverTimeout || echo 900)
	case $limit in '' | *[!0-9]*) log "resolver: o2b.syncResolverTimeout is not whole seconds; using 900"; limit=900 ;; esac
	(cd "$wt" && O2B_SYNC_RESULT=$result O2B_SYNC_BRANCH=$branch O2B_SYNC_HOST=$host \
		O2B_SYNC_CONFLICTS=$conflicted exec sh -c "$resolver") </dev/null &
	resolver_pid=$!
	# A hung resolver would hold this machine's sync for good, since the scheduler starts no second run.
	(sleep "$limit" && touch "$result.timeout" && kill_tree "$resolver_pid" 10) >/dev/null 2>&1 &
	watchdog=$!
	wait "$resolver_pid"
	rc=$?
	# Once the limit is reached, the watchdog finishes ending the tree it captured: the resolver's own
	# shell may end on TERM while a child that ignores it lives on until the KILL.
	[ -e "$result.timeout" ] || kill_tree "$watchdog"
	wait "$watchdog" 2>/dev/null
	resolver_pid="" watchdog=""
	[ -e "$result.timeout" ] && { log "resolver: stopped after ${limit}s"; return 1; }
	[ $rc -eq 0 ] || { log "resolver: command failed"; return 1; }

	[ -z "$(git -C "$wt" ls-files -u)" ] || { log "resolver: left unmerged paths"; return 1; }
	git -C "$wt" diff --quiet || { log "resolver: left unstaged edits"; return 1; }
	now=$(merged)
	printf '%s\n' "$conflicted" >"$result.conflicted"
	if [ "$(printf '%s\n' "$now" | awk -F '\t' 'NR == FNR {c[$0]; next} !($2 in c)' "$result.conflicted" -)" != "$untouched" ]; then
		log "resolver: changed a path Git had merged"
		return 1
	fi
	printf '%s\n' "$conflicted" | while IFS= read -r f; do
		[ -f "$wt/$f" ] && grep -nE '^(<<<<<<<|>>>>>>>)( |$)' "$wt/$f" >/dev/null && echo "$f"
	done >"$result.markers"
	[ -s "$result.markers" ] && { log "resolver: conflict markers left in $(tr '\n' ' ' <"$result.markers")"; return 1; }
	# Only what the resolver wrote: the conflicted files, measured against this machine's side.
	hits=$(printf '%s\n' "$conflicted" | while IFS= read -r f; do
		git -C "$wt" diff --cached -U0 --no-color --no-ext-diff "$ours" -- "$f"
	done | awk '/^\+\+\+ /{f=substr($0,7); next} /^\+/{print f "\t" $0}' |
		grep -E "$secrets" | cut -f1 | sort -u | tr '\n' ' ')
	[ -z "$hits" ] || { alert "Conflict resolver wrote a possible credential in: $hits- not used"; return 1; }
	[ "$(git -C "$wt" rev-parse -q --verify MERGE_HEAD)" = "$remote" ] || { log "resolver: the merge is no longer in progress"; return 1; }

	decision=$(head -1 "$result" 2>/dev/null)
	summary=$(sed 1d "$result" 2>/dev/null)
	case $decision in auto | review) ;; *) log "resolver: no decision in its result"; return 1 ;; esac
	[ -n "$(printf '%s' "$summary" | tr -d '[:space:]')" ] || { log "resolver: no account in its result"; return 1; }
	# The account is published in the notice.
	printf '%s\n' "$summary" | grep -qE "$secrets" && { alert "Conflict resolver's account holds a possible credential - not used"; return 1; }
	# `auto` claims both sides' changes are in the result and nothing else. Check that, as counts of
	# non-blank lines: each line appears as often as the base plus what each side added or removed.
	# A line one side added must stay, and a line one side deleted must not come back.
	if [ "$decision" = auto ]; then
		off=$(printf '%s\n' "$conflicted" | while IFS= read -r f; do
			{
				git show "$base:$f" 2>/dev/null | sed 's/^/b /'
				git show "$ours:$f" 2>/dev/null | sed 's/^/o /'
				git show "$remote:$f" 2>/dev/null | sed 's/^/t /'
				[ -f "$wt/$f" ] && sed 's/^/r /' "$wt/$f"
			} | awk -v f="$f" '
				{ tag = substr($0, 1, 1); line = substr($0, 3) }
				line ~ /^[[:space:]]*$/ { next }
				{ n[tag, line]++; seen[line] }
				END {
					for (l in seen) {
						want = n["o", l] + n["t", l] - n["b", l]
						if (want < 0) want = 0
						if (n["r", l] != want) { print f; exit }
					}
				}'
		done | sort -u | tr '\n' ' ')
		if [ -n "$off" ]; then
			decision=review
			summary=$(printf '%s\n\nThe sync held this for review: the result does not keep exactly both sides'"'"' changes in %s' "$summary" "$off")
		fi
	fi
	git -C "$wt" commit -q -F - <<EOF || return 1
sync: $host resolved merge with origin/$branch

$summary

O2B-Resolution: $decision
EOF
	git update-ref "$resolution" "$(git -C "$wt" rev-parse HEAD)" || return 1
	log "resolver: prepared $(git rev-parse --short "$resolution") ($decision)"
}

# Apply a prepared merge that needs nobody (`auto`) or that the owner accepted.
apply_resolution() {
	pending=$(git rev-parse -q --verify "$resolution^{commit}") || return 0
	if [ "$(decision_of "$pending")" != auto ] && [ "$(cat "$git_dir/o2b-sync-accepted" 2>/dev/null)" != "$pending" ]; then
		return 0
	fi
	if git merge -q --no-edit "$pending"; then
		log "applied $(decision_of "$pending") resolution $(git rev-parse --short "$pending")"
		[ "$(decision_of "$pending")" = auto ] && alert "Resolved a sync conflict on its own - see merge $(git rev-parse --short "$pending")"
	elif [ -e "$git_dir/MERGE_HEAD" ]; then
		git merge --abort
		log "resolution $(git rev-parse --short "$pending") no longer applies; the resolver will try again"
		rm -f "$git_dir/o2b-sync-resolver-tried"
	else
		log "resolution deferred: files changed during sync"
		return 0
	fi
	git update-ref -d "$resolution"
	rm -f "$git_dir/o2b-sync-accepted"
}

# A machine that cannot merge cannot push its own commits, but it can still add one file on top of
# origin: a notice whose for_you puts the conflict on the owner's snapshot on every machine. It is
# committed locally too, with the same content, so the eventual merge takes it without a conflict.
publish_notice() {
	blob=$(notice_text "$1" | git hash-object -w --stdin) || return 1
	if [ "$(git rev-parse -q --verify "HEAD:$notice")" != "$blob" ]; then
		mkdir -p "$(dirname "$notice")" && git cat-file blob "$blob" >"$notice" &&
			git add -- "$notice" && git commit -q -m "sync: $host" -- "$notice" || return 1
	fi
	[ "$(git rev-parse -q --verify "$remote:$notice")" = "$blob" ] && return 0
	index="$git_dir/o2b-sync-notice-index"
	rm -f "$index" "$index.lock"
	tree=$(GIT_INDEX_FILE=$index git read-tree "$remote" &&
		GIT_INDEX_FILE=$index git update-index --add --cacheinfo "100644,$blob,$notice" &&
		GIT_INDEX_FILE=$index git write-tree)
	built=$?
	rm -f "$index" "$index.lock"
	[ $built -eq 0 ] || return 1
	commit=$(git commit-tree -p "$remote" -m "sync: $host cannot merge" "$tree") || return 1
	# Never forced: if origin moved since the fetch, the push fails and the next run retries.
	git push -q origin "$commit:refs/heads/$branch" || return 1
	remote=$commit
	log "published $notice"
}

apply_resolution

git fetch -q origin "$branch" || { log "fetch failed; retrying next run"; exit 1; }
remote=$(git rev-parse FETCH_HEAD)
# The remote revision as others left it: this machine's own notice commits on top do not count, so
# publishing or updating the notice neither alerts again nor runs the resolver again.
# Every machine's notice counts as its own, or two machines in conflict at once would each take the
# other's notice for news and run their resolvers in turn without end.
notice_only() {
	case $(git log -1 --format=%s "$1") in "sync: "*" cannot merge") ;; *) return 1 ;; esac
	[ -z "$(git diff-tree --no-commit-id --name-only -r "$1" | grep -v '^agent/work/sync-conflict-[^/]*\.md$')" ]
}
key=$remote
while notice_only "$key"; do key=$(git rev-parse -q --verify "$key^") || break; done

if ! git merge-base --is-ancestor "$remote" HEAD; then
	if ! git merge -q --no-edit "$remote"; then
		if [ -e "$git_dir/MERGE_HEAD" ]; then
			conflicts=$(git -c core.quotePath=false diff --name-only --diff-filter=U)
			git merge --abort
			drop_stale_proposal
			publish_notice "$conflicts" || log "conflict notice not published; retrying next run"
			# Alert once per remote revision rather than on every run.
			if [ "$(cat "$git_dir/o2b-sync-conflict" 2>/dev/null)" != "$key" ]; then
				echo "$key" >"$git_dir/o2b-sync-conflict"
				alert "Merge conflict with origin/$branch in $root - merge it by hand"
			fi
			if run_resolver && pending=$(git rev-parse -q --verify "$resolution^{commit}"); then
				[ "$(decision_of "$pending")" = review ] &&
					alert "A proposed merge for the sync conflict in $root waits for review - see $notice"
				# Act on it now rather than at the next interval: apply an automatic merge, or put the
				# proposal in the notice. Once only, so a run never loops.
				if [ -z "${O2B_SYNC_RERUN:-}" ]; then
					O2B_SYNC_RERUN=1 exec sh "$self"
				fi
			fi
		else
			log "merge deferred: files changed during sync"
		fi
		exit 1
	fi
	rm -f "$git_dir/o2b-sync-conflict"
	log "merged $(git rev-parse --short "$remote")"
fi

# Merged, so this machine's conflict notice no longer holds.
if git cat-file -e "HEAD:$notice" 2>/dev/null; then
	git rm -q -f -- "$notice" && git commit -q -m "sync: $host" -- "$notice" && log "removed $notice"
	rm -f "$git_dir/o2b-sync-conflict"
fi
# A proposal for a conflict that is now merged no longer applies.
if git rev-parse -q --verify "$resolution" >/dev/null && git merge-base --is-ancestor "$remote" HEAD; then
	git update-ref -d "$resolution"
	rm -f "$git_dir/o2b-sync-accepted" "$git_dir/o2b-sync-resolver-tried"
	log "dropped a proposed merge the branch no longer needs"
fi

if [ -n "$(git rev-list -1 "$remote..HEAD")" ]; then
	git push -q origin "HEAD:$branch" || { log "push failed; retrying next run"; exit 1; }
	log "pushed $(git rev-parse --short HEAD)"
fi

# Keep this machine's agent runtimes in step with the brain's skills and agent definitions. See ../skill-discovery.md.
runtime_sync="$root/agent/operations/runtime-sync/runtime_sync.py"
if [ -f "$runtime_sync" ]; then
	if command -v python3 >/dev/null 2>&1; then
		rm -f "$git_dir/o2b-runtime-sync-no-python"
		python3 "$runtime_sync" --brain "$root" --state "$git_dir/o2b-runtime-sync" ||
			alert "Agent runtimes on $host need attention - see the sync log"
	elif [ ! -e "$git_dir/o2b-runtime-sync-no-python" ]; then
		touch "$git_dir/o2b-runtime-sync-no-python"
		alert "Runtime sync needs python3, which this sync cannot find; agent runtimes are not being updated"
	fi
fi
