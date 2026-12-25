// Loads a module of src with its imports, without a type check. stubs replaces modules by their import path.
const fs = require('fs');
const path = require('path');
const Module = require('module');

const root = path.dirname(__dirname);
const ts = require(path.join(root, 'node_modules/typescript'));

module.exports = function load(file, stubs = {}) {
	const loaded = new Map();

	const open = (name) => {
		const full = path.join(root, 'src', name) + '.ts';
		if (loaded.has(full)) return loaded.get(full).exports;
		const mod = { exports: {} };
		loaded.set(full, mod);

		const { outputText } = ts.transpileModule(fs.readFileSync(full, 'utf8'), {
			compilerOptions: {
				target: 'es2020',
				module: 'commonjs',
				experimentalDecorators: true,
				esModuleInterop: true
			}
		});
		const load = (id) => {
			if (stubs[id]) return stubs[id];
			if (id.startsWith('@/')) return open(id.slice(2));
			if (id.startsWith('.')) return open(path.join(path.dirname(name), id));
			return Module.createRequire(path.join(root, 'package.json'))(id);
		};
		// eslint-disable-next-line no-new-func
		new Function('require', 'exports', 'module', outputText)(load, mod.exports, mod);
		return mod.exports;
	};
	return open(file);
};
