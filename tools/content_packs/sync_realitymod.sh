#!/usr/bin/env bash
# Copy the RealityMod content pack (bundle configs) from BF3RM/RMBundleLoader into
# ext/Shared/ContentPacks/RealityMod/. Run after RMBundleLoader changes; commit the result.
#
#   tools/content_packs/sync_realitymod.sh [<git ref or local checkout dir>]
#
# Default: the main branch of https://github.com/BF3RM/RMBundleLoader.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/../.." && pwd)
DEST="$HERE/ext/Shared/ContentPacks/RealityMod"
SRC_ARG=${1:-main}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

if [ -d "$SRC_ARG/BundleConfig" ]; then
	SRC="$SRC_ARG"; REV=$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo local)
else
	git clone -q https://github.com/BF3RM/RMBundleLoader.git "$TMP/rmbl"
	git -C "$TMP/rmbl" checkout -q "$SRC_ARG"
	SRC="$TMP/rmbl"; REV=$(git -C "$SRC" rev-parse HEAD)
fi

# Saves.lua belongs to sync_realitymod_saves.sh; keep it.
[ -f "$DEST/Saves.lua" ] && cp "$DEST/Saves.lua" "$TMP/Saves.lua"
rm -rf "$DEST"; mkdir -p "$DEST"
[ -f "$TMP/Saves.lua" ] && cp "$TMP/Saves.lua" "$DEST/Saves.lua"
cp -r "$SRC/BundleConfig/." "$DEST/"
printf '%s\n' "BF3RM/RMBundleLoader BundleConfig at $REV" > "$DEST/SOURCE.txt"
echo "RealityMod pack <- RMBundleLoader $REV ($(find "$DEST" -name '*.lua' | wc -l) configs)"
python3 "$(dirname "$0")/check_configs.py" "$DEST"
