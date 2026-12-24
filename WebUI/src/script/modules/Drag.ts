// Follows a mouse drag from e until the button is released or the window loses focus. update gets the distance from
// the press. Returns the function that ends the drag early. done gets false when that function ends it, and otherwise
// the event that did.
export function trackDrag(
	e: MouseEvent,
	update: (dx: number, dy: number, ev: MouseEvent) => void,
	done?: (released: boolean, end?: Event) => void
) {
	e.preventDefault();
	const move = (ev: MouseEvent) => {
		if (ev.buttons === 0) return release(ev);
		update(ev.clientX - e.clientX, ev.clientY - e.clientY, ev);
	};
	const release = (ev: Event) => end(true, ev);
	const end = (released: boolean, ev?: Event) => {
		document.removeEventListener('mousemove', move);
		document.removeEventListener('mouseup', release);
		window.removeEventListener('blur', release);
		done?.(released, ev);
	};
	document.addEventListener('mousemove', move);
	document.addEventListener('mouseup', release);
	window.addEventListener('blur', release);
	return () => end(false);
}
