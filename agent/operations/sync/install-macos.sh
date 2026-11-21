#!/bin/sh
# Install a per-user launchd job that runs sync.sh for this live brain. See ../sync.md.
# Usage: install-macos.sh [interval-seconds]   (default 300; whole minutes that divide an hour)
set -eu

here=$(cd "$(dirname "$0")" && pwd -P)
root=$(git -C "$here" rev-parse --show-toplevel)
interval=${1:-300}
# The job runs at fixed minutes of the hour (StartCalendarInterval). A StartInterval job is held,
# not run, while launchd keeps the login session in on-demand-only mode, which stalled a Mac mini's
# sync for up to 20 hours at a time; calendar jobs kept firing through the same stalls.
# Refuse before touching the installed job: only whole minutes that divide an hour fit that schedule.
case $interval in
60 | 120 | 180 | 240 | 300 | 360 | 600 | 720 | 900 | 1200 | 1800 | 3600) ;;
*)
	echo "refusing: interval must be whole minutes that divide an hour (60, 120, 180, 240, 300, 360, 600, 720, 900, 1200, 1800 or 3600 seconds), not '$interval'" >&2
	exit 2
	;;
esac
step=$((interval / 60))
minutes=""
m=0
while [ "$m" -lt 60 ]; do
	minutes="$minutes
		<dict><key>Minute</key><integer>$m</integer></dict>"
	m=$((m + step))
done
label=local.o2b.sync
plist="$HOME/Library/LaunchAgents/$label.plist"
logfile="$HOME/Library/Logs/o2b-sync.log"

if ! git -C "$root" remote get-url upstream >/dev/null 2>&1; then
	echo "refusing: $root has no upstream remote, so it is not a live brain" >&2
	exit 2
fi

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat >"$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$label</string>
	<key>ProgramArguments</key>
	<array><string>/bin/sh</string><string>$here/sync.sh</string></array>
	<key>EnvironmentVariables</key>
	<dict><key>PATH</key><string>$PATH</string></dict>
	<key>StartCalendarInterval</key>
	<array>$minutes
	</array>
	<key>RunAtLoad</key><true/>
	<key>StandardOutPath</key><string>$logfile</string>
	<key>StandardErrorPath</key><string>$logfile</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"
echo "installed $label: syncs $root every $step min at fixed minutes of the hour, and once now; log $logfile"
