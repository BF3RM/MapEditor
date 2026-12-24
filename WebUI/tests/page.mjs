// Loads modules of the page in node: the listed ones are real, every other import is a stub that takes any use.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPT = fileURLToPath(new URL('../src/script/', import.meta.url));
const require = createRequire(import.meta.url);
const ts = require('typescript');

const stub = new Proxy(class {}, {
	get: (target, key) => (key === 'prototype' || typeof key === 'symbol' ? target[key] : stub),
	apply: () => stub,
	construct: () => ({})
});

/** `real` holds paths below src/script, `given` replaces modules with objects. */
export function pageLoader(real, given = {}) {
	const loaded = {};
	return function load(path) {
		if (path in given) return given[path];
		if (path === 'three') return require('three');
		const name = path.replace('@/script/', '');
		if (!real.includes(name)) return stub;
		if (loaded[name]) return loaded[name].exports;

		const module = (loaded[name] = { exports: {} });
		const { outputText } = ts.transpileModule(readFileSync(join(SCRIPT, name + '.ts'), 'utf8'), {
			compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, esModuleInterop: true }
		});
		const folder = name.slice(0, name.lastIndexOf('/'));
		const resolve = (other) => {
			if (other.startsWith('./')) return folder + other.slice(1);
			return other.startsWith('../') ? other.slice(3) : other;
		};
		new Function('exports', 'require', 'module', outputText)(module.exports, (other) => load(resolve(other)), module);
		return module.exports;
	};
}

/** Something that takes listeners and gives them events. */
export class Target {
	listeners = [];
	addEventListener(type, listener) {
		this.listeners.push([type, listener]);
	}
	emit(type, event) {
		for (const [wanted, listener] of this.listeners) if (wanted === type) listener(event);
	}
}

export function runner() {
	let passed = 0;
	return {
		test(name, fn) {
			try {
				fn();
				passed++;
				console.log('PASS ' + name);
			} catch (e) {
				console.log('FAIL ' + name + ': ' + (e && e.message));
				process.exitCode = 1;
			}
		},
		done: () => console.log(passed + ' passed')
	};
}
