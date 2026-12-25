// Offline guard for what Gameface (Cohtml 2.2.7, the in-game WebUI) cannot draw, measured in-game on
// 2026-12-17. A desktop browser renders all of these fine, so without this the next regression is
// again only visible in-game. `tests/run.sh` runs it with node over WebUI/src.
//
//   - Roboto renders at font-weight 400, 500 and 700 only, never italic/oblique. Anything else falls
//     back to a monospace font without the UI's punctuation (an em dash became a missing-glyph box).
//   - An icon font's glyph is `content: "\e6df"`: Gameface prints the escape as text ("\e6df 2 elements").
//     So element-ui's el-icon-* classes are off limits in templates.
//   - The `flex-flow` shorthand is ignored: `flex-flow: column nowrap` left every vector/struct label
//     beside its value instead of above it, squeezing the value boxes. Write flex-direction + flex-wrap.
//   - `window.location = window.location` does nothing, so the page stays. Write window.location.reload().
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const src = process.argv[2];
if (!src) {
	console.error('usage: node gameface_css.test.mjs <WebUI/src>');
	process.exit(2);
}

function files(dir, types = /\.(vue|scss|css)$/, out = []) {
	for (const name of readdirSync(dir)) {
		const p = join(dir, name);
		if (statSync(p).isDirectory()) {
			// third-party themes are not ours to edit (and are not used in-game)
			if (name !== 'themes' && name !== 'libs') files(p, types, out);
		} else if (types.test(name)) {
			out.push(p);
		}
	}
	return out;
}

/** Strip @font-face blocks: they declare the files, they do not ask for a face. */
function withoutFontFaces(text) {
	return text.replace(/@font-face\s*{[^}]*}/g, '');
}

let passed = 0;
function test(name, fn) {
	try {
		fn();
		passed++;
		console.log('PASS ' + name);
	} catch (e) {
		console.log('FAIL ' + name + ': ' + (e && e.message));
		process.exitCode = 1;
	}
}

const read = (p) => ({ p: relative(src, p), text: withoutFontFaces(readFileSync(p, 'utf8')) });
const all = files(src).map(read);

function hits(re, where = all) {
	const out = [];
	for (const f of where) {
		f.text.split('\n').forEach((line, i) => {
			if (re.test(line)) out.push(f.p + ':' + (i + 1) + ': ' + line.trim());
		});
	}
	return out;
}

test('only font weights Gameface has a face for (400, 500, 700, normal, bold)', () => {
	assert.deepEqual(hits(/font-weight\s*:\s*(100|200|300|600|800|900|lighter|bolder)\b/), []);
});

test('no italic or oblique text (Gameface has no italic face)', () => {
	assert.deepEqual(hits(/font-style\s*:\s*(italic|oblique)\b/), []);
});

test('no element-ui icon-font classes in templates (the escape prints as text)', () => {
	assert.deepEqual(hits(/\bel-icon-[a-z]/), []);
});

test('no flex-flow shorthand (Gameface ignores it; use flex-direction and flex-wrap)', () => {
	assert.deepEqual(hits(/(^|[;{\s])flex-flow\s*:/), []);
});

test('no page reload by assigning window.location to itself (Gameface ignores it)', () => {
	assert.deepEqual(hits(/window\.location = .*\blocation;/, files(src, /\.(vue|ts)$/).map(read)), []);
});

console.log(passed + ' passed');
