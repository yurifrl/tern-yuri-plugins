#!/bin/sh
# claude-panes.sh PID...
#
# Prints "PID<TAB>PANE<TAB>START" for each PID that is still running. PANE is
# the process's TERN_PANE (every program started in a Tern pane inherits it),
# empty outside Tern. START is the process's start time as `ps -o lstart` gives
# it in UTC, the format Claude Code writes as `procStart`, so the caller can
# tell a live claude from a reused pid. Luau has no process-environment access,
# so the host half runs this through tern.process.run.
#
# Only the TERN_PANE digits leave this script: the rest of the environment
# (which holds secrets) is read and dropped here, never printed.

set -u
[ "$#" -gt 0 ] || exit 0
tab=$(printf '\t')

start_of() { TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | sed 's/[[:space:]]*$//'; }

if [ -d /proc/self ]; then
	for pid in "$@"; do
		[ -r "/proc/$pid/environ" ] || continue
		pane=$(tr '\0' '\n' <"/proc/$pid/environ" | sed -n 's/^TERN_PANE=\([0-9]*\)$/\1/p' | head -n 1)
		printf '%s%s%s%s%s\n' "$pid" "$tab" "$pane" "$tab" "$(start_of "$pid")"
	done
else
	# `ps -E` prints the arguments, then the environment, space-separated. The
	# environment comes last, so the last TERN_PANE word is the real one (an
	# argument spelled TERN_PANE=… comes before it).
	list=$(printf '%s,' "$@")
	ps -E -ww -o pid=,command= -p "${list%,}" 2>/dev/null | while read -r pid rest; do
		pane=$(printf '%s\n' "$rest" | tr ' ' '\n' | sed -n 's/^TERN_PANE=\([0-9]*\)$/\1/p' | tail -n 1)
		printf '%s%s%s%s%s\n' "$pid" "$tab" "$pane" "$tab" "$(start_of "$pid")"
	done
fi
