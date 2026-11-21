#!/bin/sh
# Exercise sync.sh against throwaway repositories: two live clones of one remote, plus a development clone.
# Usage: test.sh   (needs git; touches nothing outside a temporary directory)
set -u

sync_src=$(cd "$(dirname "$0")" && pwd -P)/sync.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0
check() {
	if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi
}

# Record alerts instead of showing notifications.
mkdir "$tmp/bin"
printf '#!/bin/sh\nfor a; do last=$a; done\necho "$last" >>"%s/alerts"\n' "$tmp" >"$tmp/bin/osascript"
chmod +x "$tmp/bin/osascript"
PATH="$tmp/bin:$PATH"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
alerts() { cat "$tmp/alerts" 2>/dev/null | wc -l | tr -d ' '; }

git init -q --bare -b main "$tmp/remote.git"
git init -q --bare -b main "$tmp/framework.git"
git clone -q "$tmp/remote.git" "$tmp/a" 2>/dev/null
mkdir -p "$tmp/a/agent/operations/sync"
cp "$sync_src" "$tmp/a/agent/operations/sync/sync.sh"
printf 'line\n' >"$tmp/a/note.md"
git -C "$tmp/a" add -A && git -C "$tmp/a" commit -q -m init && git -C "$tmp/a" push -q origin main
git clone -q "$tmp/remote.git" "$tmp/b"
git clone -q "$tmp/remote.git" "$tmp/dev"
git -C "$tmp/a" remote add upstream "$tmp/framework.git"
git -C "$tmp/b" remote add upstream "$tmp/framework.git"
# Each clone stands for its own machine, so each run sees the clone's name as its host name.
run() {
	mkdir -p "$tmp/host-$1"
	printf '#!/bin/sh\necho %s\n' "$1" >"$tmp/host-$1/hostname"
	chmod +x "$tmp/host-$1/hostname"
	PATH="$tmp/host-$1:$PATH" sh "$tmp/$1/agent/operations/sync/sync.sh" >>"$tmp/log" 2>&1
}
head_of() { git -C "$tmp/$1" rev-parse "${2:-HEAD}"; }
remote_head() { git -C "$tmp/remote.git" rev-parse main; }

before=$(head_of a)
run a
check "idle run changes nothing" '[ "$(head_of a)" = "$before" ]'

printf 'from a\n' >"$tmp/a/a.md"
run a
check "local change is committed and pushed" '[ "$(remote_head)" = "$(head_of a)" ] && [ "$(head_of a)" != "$before" ]'

run b
check "other clone pulls it" '[ -f "$tmp/b/a.md" ] && [ "$(head_of b)" = "$(remote_head)" ]'

printf 'x\n' >"$tmp/a/x.md"
printf 'y\n' >"$tmp/b/y.md"
run a && run b && run a
check "different files on both sides merge and converge" '[ -f "$tmp/a/y.md" ] && [ -f "$tmp/b/x.md" ] && [ "$(head_of a)" = "$(head_of b)" ] && [ "$(head_of a)" = "$(remote_head)" ]'

printf 'a version\n' >"$tmp/a/note.md"
printf 'b version\n' >"$tmp/b/note.md"
run a
pushed=$(remote_head)
touch "$tmp/b/.git/o2b-sync-notice-index.lock"  # left by an interrupted run; must not block the notice
run b
status=$?
notice=agent/work/sync-conflict-b.md
check "conflict exits nonzero" '[ $status -ne 0 ]'
check "conflict leaves no merge in progress" '[ ! -e "$tmp/b/.git/MERGE_HEAD" ] && [ "$(cat "$tmp/b/note.md")" = "b version" ]'
check "conflict pushes only its notice, on top of origin" '[ "$(git -C "$tmp/remote.git" rev-parse main^)" = "$pushed" ] && [ "$(git -C "$tmp/remote.git" diff --name-only "$pushed" main)" = "$notice" ]'
check "conflicting commits stay local" '[ "$(git -C "$tmp/remote.git" rev-list --no-walk --parents main | wc -w | tr -d " ")" = 2 ] && [ "$(git -C "$tmp/remote.git" show main:note.md)" = "a version" ]'
check "notice asks the owner to merge, naming host, place and files" 'git -C "$tmp/remote.git" show "main:$notice" >"$tmp/notice" && grep -q "^for_you: .*sync on b .*merge origin/main by hand in $(git -C "$tmp/b" rev-parse --show-toplevel) there" "$tmp/notice" && grep -q "^- \`note.md\`$" "$tmp/notice"'
check "conflicting clone holds the same notice, committed" '[ "$(git -C "$tmp/b" rev-parse "HEAD:$notice")" = "$(git -C "$tmp/remote.git" rev-parse "main:$notice")" ] && [ -z "$(git -C "$tmp/b" status --porcelain)" ]'
check "conflict alerts once" '[ "$(alerts)" = 1 ]'
published=$(remote_head)
run b
check "repeated conflict neither alerts nor publishes again" '[ "$(alerts)" = 1 ] && [ "$(remote_head)" = "$published" ]'
run a
check "other clone receives the notice" '[ -f "$tmp/a/$notice" ] && [ "$(head_of a)" = "$(remote_head)" ]'
printf 'more from a\n' >"$tmp/a/more.md"
run a
moved=$(remote_head)
run b
check "origin moving on alerts again but publishes no second notice" '[ "$(alerts)" = 2 ] && [ "$(remote_head)" = "$moved" ]'
original=$(git -C "$tmp/remote.git" rev-parse "main:$notice")
printf 'edited elsewhere\n' >>"$tmp/a/$notice"
run a
run b
run b
check "notice edited elsewhere is restored while the conflict stands" '[ "$(git -C "$tmp/remote.git" rev-parse "main:$notice")" = "$original" ]'

# The owner merges by hand; only their own edits conflict, not the notice both sides carry.
git -C "$tmp/b" merge -q --no-edit origin/main >/dev/null 2>&1
check "hand merge conflicts only in the edited file, keeping the notice" '[ "$(git -C "$tmp/b" diff --name-only --diff-filter=U)" = "note.md" ] && [ -f "$tmp/b/$notice" ]'
printf 'merged\n' >"$tmp/b/note.md"
git -C "$tmp/b" add note.md && git -C "$tmp/b" commit -q --no-edit
run b
check "clean sync after the merge removes the notice and pushes" '[ ! -e "$tmp/b/$notice" ] && ! git -C "$tmp/remote.git" cat-file -e "main:$notice" 2>/dev/null && [ "$(head_of b)" = "$(remote_head)" ]'
run a
check "other clone loses the notice" '[ ! -e "$tmp/a/$notice" ] && [ "$(head_of a)" = "$(remote_head)" ]'

# The notice push is never forced: a commit that reaches origin between the fetch and that push
# survives, and the next run publishes the same notice on top of it. The conflict is in a file whose
# name is not ASCII, which the notice lists as written.
printf 'a again\n' >"$tmp/a/노트.md"
printf 'b again\n' >"$tmp/b/노트.md"
run a
printf 'racing\n' >"$tmp/a/race.md"
git -C "$tmp/a" add race.md && git -C "$tmp/a" commit -q -m race
raced=$(head_of a)
real_git=$(command -v git)
mkdir "$tmp/race"
cat >"$tmp/race/git" <<EOF
#!/bin/sh
# Clone a pushes its commit just before the first push of the run.
if [ "\$1" = push ] && [ -e "$tmp/race/armed" ]; then
	rm "$tmp/race/armed"
	"$real_git" -C "$tmp/a" push -q origin main
fi
exec "$real_git" "\$@"
EOF
chmod +x "$tmp/race/git"
touch "$tmp/race/armed"
(PATH="$tmp/race:$PATH"; run b)
check "a commit that reaches origin first is not overwritten" '[ ! -e "$tmp/race/armed" ] && [ "$(remote_head)" = "$raced" ] && git -C "$tmp/b" cat-file -e "HEAD:$notice"'
waiting=$(git -C "$tmp/b" rev-parse "HEAD:$notice")
run b
check "next run publishes the same notice on top of it" '[ "$(git -C "$tmp/remote.git" rev-parse main^)" = "$raced" ] && [ "$(git -C "$tmp/remote.git" rev-parse "main:$notice")" = "$waiting" ]'
check "notice lists a non-ASCII path as written" 'git -C "$tmp/remote.git" show "main:$notice" | grep -q "^- \`노트.md\`$"'
git -C "$tmp/b" merge -q --no-edit origin/main >/dev/null 2>&1
printf 'merged again\n' >"$tmp/b/노트.md"
git -C "$tmp/b" add 노트.md && git -C "$tmp/b" commit -q --no-edit
run b && run a
check "second conflict clears the same way" '[ ! -e "$tmp/a/$notice" ] && [ ! -e "$tmp/b/$notice" ] && [ "$(head_of a)" = "$(head_of b)" ] && [ "$(head_of a)" = "$(remote_head)" ]'

# The optional conflict resolver. Stand-in resolvers act on the conflicted files the sync names.
mkdir "$tmp/resolvers"
cat >"$tmp/resolvers/both.sh" <<'EOF'
# Keeps both sides' lines and claims nothing was lost.
printf '%s\n' "$O2B_SYNC_CONFLICTS" | while IFS= read -r f; do
	{ git show ":2:$f"; git show ":3:$f"; } >"$f" && git add -- "$f"
done
printf 'auto\nBoth sides kept.\n' >"$O2B_SYNC_RESULT"
EOF
cat >"$tmp/resolvers/revive.sh" <<'EOF'
# Keeps both sides but also brings back what a side deleted, and claims auto.
printf '%s\n' "$O2B_SYNC_CONFLICTS" | while IFS= read -r f; do
	{ git show ":1:$f"; git show ":2:$f"; git show ":3:$f"; } | awk '!seen[$0]++' >"$f" && git add -- "$f"
done
printf 'auto\nKept everything.\n' >"$O2B_SYNC_RESULT"
EOF
cat >"$tmp/resolvers/both-review.sh" <<'EOF'
# Keeps both sides, but leaves the merge for review.
printf '%s\n' "$O2B_SYNC_CONFLICTS" | while IFS= read -r f; do
	{ git show ":2:$f"; git show ":3:$f"; } >"$f" && git add -- "$f"
done
printf 'review\nBoth sides kept.\n' >"$O2B_SYNC_RESULT"
EOF
cat >"$tmp/resolvers/deaf.sh" <<'EOF'
# Never finishes. Its own shell ends on TERM, but its child ignores TERM and would outlive it.
(trap '' TERM; exec sleep 60) &
echo $! >"$(dirname "$0")/deaf-child"
wait
EOF
cat >"$tmp/resolvers/hang.sh" <<'EOF'
# Never finishes, and counts its starts.
echo started >>"$(dirname "$0")/hang-starts"
sleep 60
EOF
cat >"$tmp/resolvers/ours.sh" <<'EOF'
# Keeps only this machine's side, yet claims auto.
printf '%s\n' "$O2B_SYNC_CONFLICTS" | while IFS= read -r f; do git checkout --ours -- "$f" && git add -- "$f"; done
printf 'auto\nKept ours.\n' >"$O2B_SYNC_RESULT"
EOF
cat >"$tmp/resolvers/stray.sh" <<'EOF'
# Resolves, but also edits a file Git had merged.
printf '%s\n' "$O2B_SYNC_CONFLICTS" | while IFS= read -r f; do git checkout --ours -- "$f" && git add -- "$f"; done
printf 'stray\n' >>stray.md && git add stray.md
printf 'review\nKept ours.\n' >"$O2B_SYNC_RESULT"
EOF
cat >"$tmp/resolvers/markers.sh" <<'EOF'
# Stages the file with its conflict markers still in it.
printf '%s\n' "$O2B_SYNC_CONFLICTS" | while IFS= read -r f; do git add -- "$f"; done
printf 'review\nDone.\n' >"$O2B_SYNC_RESULT"
EOF
use_resolver() { git -C "$tmp/b" config o2b.syncResolver "sh '$tmp/resolvers/$1.sh'"; }
conflict_on() {
	printf 'a %s\n' "$1" >"$tmp/a/$1.md"
	printf 'b %s\n' "$1" >"$tmp/b/$1.md"
	run a
}
converged() { [ ! -e "$tmp/a/$notice" ] && [ ! -e "$tmp/b/$notice" ] && [ "$(head_of a)" = "$(head_of b)" ] && [ "$(head_of a)" = "$(remote_head)" ]; }
no_proposal() { ! git -C "$tmp/b" rev-parse -q --verify refs/o2b-sync/resolution >/dev/null; }
resolver_runs() { grep -c "resolver: running" "$tmp/log"; }

use_resolver both
conflict_on r1
run b
check "auto resolution is applied and pushed in the same run" '[ "$(cat "$tmp/b/r1.md")" = "$(printf "b r1\na r1")" ] && [ "$(head_of b)" = "$(remote_head)" ] && [ ! -e "$tmp/b/$notice" ]'
check "auto resolution leaves no worktree or proposal behind" '[ "$(git -C "$tmp/b" worktree list | wc -l | tr -d " ")" = 1 ] && no_proposal'
run a
check "auto resolution converges both clones" 'converged'
runs=$(resolver_runs)
printf 'r1 again\n' >>"$tmp/b/r1.md"
run b
run a
check "a clean run does not call the resolver" '[ "$(resolver_runs)" = "$runs" ] && converged'

use_resolver ours
conflict_on r2
alerts_before=$(alerts)
run b
check "auto that drops a side's lines is held for review" '[ "$(cat "$tmp/b/r2.md")" = "b r2" ] && git -C "$tmp/b" rev-parse -q --verify refs/o2b-sync/resolution >/dev/null && [ "$(git -C "$tmp/b" cat-file commit refs/o2b-sync/resolution | sed -n "s/^O2B-Resolution: //p")" = review ]'
check "the proposal reaches origin in the notice" 'git -C "$tmp/remote.git" show "main:$notice" >"$tmp/notice" && grep -q "^## Proposed merge" "$tmp/notice" && grep -q "^> Kept ours." "$tmp/notice" && grep -q "^for_you: .*sync.sh.. accept" "$tmp/notice" && grep -q "^for_you: .*merge origin/main by hand in" "$tmp/notice"'
check "the proposal alerts once, after the conflict alert" '[ "$(alerts)" = $((alerts_before + 2)) ] && tail -1 "$tmp/alerts" | grep -q "waits for review"'
held=$(head_of b)
alerts_before=$(alerts)
runs=$(resolver_runs)
run b
check "a held proposal is neither applied, alerted nor re-resolved" '[ "$(head_of b)" = "$held" ] && [ "$(alerts)" = "$alerts_before" ] && [ "$(resolver_runs)" = "$runs" ]'
accept() { (PATH="$tmp/host-b:$PATH" sh "$tmp/b/agent/operations/sync/sync.sh" accept "$@" >>"$tmp/log" 2>&1); }
proposal=$(git -C "$tmp/b" rev-parse refs/o2b-sync/resolution)
check "the notice names the exact proposal to accept" 'grep -q "^for_you: .* accept $proposal" "$tmp/notice"'
printf 'unrelated\n' >"$tmp/a/unrelated.md"
run a
run b
check "a proposal that still merges stands when origin moves" '[ "$(git -C "$tmp/b" rev-parse refs/o2b-sync/resolution)" = "$proposal" ]'
accept
status=$?
check "accept without naming the proposal is refused" '[ $status -ne 0 ] && [ -e "$tmp/b/$notice" ] && [ ! -e "$tmp/b/.git/o2b-sync-accepted" ]'
accept 0123456789abcdef0123456789abcdef01234567
status=$?
check "accept naming another commit is refused" '[ $status -ne 0 ] && [ -e "$tmp/b/$notice" ] && [ ! -e "$tmp/b/.git/o2b-sync-accepted" ]'
touch "$tmp/b/.git/MERGE_HEAD"
accept "$proposal"
status=$?
rm "$tmp/b/.git/MERGE_HEAD"
check "accept while git is busy fails and records nothing" '[ $status -ne 0 ] && [ ! -e "$tmp/b/.git/o2b-sync-accepted" ]'
accept "$proposal"
check "accept applies the proposal and clears the notice" '[ "$(cat "$tmp/b/r2.md")" = "b r2" ] && [ "$(head_of b)" = "$(remote_head)" ] && [ ! -e "$tmp/b/$notice" ] && no_proposal'
run a
check "accepted proposal converges both clones" 'converged'

use_resolver stray
conflict_on r3
run b
check "a resolver that edits a merged path is not used" 'no_proposal && [ ! -e "$tmp/b/stray.md" ] && grep -q "resolver: changed a path Git had merged" "$tmp/log"'
use_resolver markers
printf 'more\n' >>"$tmp/a/r3.md"
run a
run b
check "a resolver that leaves conflict markers is not used" 'no_proposal && grep -q "resolver: conflict markers left in r3.md" "$tmp/log"'
use_resolver both
runs=$(resolver_runs)
run b
check "the resolver runs once per remote revision" 'no_proposal && [ -e "$tmp/b/$notice" ] && [ "$(resolver_runs)" = "$runs" ]'
printf 'moved\n' >"$tmp/a/moved.md"
run a
run b
run a
check "origin moving gives the resolver another try, which settles it" 'converged && [ -f "$tmp/b/moved.md" ]'

use_resolver revive
printf 'keep\ndrop me\nstatus: open\n' >"$tmp/a/r4.md"
run a
run b
printf 'keep\nstatus: done\n' >"$tmp/b/r4.md"
printf 'keep\ndrop me\nstatus: blocked\n' >"$tmp/a/r4.md"
run a
run b
check "auto that brings back a deleted line is held for review" '[ "$(git -C "$tmp/b" cat-file commit refs/o2b-sync/resolution | sed -n "s/^O2B-Resolution: //p")" = review ] && [ "$(cat "$tmp/b/r4.md")" = "$(printf "keep\nstatus: done")" ]'
git -C "$tmp/b" merge -q --no-edit origin/main >/dev/null 2>&1
printf 'keep\nstatus: done\n' >"$tmp/b/r4.md"
git -C "$tmp/b" add r4.md && git -C "$tmp/b" commit -q --no-edit
run b
run a
check "a hand merge clears a waiting proposal" 'converged && no_proposal'

# A waiting proposal that a later local edit conflicts with no longer applies: it is dropped and
# the resolver tries again from the current branch, rather than asking the owner to accept it.
use_resolver both-review
conflict_on r6
run b
stale=$(git -C "$tmp/b" rev-parse refs/o2b-sync/resolution)
printf 'b r6, edited later\n' >"$tmp/b/r6.md"
runs=$(resolver_runs)
run b
check "a proposal the local branch has moved against is dropped and resolved again" 'fresh=$(git -C "$tmp/b" rev-parse -q --verify refs/o2b-sync/resolution) && [ "$fresh" != "$stale" ] && [ "$(resolver_runs)" = $((runs + 1)) ] && git -C "$tmp/b" merge-tree --write-tree "$fresh" HEAD >/dev/null && grep -q "dropped proposed merge $(git -C "$tmp/b" rev-parse --short "$stale")" "$tmp/log" && git -C "$tmp/b" show "HEAD:$notice" | grep -q "accept $fresh"'
accept "$(git -C "$tmp/b" rev-parse refs/o2b-sync/resolution)"
run a
check "the fresh proposal accepted converges both clones" 'converged && no_proposal'

use_resolver hang
git -C "$tmp/b" config o2b.syncResolverTimeout 2
conflict_on r5
started=$(date +%s)
run b
check "a hung resolver is stopped and leaves the conflict to a person" '[ $(( $(date +%s) - started )) -lt 30 ] && no_proposal && [ -e "$tmp/b/$notice" ] && grep -q "resolver: stopped after 2s" "$tmp/log" && [ "$(git -C "$tmp/b" worktree list | wc -l | tr -d " ")" = 1 ]'
use_resolver deaf
printf 'deaf\n' >>"$tmp/a/r5.md"
run a
started=$(date +%s)
run b
check "a resolver child that ignores TERM is killed after a grace period" '[ $(( $(date +%s) - started )) -lt 30 ] && [ "$(grep -c "resolver: stopped after 2s" "$tmp/log")" = 2 ] && ! pgrep -f "$tmp/resolvers/deaf.sh" >/dev/null && ! kill -0 "$(cat "$tmp/resolvers/deaf-child")" 2>/dev/null && [ "$(git -C "$tmp/b" worktree list | wc -l | tr -d " ")" = 1 ] && [ ! -e "$tmp/b/.git/o2b-sync.lock" ]'
use_resolver hang
git -C "$tmp/b" config --unset o2b.syncResolverTimeout
# Stopped mid-run, the run takes its resolver and worktree with it and leaves no lock.
printf 'more\n' >>"$tmp/a/r5.md"
run a
starts=$(cat "$tmp/resolvers/hang-starts" 2>/dev/null | wc -l)
(PATH="$tmp/host-b:$PATH" exec sh "$tmp/b/agent/operations/sync/sync.sh" >>"$tmp/log" 2>&1) &
stopped=$!
i=0
while [ "$(cat "$tmp/resolvers/hang-starts" 2>/dev/null | wc -l)" -le "$starts" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
hung=$(pgrep -f "$tmp/resolvers/hang.sh")
kill -TERM "$stopped"
wait "$stopped" 2>/dev/null
sleep 1
check "a run stopped mid-resolve leaves no resolver, worktree or lock" '[ -n "$hung" ] && ! kill -0 $hung 2>/dev/null && [ "$(git -C "$tmp/b" worktree list | wc -l | tr -d " ")" = 1 ] && [ ! -e "$tmp/b/.git/o2b-sync.lock" ]'
git -C "$tmp/b" merge -q --no-edit origin/main >/dev/null 2>&1
printf 'merged\n' >"$tmp/b/r5.md"
git -C "$tmp/b" add r5.md && git -C "$tmp/b" commit -q --no-edit
run b
run a
git -C "$tmp/b" config --unset o2b.syncResolver

# The lock: a live run holds it; one left by a killed run, or naming a process id since reused, does not.
mkdir "$tmp/b/.git/o2b-sync.lock"
sleep 30 &
reused=$!
echo "$reused" >"$tmp/b/.git/o2b-sync.lock/pid"
printf 'after a crash\n' >"$tmp/b/crash.md"
run b
check "a lock naming a reused process id is taken over" 'git -C "$tmp/b" cat-file -e HEAD:crash.md && [ ! -e "$tmp/b/.git/o2b-sync.lock" ]'
kill "$reused" 2>/dev/null
cp "$tmp/b/agent/operations/sync/sync.sh" "$tmp/fake-sync.sh"
printf 'sleep 30\n' >"$tmp/fake-sync.sh"
sh "$tmp/fake-sync.sh" &
holder=$!
mkdir "$tmp/b/.git/o2b-sync.lock" && echo "$holder" >"$tmp/b/.git/o2b-sync.lock/pid"
printf 'while held\n' >"$tmp/b/held.md"
run b
check "a lock held by a running sync is respected" '! git -C "$tmp/b" cat-file -e HEAD:held.md 2>/dev/null && grep -q "skip: another sync run ($holder)" "$tmp/log"'
kill "$holder" 2>/dev/null
wait "$holder" 2>/dev/null
rm -rf "$tmp/b/.git/o2b-sync.lock"
run b
run a

# A stale lock is taken over by one run at a time, under a guard; a guard left by a run killed
# mid-takeover is cleared after a minute, so the next run can take the lock over.
mkdir "$tmp/b/.git/o2b-sync.lock" "$tmp/b/.git/o2b-sync.lock.takeover"
echo 999999 >"$tmp/b/.git/o2b-sync.lock/pid"
printf 'during a takeover\n' >"$tmp/b/guarded.md"
run b
check "a run waits while another takes a stale lock over" '! git -C "$tmp/b" cat-file -e HEAD:guarded.md 2>/dev/null && grep -q "skip: another sync run (taking over)" "$tmp/log" && [ -d "$tmp/b/.git/o2b-sync.lock.takeover" ]'
touch -t 202001010000 "$tmp/b/.git/o2b-sync.lock.takeover"
run b
run b
check "a guard left by a killed takeover is cleared and the lock taken over" 'git -C "$tmp/b" cat-file -e HEAD:guarded.md && [ ! -e "$tmp/b/.git/o2b-sync.lock" ] && [ ! -e "$tmp/b/.git/o2b-sync.lock.takeover" ]'
run a

# Two machines in conflict at once, each with a resolver that leaves its merge for review, settle
# rather than taking each other's notices for news.
git clone -q "$tmp/remote.git" "$tmp/c"
git -C "$tmp/c" remote add upstream "$tmp/framework.git"
git -C "$tmp/b" config o2b.syncResolver "sh '$tmp/resolvers/ours.sh'"
git -C "$tmp/c" config o2b.syncResolver "sh '$tmp/resolvers/ours.sh'"
printf 'a r6\n' >"$tmp/a/r6.md"
printf 'b r6\n' >"$tmp/b/r6.md"
printf 'c r6\n' >"$tmp/c/r6.md"
run a
run b; run c; run b; run c
runs=$(resolver_runs)
settled=$(remote_head)
alerts_before=$(alerts)
run b; run c; run b; run c
check "two machines in conflict at once settle" '[ "$(resolver_runs)" = "$runs" ] && [ "$(remote_head)" = "$settled" ] && [ "$(alerts)" = "$alerts_before" ]'
for m in b c; do
	git -C "$tmp/$m" config --unset o2b.syncResolver
	git -C "$tmp/$m" fetch -q origin
	if ! git -C "$tmp/$m" merge -q --no-edit origin/main >/dev/null 2>&1; then
		printf 'merged\n' >"$tmp/$m/r6.md"
		git -C "$tmp/$m" add -A && git -C "$tmp/$m" commit -q --no-edit
	fi
	run "$m"
done
run b; run c; run a
check "both clear by hand and all three converge" 'converged && [ "$(head_of c)" = "$(head_of a)" ] && [ ! -e "$tmp/c/agent/work/sync-conflict-c.md" ]'

# companies/.gitignore keeps a company's files out of Git, through sync's own add as well.
mkdir -p "$tmp/a/companies/acme/knowledge"
cp "$(dirname "$sync_src")/../../../companies/.gitignore" "$tmp/a/companies/.gitignore"
printf 'note\n' >"$tmp/a/companies/acme/knowledge/note.md"
printf 'scan\n' >"$tmp/a/companies/acme/knowledge/scan.pdf"
run a
check "company Markdown reaches the remote" 'git -C "$tmp/remote.git" cat-file -e main:companies/acme/knowledge/note.md'
check "a company's other files stay out of Git" '! git -C "$tmp/remote.git" cat-file -e main:companies/acme/knowledge/scan.pdf 2>/dev/null && [ -f "$tmp/a/companies/acme/knowledge/scan.pdf" ]'

before=$(head_of a)
token="ghp_$(printf '%036d' 0 | tr 0 a)"
printf 'key: %s\n' "$token" >"$tmp/a/leak.md"
run a
check "possible credential blocks the commit" '[ "$(head_of a)" = "$before" ] && [ -f "$tmp/a/leak.md" ] && [ -z "$(git -C "$tmp/a" diff --cached --name-only)" ]'
check "possible credential alerts with the file name" 'tail -1 "$tmp/alerts" | grep -q leak.md'
rm "$tmp/a/leak.md"

printf 'busy\n' >"$tmp/a/busy.md"
touch "$tmp/a/.git/index.lock"
run a
check "busy git skips the run" '[ "$(head_of a)" = "$before" ]'
rm "$tmp/a/.git/index.lock" "$tmp/a/busy.md"

# A slug after sk- is short words joined by hyphens, so it passes wherever it sits, while keys in the
# usual places are still caught. Each case syncs one line in a file of its own. Key-shaped text is
# assembled here, so that this file does not trip the check it tests.
case_n=0
sync_line() {
	case_n=$((case_n + 1))
	printf '%s\n' "$1" >"$tmp/a/case-$case_n.md"
	case_before=$(head_of a)
	run a
}
committed() {
	sync_line "$1"
	[ "$(head_of a)" != "$case_before" ]
	moved=$?
	# A wrongly blocked line would otherwise block every later case too.
	[ "$moved" -eq 0 ] || rm -f "$tmp/a/case-$case_n.md"
	return $moved
}
blocked() {
	sync_line "$1"
	[ "$(head_of a)" = "$case_before" ] && tail -1 "$tmp/alerts" | grep -qF "case-$case_n.md"
	held=$?
	rm -f "$tmp/a/case-$case_n.md"
	return $held
}
sk=sk
alnum=aB3dE5gH7k
key48="${sk}-$alnum$alnum$alnum$alnum${alnum%??}"
mixed="${alnum}_${alnum}-${alnum}_${alnum}-$alnum"
url="https://news.example.com/2026/10/15/${sk}-acme-third-quarter-profit-cloud-demand.html"
check "URL whose path starts with sk- is committed" 'committed "$url"'
check "that URL in a Markdown link is committed" 'committed "[Acme posts record third-quarter profit]($url)"'
check "that URL in a sentence is committed" 'committed "Acme beat estimates on cloud demand, Example News reported at $url on Thursday."'
long="https://news.example.com/2026/10/15/${sk}-acmeandglobexnewsupplydeal.html"
check "URL path segment with a long unbroken slug after sk- is committed" 'committed "$long"'
check "word ending in sk before a hyphenated slug is committed" 'committed "Compare the ri${sk}-adjusted-return-on-capital-model with last year."'
note="${sk}-acme-pricing-outlook.md"
check "relative link to a note whose name starts with sk- is committed" 'committed "[notes]($note)"'
check "that file name in prose is committed" 'committed "See $note for the numbers."'
check "heading anchor starting with sk- is committed" 'committed "[Q3](#${sk}-acme-third-quarter-results)"'
check "search query value starting with sk- is committed" 'committed "https://www.google.com/search?q=${sk}-acme-third-quarter-results"'
check "sk- key at line start is blocked" 'blocked "$key48"'
check "sk- key after a space is blocked" 'blocked "token $key48"'
check "sk- key after = is blocked" 'blocked "OPENAI_API_KEY=$key48"'
check "sk- key in double quotes is blocked" 'blocked "{\"api_key\": \"$key48\"}"'
check "sk- key as a URL query value is blocked" 'blocked "https://api.example.com/v1/models?api_key=$key48"'
check "sk- key after an encoded space is blocked" 'blocked "https://example.com/?auth=Bearer%20$key48"'
check "sk- key after an escaped newline in a JSON string is blocked" 'blocked "{\"text\": \"line one\\n$key48\"}"'
check "Anthropic API key is blocked" 'blocked "ANTHROPIC_API_KEY=${sk}-ant-api03-$mixed"'
check "Anthropic Admin API key is blocked" 'blocked "${sk}-ant-admin01-$mixed"'
check "OpenAI project key is blocked" 'blocked "export OPENAI_API_KEY=${sk}-proj-$mixed"'
check "OpenAI service account key is blocked" 'blocked "key: ${sk}-svcacct-$mixed"'
check "OpenAI admin key is blocked" 'blocked "\"${sk}-admin-$mixed\""'
gh=github aws=AKIA slack=xoxb dashes=-----
check "GitHub fine-grained token is blocked" 'blocked "${gh}_pat_${alnum}_${alnum}_$alnum"'
check "AWS access key ID is blocked" 'blocked "aws_access_key_id = ${aws}Z3X5C7V9B2N4M6L8"'
check "Slack token is blocked" 'blocked "${slack}-123456789012-$alnum$alnum"'
check "private key header is blocked" 'blocked "${dashes}BEGIN OPENSSH PRIVATE KEY$dashes"'

printf 'dev\n' >"$tmp/dev/dev.md"
dev_before=$(head_of dev)
run dev
status=$?
check "development checkout without upstream is refused" '[ $status -eq 2 ] && [ "$(head_of dev)" = "$dev_before" ]'

# Runtime sync runs after a sync, against the home folder it is given. A separate remote keeps
# the tool out of the clones above, whose runs use the real home folder.
git init -q --bare -b main "$tmp/remote2.git"
git clone -q "$tmp/remote2.git" "$tmp/r" 2>/dev/null
mkdir -p "$tmp/r/agent/operations/sync" "$tmp/r/agent/operations/runtime-sync" "$tmp/r/agent/skills/demo" "$tmp/home/.codex"
cp "$sync_src" "$tmp/r/agent/operations/sync/sync.sh"
cp "$(dirname "$sync_src")/../runtime-sync/runtime_sync.py" "$tmp/r/agent/operations/runtime-sync/"
printf '# BRAIN\n' >"$tmp/r/BRAIN.md"
printf -- '---\nname: demo\n---\n' >"$tmp/r/agent/skills/demo/SKILL.md"
git -C "$tmp/r" add -A && git -C "$tmp/r" commit -q -m init && git -C "$tmp/r" push -q origin main
git -C "$tmp/r" remote add upstream "$tmp/framework.git"
alerts_before=$(alerts)
(HOME="$tmp/home"; export HOME; run r)
check "runtime sync links the shared skills folder" '[ -L "$tmp/home/.agents/skills" ]'
check "runtime problem alerts" '[ "$(alerts)" = $((alerts_before + 1)) ]'
(HOME="$tmp/home"; export HOME; run r)
check "same runtime problem does not alert again" '[ "$(alerts)" = $((alerts_before + 1)) ]'

# Without python3 on the PATH, runtime sync is skipped with one alert.
mkdir "$tmp/nopy"
ln -s "$tmp/bin/osascript" "$tmp/nopy/osascript"
for f in /usr/bin/* /bin/* "$(dirname "$(command -v git)")"/*; do
	name=${f##*/}
	case $name in python3*) continue ;; esac
	[ -e "$tmp/nopy/$name" ] || ln -s "$f" "$tmp/nopy/$name"
done
alerts_before=$(alerts)
(HOME="$tmp/home"; PATH="$tmp/nopy"; export HOME PATH; run r; run r)
check "missing python3 alerts once" '[ "$(alerts)" = $((alerts_before + 1)) ] && tail -1 "$tmp/alerts" | grep -q python3'

# The installer refuses a bad interval before it writes a plist or touches launchd. It runs from a
# copy inside live clone a, with launchctl stubbed, so no real job is ever touched.
cp "$(dirname "$sync_src")/install-macos.sh" "$tmp/a/agent/operations/sync/install-macos.sh"
printf '#!/bin/sh\necho "$*" >>"%s/launchctl"\n' "$tmp" >"$tmp/bin/launchctl"
chmod +x "$tmp/bin/launchctl"
install_job() { HOME="$tmp/inst" sh "$tmp/a/agent/operations/sync/install-macos.sh" "$@" >/dev/null 2>&1; }
if [ "$(command -v launchctl)" != "$tmp/bin/launchctl" ]; then
	echo "FAIL launchctl stub is not first on PATH; skipping installer checks so the real job is not touched"
	failed=1
else
plist="$tmp/inst/Library/LaunchAgents/local.o2b.sync.plist"
for bad in 5m abc 300.5 0 007 -60 1234567890 99999999999999999999 90 420 7200; do
	check "installer refuses interval '$bad'" '! install_job "$bad" && [ ! -e "$plist" ] && [ ! -e "$tmp/launchctl" ]'
done
check "installer accepts whole minutes that divide an hour" 'install_job 600 && grep -q bootstrap "$tmp/launchctl"'
check "installer writes a calendar job, not an interval job" 'grep -q StartCalendarInterval "$plist" && ! grep -q "<key>StartInterval</key>" "$plist"'
check "a 600-second interval runs at six minutes of the hour" '[ "$(grep -c "<key>Minute</key>" "$plist")" = 6 ] && grep -q "<integer>50</integer>" "$plist"'
check "the default runs every five minutes" 'install_job && [ "$(grep -c "<key>Minute</key>" "$plist")" = 12 ] && grep -q "<integer>55</integer>" "$plist"'
check "the job still runs once when it is loaded" 'grep -q "<key>RunAtLoad</key><true/>" "$plist"'
check "the written plist parses" 'plutil -lint "$plist" >/dev/null 2>&1 || ! command -v plutil >/dev/null'
check "an hourly interval runs once, at minute 0" 'install_job 3600 && [ "$(grep -c "<key>Minute</key>" "$plist")" = 1 ] && grep -q "<integer>0</integer>" "$plist"'
check "a one-minute interval runs at every minute" 'install_job 60 && [ "$(grep -c "<key>Minute</key>" "$plist")" = 60 ] && grep -q "<integer>59</integer>" "$plist" && { plutil -lint "$plist" >/dev/null 2>&1 || ! command -v plutil >/dev/null; }'
fi

if [ "$failed" -ne 0 ]; then
	echo "--- sync log"
	cat "$tmp/log"
	exit 1
fi
echo "all checks passed"
