#!/usr/bin/env bash
# Stage this checkout into an isolated vu-devenv instance with the RCON harness on, and boot it.
#
#   tools/e2e/server/dev_boot.sh <instance> [--map "XP5_001 ConquestLarge0 1"] [--editor] [extra `dev server boot` args]
#
# --map rewrites the staged MapList.txt (vu-devenv keeps the existing one otherwise). XP5_001 carries the
# KLR650 dirt bike and the AH1Z/Mi28/Z11W/AH6 wing data the vehicle-part tests need.
#
# Ports per instance (no two servers may share any): mapeditor 25201/47201/7949, mapeditor2 25202/47202/7950,
# anything else 25203/47203/7951. DEV_RCON_HARNESS is switched on in the STAGED copy only (vu-devenv's
# --post-stage), never in the source. Exit code is `dev server boot`'s (0 ready and alive).
set -euo pipefail
NAME="${1:?instance}"; shift
MAP=(); SED='s/DEV_RCON_HARNESS = false/DEV_RCON_HARNESS = true/'
while :; do
	case "${1:-}" in
		--map) MAP=(--map "${2:?map line}"); shift 2 ;;
		# --editor: a joining client enters the editor by itself (client e2e, tools/e2e/*_e2e.py)
		--editor) SED="$SED; s/DEV_AUTO_ENTER_EDITOR = false/DEV_AUTO_ENTER_EDITOR = true/"; shift ;;
		*) break ;;
	esac
done
SRC="$(cd "$(dirname "$0")/../../.." && pwd)"
DEVENV="${DEVENV:-$HOME/Projects/vu-devenv}"
case "$NAME" in
	mapeditor) P=(0.0.0.0:25201 0.0.0.0:47201 7949) ;;
	mapeditor2) P=(0.0.0.0:25202 0.0.0.0:47202 7950) ;;
	*) P=(0.0.0.0:25203 0.0.0.0:47203 7951) ;;
esac
"$DEVENV/dev" stage "$NAME" --mods "MapEditor=$SRC" "${MAP[@]}" \
	--post-stage "sed -i '$SED' MapEditor/ext/Shared/Config.lua" >/dev/null
grep -q 'DEV_RCON_HARNESS = true' "$HOME/Games/VeniceUnleashed/$NAME/Admin/Mods/MapEditor/ext/Shared/Config.lua" ||
	{ echo "harness knob not switched on in the staged copy" >&2; exit 1; }
exec "$DEVENV/dev" server boot "$NAME" --listen "${P[0]}" --rcon "${P[1]}" --harmony "${P[2]}" --survive 15 "$@"
