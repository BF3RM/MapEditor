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

# Replace only loader-managed files. Saves.lua and Modes.lua are generated
# together by sync_realitymod_saves.sh. Refs.lua belongs to prepare_editor.py.
python3 "$(dirname "$0")/check_configs.py" "$SRC/BundleConfig"
mkdir -p "$DEST"
for entry in Common.lua GameModes Levels; do
	if [[ -e "$DEST/$entry" ]]; then mv "$DEST/$entry" "$TMP/$entry"; fi
	cp -R "$SRC/BundleConfig/$entry" "$DEST/$entry"
done
printf '%s\n' "BF3RM/RMBundleLoader BundleConfig at $REV" > "$DEST/SOURCE.txt"
echo "RealityMod pack <- RMBundleLoader $REV ($(find "$DEST" -name '*.lua' | wc -l) configs)"
python3 "$(dirname "$0")/check_configs.py" "$DEST"
