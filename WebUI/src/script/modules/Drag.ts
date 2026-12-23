// Follows a mouse drag from e until the button is released or the window loses focus. update gets the distance from
// the press. Returns the function that ends the drag early. done gets false when that function ends it.
export function trackDrag(e: MouseEvent, update: (dx: number, dy: number) => void, done?: (released: boolean) => void) {
	e.preventDefault();
	const move = (ev: MouseEvent) => {
		if (ev.buttons === 0) return release();
		update(ev.clientX - e.clientX, ev.clientY - e.clientY);
	};
	const release = () => end(true);
	const end = (released: boolean) => {
		document.removeEventListener('mousemove', move);
		document.removeEventListener('mouseup', release);
		window.removeEventListener('blur', release);
		done?.(released);
	};
	document.addEventListener('mousemove', move);
	document.addEventListener('mouseup', release);
	window.addEventListener('blur', release);
	return () => end(false);
}
