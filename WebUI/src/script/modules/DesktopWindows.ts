import Vue from 'vue';

// Native mod views can show parts of this page in desktop windows beside the game. Native grows the
// page to the right of the game area and presents each window rect to its own desktop window.

export interface DesktopWindow {
	id: string;
	x: number;
	y: number;
	width: number;
	height: number;
}

interface Notification {
	width: number;
	height: number;
	windows: DesktopWindow[];
	rejected?: string[];
}

// width and height are the game area in page pixels. Window rects are in page space.
export const desktopWindows = Vue.observable({
	available: !!window.__desktopWindows,
	width: window.innerWidth,
	height: window.innerHeight,
	windows: [] as DesktopWindow[]
});

const pending = new Set<string>();
const closedHandlers: ((id: string) => void)[] = [];
let notified = false;

// Until native reports the game size, the page is the game area. Registered at import, so it runs
// before the resize handlers of the modules that read the size.
window.addEventListener('resize', () => {
	if (notified) return;
	desktopWindows.width = window.innerWidth;
	desktopWindows.height = window.innerHeight;
});

export function desktopWindowAt(x: number, y: number) {
	return desktopWindows.windows.find((w) => x >= w.x && y >= w.y && x < w.x + w.width && y < w.y + w.height);
}

// The area a page point is shown in: its desktop window, or the game area.
export function desktopBounds(x: number, y: number) {
	return desktopWindowAt(x, y) || { x: 0, y: 0, width: desktopWindows.width, height: desktopWindows.height };
}

function send(request: object) {
	if (desktopWindows.available) WebUI.Call('DesktopWindow', JSON.stringify(request));
}

export function openDesktopWindow(id: string, title: string, width: number, height: number) {
	if (!desktopWindows.available) return;
	pending.add(id);
	send({ action: 'open', id, title, width: Math.round(width), height: Math.round(height) });
}

export function closeDesktopWindow(id: string) {
	pending.delete(id);
	desktopWindows.windows = desktopWindows.windows.filter((w) => w.id !== id);
	send({ action: 'close', id });
}

export function focusDesktopWindow(id: string) {
	send({ action: 'focus', id });
}

// Called when native closed, refused or lost a window. A late notification can still report an id
// that the page closed itself, so handlers ignore ids they no longer show in a window.
export function onDesktopWindowClosed(handler: (id: string) => void) {
	closedHandlers.push(handler);
	return () => {
		const index = closedHandlers.indexOf(handler);
		if (index !== -1) closedHandlers.splice(index, 1);
	};
}

window.onDesktopWindows = (state: Notification) => {
	const open = new Set(state.windows.map((w) => w.id));
	const closed = new Set(state.rejected);
	for (const w of desktopWindows.windows) {
		if (!open.has(w.id)) closed.add(w.id);
	}
	for (const id of closed) pending.delete(id);
	for (const id of open) pending.delete(id);

	const resized = state.width !== desktopWindows.width || state.height !== desktopWindows.height;
	notified = true;
	desktopWindows.width = state.width;
	desktopWindows.height = state.height;
	desktopWindows.windows = state.windows;

	for (const id of closed) {
		for (const handler of closedHandlers.slice()) handler(id);
	}
	if (resized) window.dispatchEvent(new Event('resize'));
};
