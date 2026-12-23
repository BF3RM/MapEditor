// Types into the real inspector controls (QuatControl > Vec3Control > DraggableNumberInput > LazyInput) and feeds what
// they emit back in, like the editor does. Also runs the real InspectorComponent.onLocalInput on a child object.
// Run from the repo root with Node 22.13 or newer: node Tools/tests/inspector_rotation_test.mjs
// THREE_MODULE=<path to three.module.js> uses the real three.js instead of the small copy below.
import { existsSync, readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { pathToFileURL } from 'node:url';

const SRC = 'WebUI/src/';
const print = console.log;
console.log = () => {}; // The components log a lot.
process.removeAllListeners('warning');

const failures = [];
function check(ok, message) {
	print((ok ? 'ok    ' : 'FAIL  ') + message);
	if (!ok) failures.push(message);
}

// --- The parts of three.js the controls use, same formulas -----------------------------------------------------------
class Vector3 {
	constructor(x = 0, y = 0, z = 0) {
		this.set(x, y, z);
	}
	set(x, y, z) {
		this.x = x;
		this.y = y;
		this.z = z;
		return this;
	}
}
class Quaternion {
	constructor(x = 0, y = 0, z = 0, w = 1) {
		this.set(x, y, z, w);
	}
	set(x, y, z, w) {
		this.x = x;
		this.y = y;
		this.z = z;
		this.w = w;
		return this;
	}
	angleTo(q) {
		const dot = this.x * q.x + this.y * q.y + this.z * q.z + this.w * q.w;
		return 2 * Math.acos(Math.min(1, Math.abs(dot)));
	}
	setFromEuler({ x, y, z }) {
		const [c1, c2, c3] = [x, y, z].map((a) => Math.cos(a / 2));
		const [s1, s2, s3] = [x, y, z].map((a) => Math.sin(a / 2));
		return this.set(
			s1 * c2 * c3 + c1 * s2 * s3,
			c1 * s2 * c3 - s1 * c2 * s3,
			c1 * c2 * s3 + s1 * s2 * c3,
			c1 * c2 * c3 - s1 * s2 * s3
		);
	}
	setFromRotationMatrix({ elements: e }) {
		const [m11, m21, m31, , m12, m22, m32, , m13, m23, m33] = e;
		const trace = m11 + m22 + m33;
		if (trace > 0) {
			const s = 0.5 / Math.sqrt(trace + 1);
			return this.set((m32 - m23) * s, (m13 - m31) * s, (m21 - m12) * s, 0.25 / s);
		}
		if (m11 > m22 && m11 > m33) {
			const s = 2 * Math.sqrt(1 + m11 - m22 - m33);
			return this.set(0.25 * s, (m12 + m21) / s, (m13 + m31) / s, (m32 - m23) / s);
		}
		if (m22 > m33) {
			const s = 2 * Math.sqrt(1 + m22 - m11 - m33);
			return this.set((m12 + m21) / s, 0.25 * s, (m23 + m32) / s, (m13 - m31) / s);
		}
		const s = 2 * Math.sqrt(1 + m33 - m11 - m22);
		return this.set((m13 + m31) / s, (m23 + m32) / s, 0.25 * s, (m21 - m12) / s);
	}
}
class Matrix4 {
	elements = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
	compose(p, { x, y, z, w }, s) {
		this.elements = [
			(1 - 2 * (y * y + z * z)) * s.x, 2 * (x * y + w * z) * s.x, 2 * (x * z - w * y) * s.x, 0,
			2 * (x * y - w * z) * s.y, (1 - 2 * (x * x + z * z)) * s.y, 2 * (y * z + w * x) * s.y, 0,
			2 * (x * z + w * y) * s.z, 2 * (y * z - w * x) * s.z, (1 - 2 * (x * x + y * y)) * s.z, 0,
			p.x, p.y, p.z, 1
		];
		return this;
	}
	decompose(p, q, s) {
		const e = this.elements;
		s.set(Math.hypot(e[0], e[1], e[2]), Math.hypot(e[4], e[5], e[6]), Math.hypot(e[8], e[9], e[10]));
		p.set(e[12], e[13], e[14]);
		q.setFromRotationMatrix({ elements: e.map((v, i) => (i < 12 ? v / [s.x, s.y, s.z][i >> 2] : v)) });
		return this;
	}
	premultiply({ elements: a }) {
		const b = this.elements;
		this.elements = b.map((_, i) => {
			const [row, col] = [i % 4, i - (i % 4)];
			return a[row] * b[col] + a[row + 4] * b[col + 1] + a[row + 8] * b[col + 2] + a[row + 12] * b[col + 3];
		});
		return this;
	}
}
class Euler {
	constructor(x = 0, y = 0, z = 0) {
		Object.assign(this, { x, y, z });
	}
	setFromQuaternion(q) {
		const e = new Matrix4().compose(new Vector3(), q, new Vector3(1, 1, 1)).elements;
		this.y = Math.asin(Math.max(-1, Math.min(1, e[8])));
		if (Math.abs(e[8]) < 0.9999999) {
			this.x = Math.atan2(-e[9], e[10]);
			this.z = Math.atan2(-e[4], e[0]);
		} else {
			this.x = Math.atan2(e[6], e[5]);
			this.z = 0;
		}
		return this;
	}
}
const MathUtils = { DEG2RAD: Math.PI / 180, RAD2DEG: 180 / Math.PI };
const three = process.env.THREE_MODULE
	? await import(pathToFileURL(process.env.THREE_MODULE).href)
	: { Vector3, Quaternion, Euler, Matrix4, MathUtils };

// --- Loads the real sources ------------------------------------------------------------------------------------------
const REAL = /\/(QuatControl|Vec3Control|DraggableNumberInput|LazyInput|InspectorComponent)\.vue$|\/types\/primitives\//;
const cache = {
	three,
	'@vue/composition-api': { defineComponent: (options) => options },
	'@/script/types/Enums': { WORLD_SPACE: { local: 'local', world: 'world' } }
};
function load(id) {
	if (id === './LazyInput.vue') id = '@/script/components/widgets/LazyInput.vue';
	if (cache[id]) return cache[id];
	if (!REAL.test(id)) return { default: class {} };
	const path = SRC + id.replace('@/', '');
	let code = readFileSync(existsSync(path) ? path : path + '.ts', 'utf8');
	if (id.endsWith('.vue')) code = code.match(/<script lang="ts">([^]*?)<\/script>/)[1];
	code = code
		.replace(/^import (\w+) = ([\w.]+);/gm, 'const $1 = $2;')
		.replace(/^@Component\(\{[^]*?^\}\)/m, '')
		.replace(/@Ref\(.*?\)/g, '');
	const names = [...code.matchAll(/^export class (\w+)/gm)].map((m) => m[1]);
	code = stripTypeScriptTypes(code)
		.replace(/^import '.*?';/gm, '')
		.replace(/^import (?:(\w+)(?:, )?)?(\{.*?\})? from '(.*?)';/gm, (_, name, named, from) => {
			let out = name ? `const ${name} = load('${from}').default;` : '';
			if (named) out += `const ${named.replace(/ as /g, ': ')} = load('${from}');`;
			return out;
		})
		.replace(/^export default /m, 'exports.default = ')
		.replace(/^export class/gm, 'class');
	const exports = (cache[id] = {});
	new Function('load', 'exports', `${code}\n;Object.assign(exports, { ${names} });`)(load, exports);
	return exports;
}
const component = (name) => load(`@/script/components/${name}.vue`).default;

// --- A component instance without the DOM: props, data, computed, methods, watchers ----------------------------------
function mount(options, props, listeners = {}) {
	const vm = { $emit: (event, value) => listeners[event]?.(value) };
	for (const [name, prop] of Object.entries(options.props)) vm[name] = prop?.default;
	Object.assign(vm, props);
	for (const [name, method] of Object.entries(options.methods ?? {})) vm[name] = method.bind(vm);
	for (const [name, computed] of Object.entries(options.computed ?? {})) {
		const { get = computed, set } = computed;
		Object.defineProperty(vm, name, { get: () => get.call(vm), set: set && ((value) => set.call(vm, value)) });
	}
	Object.assign(vm, options.data?.call(vm));
	vm.setProps = (next) => {
		for (const [name, value] of Object.entries(next)) {
			const old = vm[name];
			vm[name] = value;
			const watcher = options.watch?.[name];
			if (watcher && (old !== value || watcher.deep)) (watcher.handler ?? watcher).call(vm, value, old);
		}
	};
	return vm;
}

const { Quat } = load('@/script/types/primitives/Quat');
const { Vec3 } = load('@/script/types/primitives/Vec3');
const { LinearTransform } = load('@/script/types/primitives/LinearTransform');
const quat = (x, y, z) => new Quat().setFromEuler(new three.Euler(...[x, y, z].map((a) => (a * Math.PI) / 180)));
const sameRotation = (a, b) => a.angleTo(b) < 1e-5;

// The rotation row of the inspector. The parent puts every emitted rotation through a LinearTransform and hands the
// result back, like LinearTransformControl and SelectionGroup do.
function rotationRow(start) {
	const row = { emitted: 0, rotation: start };
	const quatControl = mount(
		component('controls/QuatControl'),
		{ value: start, mode: 'Euler' },
		{
			input(value) {
				row.emitted++;
				const transform = new LinearTransform();
				transform.rotation = value;
				row.receive(transform.clone().rotation);
			}
		}
	);
	const vec3 = mount(component('controls/Vec3Control'), { value: quatControl.euler }, { input: quatControl.onChangeEuler });
	const inputs = {};
	for (const axis of ['x', 'y', 'z']) {
		const number = mount(
			component('widgets/DraggableNumberInput'),
			{ value: vec3.value[axis], label: axis, type: 'Float' },
			{ input: (value) => vec3.onChangeValue(axis, value) }
		);
		const lazy = mount(
			component('widgets/LazyInput'),
			{ value: number.formattedValue, type: 'number' },
			{ input: (value) => (number.formattedValue = value) }
		);
		inputs[axis] = { number, lazy };
	}
	row.receive = (rotation) => {
		row.rotation = rotation;
		quatControl.setProps({ value: rotation });
		vec3.setProps({ value: quatControl.euler });
		for (const axis in inputs) {
			inputs[axis].number.setProps({ value: vec3.value[axis] });
			inputs[axis].lazy.setProps({ value: inputs[axis].number.formattedValue });
		}
	};
	row.type = (axis, text) => {
		inputs[axis].lazy.inputValue = text;
		inputs[axis].lazy.onBlur();
	};
	row.blur = (axis) => inputs[axis].lazy.onBlur();
	row.shown = () => Object.values(inputs).map(({ lazy }) => Number(lazy.inputValue)).join(', ');
	return row;
}

let row = rotationRow(new Quat());
row.type('y', '120');
check(row.shown() === '0, 120, 0', `typing Y=120 shows 0, 120, 0 (got ${row.shown()})`);
row.type('x', '10');
check(row.shown() === '10, 120, 0', `then typing X=10 shows 10, 120, 0 (got ${row.shown()})`);
check(sameRotation(row.rotation, quat(10, 120, 0)), 'and the object has the rotation 10, 120, 0');

const { x, y, z, w } = row.rotation;
row.receive(new Quat(-x, -y, -z, -w));
check(row.shown() === '10, 120, 0', `the same rotation as -q keeps the typed angles (got ${row.shown()})`);

row.receive(quat(20, 30, 40));
check(row.shown() === '20, 30, 40', `a gizmo move or a new selection updates the angles (got ${row.shown()})`);

row = rotationRow(new Quat());
row.type('x', '10');
row.type('y', '90');
row.type('z', '30');
check(row.shown() === '10, 90, 30', `Y=90 does not reset the other axes (got ${row.shown()})`);

row = rotationRow(quat(12.3456, 20.0049, -33.3333));
for (const axis of ['x', 'y', 'z']) row.blur(axis);
check(row.emitted === 0, `leaving the fields without a change emits nothing (got ${row.emitted} changes)`);

// --- Local mode on a child of a moved and rotated parent -------------------------------------------------------------
const one = new Vec3(1, 1, 1);
const parentWorld = new three.Matrix4().compose(new Vec3(100, 5, -20), quat(0, 90, 0), one);
const quaternion = new Quat();
const group = {
	position: new Vec3(),
	quaternion,
	rotation: { setFromQuaternion: ({ x, y, z, w }) => quaternion.set(x, y, z, w) },
	scale: new Vec3(1, 1, 1),
	selectedGameObjects: [{ parent: { matrixWorld: parentWorld } }],
	onClientOnlyMove() {}
};
globalThis.window = { editor: { selectionGroup: group, editorCore: { RequestUpdate() {} } } };
const local = new LinearTransform().setFromMatrix(new three.Matrix4().compose(new Vec3(1, 2, 3), quat(0, 30, 0), one));
const inspector = component('EditorComponents/Inspector/InspectorComponent').prototype;

inspector.onLocalInput(local);
// The parent's 90 degree turn around Y maps local (1, 2, 3) to (3, 2, -1).
const at = [group.position.x, group.position.y, group.position.z].map((v) => Math.round(v * 1e4) / 1e4).join(', ');
check(at === '103, 7, -21', `a local edit of a child stays relative to its parent: world 103, 7, -21 (got ${at})`);
check(sameRotation(group.quaternion, quat(0, 120, 0)), "and its rotation is added to the parent's");

group.selectedGameObjects = [{ parent: null }];
inspector.onLocalInput(local);
check(group.position.x === 1 && sameRotation(group.quaternion, quat(0, 30, 0)), 'without a parent, local is world');

print(failures.length ? `\n${failures.length} failed` : '\nall passed');
process.exit(failures.length ? 1 : 0);
