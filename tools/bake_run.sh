#!/usr/bin/env bash
# Stage 2 of the bake pipeline: export a saved project and run LevelLoaderGen over it.
#
#   tools/bake_run.sh BAKETEST [modname]
#
# Stage 1 is tools/e2e/bake_save_e2e.py (in game: edit + save).
# Stage 3 is tools/e2e/bake_verify_e2e.py (load the generated mod and read the values back).
set -euo pipefail

PROJECT="${1:?usage: bake_run.sh <projectName> [modName]}"
MODNAME="${2:-rm-levelloader-test}"

ME="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${BAKE_WORKDIR:-$HOME/Projects/mapeditor-bake}"
GEN="${LEVELLOADERGEN:-$HOME/Projects/LevelLoaderGen}"
# Rime built from the source LevelLoaderGen pins (its rime.py; ~20 s the first time), or a folder
# holding a RimeREPL.exe if you point RIME_PATH at one.
RIME="${RIME_PATH:-$WORK/rime}"

export DOTNET_ROOT="${DOTNET_ROOT:-$HOME/.dotnet}"
export PATH="$DOTNET_ROOT:$PATH"

if ! find "$RIME" \( -name RimeREPL.dll -o -name RimeREPL.exe \) -print -quit 2>/dev/null | grep -q .; then
	python3 "$GEN/rime.py" build "$RIME"
fi

mkdir -p "$WORK/in/map_saves"
python3 "$ME/tools/export_save.py" --db "$ME/mod.db" --project "$PROJECT" \
        --out "$WORK/in/map_saves/MP_001_${PROJECT}.json"

rm -rf "$WORK/mods/$MODNAME" "$WORK/intermediate"

cd "$WORK" && python3 "$GEN/generate.py" "$MODNAME" 0.1.0 -i ./in -o ./mods --rimepath "$RIME"
# Everything the save holds, per category, against what the build contains; non-zero on any drop.
python3 "$GEN/report.py" -i ./in -m "./mods/$MODNAME" --intermediate ./intermediate

SB=$(find "$WORK/mods/$MODNAME/sb" -name '*.sb' 2>/dev/null | head -1)
[ -n "$SB" ] || { echo "FAIL: generated mod has an EMPTY sb/ — superbundle went somewhere else"; exit 1; }
echo "superbundle: $SB ($(du -h "$SB" | cut -f1))"
echo "generated: $WORK/mods/$MODNAME"
echo "install:   python3 $GEN/install.py $WORK/mods/$MODNAME <Server>/Admin/Mods   (not cp -r: see docs/bake-pipeline.md)"
