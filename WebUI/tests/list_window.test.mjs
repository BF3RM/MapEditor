import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const w = createRequire(import.meta.url)(process.argv[2]);

// 1000 rows of 25 px in a 500 px viewport: 25000 px of content, last scroll position 24500.
assert.deepEqual(w.visibleRange(0, 500, 25, 1000, 6), { start: 0, end: 26 });
assert.deepEqual(w.visibleRange(2500, 500, 25, 1000, 6), { start: 94, end: 126 });

// A position past the end must still fill the viewport from its first row.
assert.deepEqual(w.visibleRange(24900, 500, 25, 1000, 6), { start: 974, end: 1000 });
assert.deepEqual(w.visibleRange(1e6, 500, 25, 1000, 6), { start: 974, end: 1000 });
assert.deepEqual(w.visibleRange(300, 500, 25, 4, 6), { start: 0, end: 4 });
assert.deepEqual(w.visibleRange(NaN, 500, 25, 0, 6), { start: 0, end: 0 });

assert.equal(w.scrollToReveal(10, 0, 500, 25, 1000), null);
assert.equal(w.scrollToReveal(500, 0, 500, 25, 1000), 12375);
assert.equal(w.scrollToReveal(2, 5000, 500, 25, 1000), 0);
assert.equal(w.scrollToReveal(999, 0, 500, 25, 1000), 24500, 'the last row scrolls to the end, not past it');

assert.equal(w.thumbFor(0, 400, 500, 500), null, 'no thumb when everything fits');
for (const scroll of [0, 1234, 24500]) {
	const thumb = w.thumbFor(scroll, 25000, 500, 480);
	assert.equal(thumb.height, w.MIN_THUMB);
	assert.ok(thumb.top >= 0 && thumb.top + thumb.height <= 480 + 1e-9);
	assert.ok(Math.abs(w.scrollForThumb(thumb.top, 25000, 500, 480) - scroll) < 1e-6);
}
assert.equal(w.scrollForThumb(-50, 25000, 500, 480), 0);
assert.equal(w.scrollForThumb(9999, 25000, 500, 480), 24500);

console.log('list_window: ok');
