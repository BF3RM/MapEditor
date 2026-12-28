// Undo of an inspector edit goes back to what the field was before that edit (GH #397). Loads the real command from
// <src>; everything it does not need is a stub.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';

const src = process.argv[2];
const ts = createRequire(import.meta.url)('typescript');
const STUBS = {
	'@/script/types/GameObjectTransferData': {
		GameObjectTransferData: class {
			constructor(o) {
				Object.assign(this, o);
			}
		}
	},
	'@/script/types/VextCommand': {
		VextCommand: class {
			constructor(type, data) {
				this.data = data;
			}
		}
	},
	'@/script/libs/three/Command': {
		default: class {
			timeStamp = 0;
		}
	}
};
for (const type of ['LinearTransform', 'Vec2', 'Vec3', 'Vec4']) {
	STUBS['@/script/types/primitives/' + type] = { [type]: {} };
}
function load(name) {
	const { outputText } = ts.transpileModule(readFileSync(join(src, 'script', name + '.ts'), 'utf8'), {
		compilerOptions: { target: 'es2019', module: 'commonjs', esModuleInterop: true }
	});
	const exports = {};
	new Function('exports', 'require', outputText)(exports, (id) => {
		if (id.startsWith('@/script/modules/')) return load(id.slice('@/script/'.length));
		return { __esModule: true, ...STUBS[id] };
	});
	return exports;
}

const { default: SetEBXFieldCommand } = load('commands/SetEBXFieldCommand');
const { chainPath, overridesByPath, sameReference, valueLeaf } = load('modules/StructuralOverrides');
const { isPrintable } = load('modules/Utils');

// The object as the page keeps it: a change by its path, none when the field has the blueprint's value again.
const object = { overrides: {} };
const same = (leaf) =>
	leaf.ref ? sameReference(leaf.value, leaf.oldValue) : JSON.stringify(leaf.value) === JSON.stringify(leaf.oldValue);
const editor = {
	getGameObjectByGuid: () => object
};
globalThis.window = {
	editor,
	vext: {
		SendCommand({ data }) {
			for (const chain of data.overrides) {
				const path = chainPath(chain, isPrintable);
				if (same(valueLeaf(chain, isPrintable))) delete object.overrides[path];
				else object.overrides[path] = chain;
			}
		}
	}
};
globalThis.editor = editor;

const edit = (field, leaf) => {
	const command = new SetEBXFieldCommand({
		guid: 'A',
		field: 'object',
		type: 'GameObjectData',
		value: { field, ...leaf }
	});
	command.execute();
	return command;
};
const radius = (value) => edit('radius', { type: 'Float32', value, oldValue: 2 });
const target = (instanceGuid) => ({ partitionGuid: 'P', instanceGuid });
const mesh = (to) => edit('mesh', { type: 'MeshAsset', ref: true, value: target(to), oldValue: target('BASE') });
const shown = (field) => {
	const chain = object.overrides['object.' + field];
	return chain ? valueLeaf(chain, isPrintable).value : 'blueprint';
};

const first = radius(5);
const second = radius(7);
second.undo();
assert.equal(shown('radius'), 5, 'undo goes back one edit, not to the blueprint');
second.execute();
assert.equal(shown('radius'), 7, 'redo');
second.undo();

const revert = radius(2);
assert.equal(shown('radius'), 'blueprint');
revert.undo();
assert.equal(shown('radius'), 5, 'the undo of a revert brings the change back');

first.undo();
assert.equal(shown('radius'), 'blueprint', 'the undo of the first edit leaves nothing to save');

// A slider: the edits of one drag are one entry.
radius(3);
const drag = radius(4);
const step = radius(9);
drag.update(step);
drag.undo();
assert.equal(shown('radius'), 3, 'the undo of a drag goes back to before the drag');

mesh('ONE');
const again = mesh('TWO');
again.undo();
assert.equal(shown('mesh').instanceGuid, 'ONE', 'a reference goes back one edit too');
mesh('BASE').undo();
assert.equal(shown('mesh').instanceGuid, 'ONE', 'and comes back after a revert');

const realm = (value) => edit('realm', { type: 'Realm', value, oldValue: 2 });
realm(0);
realm(1).undo();
assert.equal(shown('realm'), 0, 'an enum too');

// The inspector shows the list of names for an enum. The server marks it, but cannot always name its value.
const { default: Field } = load('types/ebx/Field');
assert(Field.fromJSON('Realm', { $type: 'Realm', $enum: true, $value: 2 }).isEnum(), 'an enum without a name');
assert(!Field.fromJSON('Radius', { $type: 'Float32', $value: 2 }).isEnum(), 'a number is no enum');

// The ext respawns the object after an edit and sends its changes back: a map whose keys start with a dot.
radius(5);
object.overrides = overridesByPath(
	Object.fromEntries(Object.entries(object.overrides).map(([path, chain]) => ['.' + path, chain])),
	isPrintable
);
radius(7).undo();
assert.equal(shown('radius'), 5, 'undo finds the change that came back from the ext');

console.log('ebx undo: ok');
