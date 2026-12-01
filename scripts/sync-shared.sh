#!/bin/sh
# shared/ holds the one copy of code several plugins use (yaml.luau,
# config.luau). A plugin installed on its own gets only its own folder, so each
# user carries a copy in its lib/. Edit shared/ only, then run this.
#
#   scripts/sync-shared.sh           copy shared/*.luau into each user's lib/
#   scripts/sync-shared.sh --check   exit 1 when a copy differs (npm test runs this)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
users="claude-cli-restore tab-status"
files="yaml.luau config.luau"
status=0
for pkg in $users; do
	for f in $files; do
		if [ "${1:-}" = "--check" ]; then
			if ! cmp -s "$root/shared/$f" "$root/plugins/$pkg/lib/$f"; then
				echo "plugins/$pkg/lib/$f differs from shared/$f: run scripts/sync-shared.sh" >&2
				status=1
			fi
		else
			mkdir -p "$root/plugins/$pkg/lib"
			cp "$root/shared/$f" "$root/plugins/$pkg/lib/$f"
		fi
	done
done
[ "${1:-}" = "--check" ] && [ $status -eq 0 ] && echo "shared copies in sync"
exit $status
