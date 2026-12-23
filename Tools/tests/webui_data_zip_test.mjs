// Boots the real FrostbiteDataManager on the real WebUI/public/data.zip and checks what it loads.
// Run from the repo root with Node 22.13 or newer: node Tools/tests/webui_data_zip_test.mjs
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { inflateRawSync } from 'node:zlib';

const SRC = 'WebUI/src/';

// Every file the WebUI ships, with the SHA-256 of its contents.
const EXPECTED = {
	'AssetHashes.json': '6437e62c16bd504ecbaebce4f415d8e35e8dfd276ce7db89a6199583932de820',
	'EventHashes.json': '7510c1951d162467b9ceb56f1d244969baaea02e8c168aad0e699294f5d8c0aa',
	'InterfaceIDs.json': 'b1194ce13f6cf055654b6254866a07d1892f6cd4cde5f7d037f162093eb62930',
	'Partitions.json': '72be5e73747b7caaa240e896fb1ac0a3d98d9b2753c3995991660babd02b5090',
	'SuperBundles.json': '32dc067735bd7e6f59c2af3d8c418be264fe24717bfb68caf8aa46909898b857'
};

const failures = [];
function check(ok, message) {
	console.log((ok ? 'ok    ' : 'FAIL  ') + message);
	if (!ok) failures.push(message);
}

function readZip(buffer) {
	const files = {};
	const end = buffer.lastIndexOf(Buffer.from('PK\x05\x06', 'latin1'));
	let at = buffer.readUInt32LE(end + 16);
	for (let i = buffer.readUInt16LE(end + 10); i > 0; i--) {
		const size = buffer.readUInt32LE(at + 20);
		const nameLength = buffer.readUInt16LE(at + 28);
		const local = buffer.readUInt32LE(at + 42);
		const start = local + 30 + buffer.readUInt16LE(local + 26) + buffer.readUInt16LE(local + 28);
		const raw = buffer.subarray(start, start + size);
		files[buffer.toString('utf8', at + 46, at + 46 + nameLength)] =
			buffer.readUInt16LE(at + 10) === 0 ? raw : inflateRawSync(raw);
		at += 46 + nameLength + buffer.readUInt16LE(at + 30) + buffer.readUInt16LE(at + 32);
	}
	return files;
}

// --- Stubs for everything around the data manager ---
class Dictionary {
	map = new Map();
	setValue(key, value) { this.map.set(key, value); }
	getValue(key) { return this.map.get(key); }
	size() { return this.map.size; }
}

const parsed = []; // names of the files the manager reads and parses at boot
class JSZip {
	static loadAsync(buffer) {
		const zip = new JSZip();
		zip.files = readZip(buffer);
		zip.file = (name) => ({
			async: () => {
				parsed.push(name);
				return Promise.resolve(zip.files[name].toString('utf8'));
			}
		});
		return Promise.resolve(zip);
	}
}

const signal = { connect() {} };
globalThis.window = { vext: { SetLoadingInfo() {} } };
const stubs = {
	jszip: { default: JSZip },
	vue: { default: {} },
	'typescript-collections': { Dictionary },
	'@/script/modules/Signals': { signals: { editor: { Initializing: signal, Ready: signal }, setEBXField: signal } },
	'@/script/libs/jszip-utils': {
		JSZipUtils: class {
			getBinaryContent(path, callback) { callback(null, readFileSync('WebUI/public' + path)); }
		}
	},
	'@/script/modules/Utils': { getFilename: (name) => name, getPaths: (name) => name }
};

// Loads a real source file. Only the data manager and types/gameData are real, the rest is stubbed.
const loaded = {};
function load(path) {
	if (stubs[path]) return stubs[path];
	if (!/\/(gameData\/\w+|FrostbiteDataManager)$/.test(path)) return {};
	if (loaded[path]) return loaded[path];
	let source = readFileSync(path.replace('@/', SRC) + '.ts', 'utf8');
	source = source.replace(/^import (\w+) from '(.+)';$/gm, "const { default: $1 } = load('$2');");
	source = source.replace(/^import (\{.+\}) from '(.+)';$/gm, "const $1 = load('$2');");
	source = source.replace(/^export class (\w+)/gm, 'exports.$1 = class $1');
	// Node cannot strip parameter properties, so spell them out.
	source = source.replace(/constructor\(((?:\s*public [^\n]+\n)+)\s*\) \{ \}/, (_, params) => {
		const names = [...params.matchAll(/public (\w+)/g)].map((match) => match[1]);
		return `constructor(${params.replace(/public /g, '')}) { ${names.map((n) => `this.${n} = ${n};`).join(' ')} }`;
	});
	loaded[path] = {};
	new Function('load', 'exports', 'require', stripTypeScriptTypes(source))(load, loaded[path], () => ({}));
	return loaded[path];
}

// --- Boot ---
const { FrostbiteDataManager } = load('@/script/modules/FrostbiteDataManager');
const zipFiles = readZip(readFileSync('WebUI/public/data.zip'));
const handleFile = FrostbiteDataManager.prototype._HandleFile;
let handled = 0;
let onBooted;
const booted = new Promise((resolve) => { onBooted = resolve; });
FrostbiteDataManager.prototype._HandleFile = async function (name) {
	await handleFile.call(this, name);
	if (++handled === Object.keys(zipFiles).length) onBooted();
};
const manager = new FrostbiteDataManager();
await booted;

check(!parsed.includes('Bundles.json'), 'boot does not parse Bundles.json');
check(parsed.sort().join() === Object.keys(EXPECTED).join(), 'boot parses the five other files: ' + parsed.join(', '));
for (const [name, sha256] of Object.entries(EXPECTED)) {
	const actual = zipFiles[name] && createHash('sha256').update(zipFiles[name]).digest('hex');
	check(actual === sha256, name + ' is unchanged');
}

const partitions = JSON.parse(zipFiles['Partitions.json']);
const superBundles = JSON.parse(zipFiles['SuperBundles.json']);
const [partitionKey, partition] = Object.entries(partitions)[0];
const [superBundleKey, superBundle] = Object.entries(superBundles)[0];
const guids = new Set(Object.values(partitions).map((entry) => entry.guid.toLowerCase()));
check(manager.partitions.size() === Object.keys(partitions).length, manager.partitions.size() + ' partitions load');
check(manager.partitionGuids.size() === guids.size, manager.partitionGuids.size() + ' partition guids load');
check(manager.getPartitionByName(partitionKey)?.name === partition.name, 'a partition is found by name');
check(manager.getPartitionName(partition.guid) === partition.name, 'a partition is found by guid');
check(manager.superBundles.size() === new Set(['all', ...Object.keys(superBundles)]).size, manager.superBundles.size() + ' superbundles load');
check(manager.superBundles.getValue(superBundleKey)?.name === superBundle.name, 'a superbundle is found by name');

// --- The accessors for the removed file are gone, and nothing still calls them ---
const removed = ['getBundle', 'getBundles', 'getBundlesRaw', 'getPartitions', 'getBundlesReferencedIn'];
check(!('bundles' in manager), 'the data manager has no bundles dictionary');
check(!removed.some((name) => name in manager), 'the data manager has no bundle accessors');
check(!('bundlesReferencedIn' in manager.getPartitionByName(partitionKey)), 'FBPartition has no bundlesReferencedIn');
check(!('bundles' in manager.superBundles.getValue('all')), 'FBSuperBundle has no bundles');
const use = new RegExp(`\\b(${removed.join('|')}|bundlesReferencedIn|FBBundle|fbdMan\\.bundles)\\b`);
const users = readdirSync(SRC, { recursive: true })
	.filter((file) => /\.(ts|js|vue)$/.test(file) && use.test(readFileSync(SRC + file, 'utf8')));
check(users.length === 0, 'no source refers to them' + (users.length ? ': ' + users.join(', ') : ''));

if (failures.length) {
	console.error(failures.length + ' check(s) failed');
	process.exit(1);
}
console.log('All checks passed');
