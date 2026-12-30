#!/usr/bin/env bash
# Offline WebUI unit tests: no browser, no game, no pnpm build.
#
#   WebUI/tests/run.sh
#
# Compiles the dependency-free modules under test with the project's tsc (CommonJS, into a temp
# dir) and runs each tests/*.test.mjs against its compiled module with node. A module is testable
# here only if it imports nothing (StructuralOverrides.ts and PlacementMath.ts are written that way on purpose).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WEBUI="$(dirname "$HERE")"
TSC="$WEBUI/node_modules/.bin/tsc"
[[ -x "$TSC" ]] || { echo "tsc not found at $TSC; run pnpm i in $WEBUI" >&2; exit 2; }
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" \
	"$WEBUI/src/script/modules/StructuralOverrides.ts" "$WEBUI/src/script/modules/Destruction.ts" \
	"$WEBUI/src/script/modules/PlacementMath.ts"

FAIL=0
node "$HERE/structural_overrides.test.mjs" "$OUT/StructuralOverrides.js" || FAIL=1
node "$HERE/destruction.test.mjs" "$OUT/Destruction.js" || FAIL=1
node "$HERE/placement_math.test.mjs" "$OUT/PlacementMath.js" || FAIL=1
node "$HERE/object_painter.test.mjs" || FAIL=1
node "$HERE/gameface_css.test.mjs" "$WEBUI/src" || FAIL=1

if (( FAIL )); then echo "webui tests: FAILURES"; exit 1; fi
echo "webui tests: all passed"
