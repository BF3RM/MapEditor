#!/usr/bin/env bash
# Offline WebUI unit tests: no browser, no game, no pnpm build.
#
#   WebUI/tests/run.sh
#
# Compiles the dependency-free modules under test with the project's tsc (CommonJS, into a temp
# dir) and runs each tests/*.test.mjs against its compiled module with node. A module is testable
# here only if it imports nothing (StructuralOverrides.ts is written that way on purpose).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WEBUI="$(dirname "$HERE")"
TSC="$WEBUI/node_modules/.bin/tsc"
[[ -x "$TSC" ]] || { echo "tsc not found at $TSC; run pnpm i in $WEBUI" >&2; exit 2; }
OUT="$(mktemp -d)"
"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/TreeOrder.ts"
node "$HERE/tree_order.test.mjs" "$OUT/TreeOrder.js"
trap 'rm -rf "$OUT"' EXIT
"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/EulerField.ts"
node "$HERE/euler_field.test.mjs" "$OUT/EulerField.js"

"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/Ancestry.ts"
node "$HERE/ancestry.test.mjs" "$OUT/Ancestry.js"
"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" \
	"$WEBUI/src/script/modules/StructuralOverrides.ts" \
	"$WEBUI/src/script/modules/GizmoHandles.ts" \
	"$WEBUI/src/script/modules/FocalPoint.ts" \
	"$WEBUI/src/script/modules/WebUpdates.ts"

"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/MiniBrush.ts"
node "$HERE/mini_brush.test.mjs" "$OUT/MiniBrush.js"
FAIL=0
"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/SoundAssets.ts"
node "$HERE/sound_assets.test.mjs" "$OUT/SoundAssets.js" || FAIL=1
node "$HERE/structural_overrides.test.mjs" "$OUT/StructuralOverrides.js" || FAIL=1
"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/SoundFields.ts"
node "$HERE/sound_fields.test.mjs" "$OUT/SoundFields.js" "$OUT/StructuralOverrides.js" || FAIL=1
"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/Collision.ts"
node "$HERE/collision.test.mjs" "$OUT/Collision.js" "$OUT/StructuralOverrides.js" || FAIL=1
node "$HERE/gizmo_handles.test.mjs" "$OUT/GizmoHandles.js" || FAIL=1
node "$HERE/focal_point.test.mjs" "$OUT/FocalPoint.js" || FAIL=1
node "$HERE/web_updates.test.mjs" "$OUT/WebUpdates.js" || FAIL=1
node "$HERE/gameface_css.test.mjs" "$WEBUI/src" || FAIL=1
node "$HERE/failed_command.test.mjs" "$WEBUI/src" || FAIL=1
node "$HERE/ebx_undo.test.mjs" "$WEBUI/src" || FAIL=1

"$TSC" --target es2019 --module commonjs --strict --outDir "$OUT" "$WEBUI/src/script/modules/ListWindow.ts"
node "$HERE/list_window.test.mjs" "$OUT/ListWindow.js" || FAIL=1

node "$HERE/multi_selection_move.test.mjs" || FAIL=1
node "$HERE/orbit.test.mjs" || FAIL=1

if (( FAIL )); then echo "webui tests: FAILURES"; exit 1; fi
echo "webui tests: all passed"
