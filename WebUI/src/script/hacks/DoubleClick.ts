import { DOUBLE_CLICK_MS } from '@/script/modules/Utils';
import { inEngine } from '@/script/modules/VEXT';

// Gameface sends no dblclick, and its mouse events have no detail, the count of the presses in a row. This adds both.
const DOUBLE_CLICK_PIXELS = 4;

let count = 0;
let last = { button: -1, time: 0, x: 0, y: 0 };

function setCount(e: MouseEvent) {
	Object.defineProperty(e, 'detail', { value: count });
}

function isAtLastPress(e: MouseEvent) {
	return (
		e.button === last.button &&
		Math.abs(e.clientX - last.x) <= DOUBLE_CLICK_PIXELS &&
		Math.abs(e.clientY - last.y) <= DOUBLE_CLICK_PIXELS
	);
}

function onPress(e: MouseEvent) {
	const isRepeated = isAtLastPress(e) && Date.now() - last.time < DOUBLE_CLICK_MS;

	count = isRepeated ? count + 1 : 1;
	last = { button: e.button, time: Date.now(), x: e.clientX, y: e.clientY };
	setCount(e);
}

function onRelease(e: MouseEvent) {
	setCount(e);
	// The release of a drag is somewhere else.
	if (e.button !== 0 || count % 2 !== 0 || !isAtLastPress(e)) return;

	// A browser sends it after the click of this release. Gameface clears the target of an event when it is through.
	const target = e.target!;
	setTimeout(() => target.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true })));
}

if (inEngine) {
	window.addEventListener('mousedown', onPress, true);
	window.addEventListener('mouseup', onRelease, true);
	window.addEventListener('click', setCount, true);
}
