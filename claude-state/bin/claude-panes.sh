#!/bin/sh
# claude-panes.sh PID...
#
# Prints "PID<TAB>PANE" for each PID that is still running; PANE is the
# process's TERN_PANE (every program started in a Tern pane inherits it), or
# empty outside Tern. Luau has no process-environment access, so the host half
# runs this through tern.process.run.
#
# Only the TERN_PANE value leaves this script: the rest of the environment
# (which holds secrets) is read and dropped here, never printed.

set -u
[ "$#" -gt 0 ] || exit 0
tab=$(printf '\t')

if [ -d /proc/self ]; then
	for pid in "$@"; do
		[ -r "/proc/$pid/environ" ] || continue
		pane=$(tr '\0' '\n' <"/proc/$pid/environ" | sed -n 's/^TERN_PANE=//p' | head -n 1)
		printf '%s%s%s\n' "$pid" "$tab" "$pane"
	done
else
	list=$(printf '%s,' "$@")
	ps -E -ww -o pid=,command= -p "${list%,}" 2>/dev/null | while read -r pid rest; do
		pane=$(printf '%s\n' "$rest" | tr ' ' '\n' | sed -n 's/^TERN_PANE=\([0-9]*\)$/\1/p' | head -n 1)
		printf '%s%s%s\n' "$pid" "$tab" "$pane"
	done
fi
