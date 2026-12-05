#!/bin/sh
# Copies the addon into the WoW Forever AddOns folder.
#
#     tools/install.sh ["/path/to/World of Warcraft"]
#
# Restart the game client afterwards (a /reload does not pick up a newly
# added addon; it does pick up later updates to one that is already loaded).

set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
wow="${1:-/Applications/World of Warcraft}"
addons="$wow/_forever_/Interface/AddOns"

if [ ! -d "$wow/_forever_" ]; then
	echo "No WoW Forever install found at: $wow/_forever_" >&2
	echo "Pass your World of Warcraft folder as the first argument." >&2
	exit 1
fi

mkdir -p "$addons/CastCoach"
rsync -a --delete --exclude ".DS_Store" "$here/CastCoach/" "$addons/CastCoach/"
echo "Installed CastCoach $(sed -n 's/^## Version: //p' "$here/CastCoach/CastCoach.toc") to $addons/CastCoach"
