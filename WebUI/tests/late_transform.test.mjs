// Moves a multi-selection with the real SelectionGroup, GameObject and Editor.onSetTransform. The rest is stubbed.
// Needs Node 22.15 or later. Run from the repo root: node WebUI/tests/late_transform.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { registerHooks, stripTypeScriptTypes } from "node:module";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const SRC = fileURLToPath(new URL("../src/", import.meta.url));
const THREE_URL = pathToFileURL(
  join(SRC, "../node_modules/three/build/three.module.js")
).href;
const REAL = [
  "script/Editor",
  "script/types/SelectionGroup",
  "script/types/GameObject",
  "script/types/Guid",
  "script/types/primitives/LinearTransform",
  "script/types/primitives/Vec3",
  "script/types/primitives/Quat",
].map((path) => join(SRC, path + ".ts"));

// Every module that is not in REAL becomes a stub, which exports a recording class for each imported name, or a
// function that does nothing for a name in lower case.
const stubNames = new Set();
for (const file of REAL) {
  for (const [, names] of readFileSync(file, "utf8").matchAll(
    /import \{([^}]*)\} from/g
  )) {
    names
      .split(",")
      .forEach((name) => name.trim() && stubNames.add(name.trim()));
  }
}
stubNames.delete("signals");
const STUB =
  [...stubNames]
    .map((name) =>
      /^[a-z]/.test(name)
        ? `export function ${name}() {}`
        : `export class ${name} { constructor(...args) { this.args = args; } }`
    )
    .join("\n") +
  `\nexport default class { constructor(...args) { this.args = args; } }
	export const signals = new Proxy({}, { get: () => ({ emit() {}, connect() {} }) });`;

registerHooks({
  resolve(specifier, context, next) {
    if (specifier === "three") return { url: THREE_URL, shortCircuit: true };
    if (!context.parentURL?.startsWith(pathToFileURL(SRC).href))
      return next(specifier, context);
    const path = specifier.startsWith("@/")
      ? join(SRC, specifier.slice(2))
      : fileURLToPath(new URL(specifier, context.parentURL));
    const url = REAL.includes(path + ".ts")
      ? pathToFileURL(path + ".ts").href
      : "stub:all";
    return { url, shortCircuit: true };
  },
  load(url, context, next) {
    if (url === "stub:all")
      return { format: "module", source: STUB, shortCircuit: true };
    if (!url.endsWith(".ts")) return next(url, context);
    const source = readFileSync(fileURLToPath(url), "utf8");
    // Interfaces are imported by name, so they need an export after the types are gone.
    const interfaces = [...source.matchAll(/export interface (\w+)/g)].map(
      ([, name]) => `export const ${name} = 0;`
    );
    return {
      format: "module",
      source: stripTypeScriptTypes(source) + "\n" + interfaces.join("\n"),
      shortCircuit: true,
    };
  },
});

globalThis.window = { addEventListener() {}, vext: { executing: false } };
const load = (path) => import(pathToFileURL(join(SRC, "script", path)).href);
const THREE = await import("three");
const { SelectionGroup } = await load("types/SelectionGroup.ts");
const { GameObject } = await load("types/GameObject.ts");
const { LinearTransform } = await load("types/primitives/LinearTransform.ts");
const { Vec3 } = await load("types/primitives/Vec3.ts");
const { default: Editor } = await load("Editor.ts");

function setup() {
  let calls = [];
  const executed = [];
  globalThis.editor = Object.assign(Object.create(Editor.prototype), {
    threeManager: {
      nextFrame: (fn) => calls.push(fn),
      setPendingRender() {},
      pushGizmoCenter() {},
    },
    editorCore: {
      getGameObjectFromGameObjectTransferData: (data) => data.gameObject,
    },
    execute: (command) => executed.push(command),
  });
  editor.selectionGroup = new SelectionGroup();
  const scene = new THREE.Scene();
  scene.add(editor.selectionGroup);
  const frame = () => {
    scene.updateMatrixWorld();
    const pending = calls;
    calls = [];
    pending.forEach((fn) => fn());
  };
  return { group: editor.selectionGroup, scene, executed, frame };
}

const at = (x, y, z) =>
  new LinearTransform(undefined, undefined, undefined, new Vec3(x, y, z));
const spawn = (name, x, y, z) => new GameObject(undefined, name, at(x, y, z));
const worldPosition = (go) =>
  new THREE.Vector3().setFromMatrixPosition(go.matrixWorld).toArray();
function assertAt(go, expected) {
  worldPosition(go).forEach((value, i) => {
    assert.ok(
      Math.abs(value - expected[i]) < 1e-6,
      `${go.name} is at ${worldPosition(go)}, expected ${expected}`
    );
  });
}
// What the Inspector and the move handle of the gizmo do on every mouse move.
const DRAGS = {
  Inspector(group, x, y, z) {
    group.position.set(x, y, z);
    group.onClientOnlyMove();
  },
  gizmo: (group, x, y, z) => group.setPosition(x, y, z),
};
// The commands inside the BulkCommand, or the single command, as guid -> [old transform, new transform].
const sentCommands = ([command]) =>
  new Map(
    (Array.isArray(command.args[0]) ? command.args[0] : [command]).map(
      ({ args }) => [args[0].args[0].guid, [args[0].args[0].transform, args[1]]]
    )
  );

function testLateAnswers(dragTo) {
  const { group, executed, frame } = setup();
  const objects = ["a", "b", "c"].map((name, i) => spawn(name, i * 5, 0, 0));
  frame();
  objects.forEach((go) => group.select(go, true, false));
  frame();
  dragTo(group, 10, 0, 0);
  frame();
  group.onClientOnlyMoveEnd();
  const confirmed = [...sentCommands(executed).values()].map(
    ([, transform]) => transform
  );
  executed.length = 0;

  dragTo(group, 10, 0, 4);
  frame();
  // Only a part of the first batch is back while the user is dragging again.
  [0, 1].forEach((i) =>
    editor.onSetTransform({
      gameObjectTransferData: {
        gameObject: objects[i],
        transform: confirmed[i],
      },
    })
  );
  frame();
  dragTo(group, 10, 0, 7);
  frame();
  group.onClientOnlyMoveEnd();
  objects.forEach((go, i) => assertAt(go, [10 + i * 5, 0, 7]));
  // Undo goes back to the confirmed transform.
  assert.deepEqual(
    sentCommands(executed).get(objects[1].guid)[0].trans.toArray(),
    [15, 0, 0]
  );

  // Without a move in progress the transform is applied as before.
  editor.onSetTransform({
    gameObjectTransferData: { gameObject: objects[0], transform: at(1, 2, 3) },
  });
  frame();
  assertAt(objects[0], [1, 2, 3]);
  assert.deepEqual(group.position.toArray(), [1, 2, 3]);
}

let failed = 0;
for (const [name, dragTo] of Object.entries(DRAGS)) {
  try {
    testLateAnswers(dragTo);
    console.log(
      "PASS late answers to a move do not change the next move (" + name + ")"
    );
  } catch (error) {
    failed++;
    console.log(
      "FAIL late answers to a move do not change the next move (" +
        name +
        ")\n     " +
        error.message
    );
  }
}
process.exit(failed ? 1 : 0);
