import type { GameplayTarget } from './Gameplay';
import type { MaterialEntry } from './SurfaceLibrary';

// Where a panel opens: level is the viewport, document opens in the level's stack, beside opens next to the level in
// the outliner's column, side opens with Details. menu panels are in the Window menu, in this order.
type Place = 'level' | 'document' | 'beside' | 'left' | 'bottom' | 'side';

export const panels = {
	level: { title: 'Level', place: 'level', menu: true },
	terrain: { title: 'Terrain', place: 'beside', menu: true },
	light: { title: 'Light', place: 'beside', menu: true },
	map: { title: 'Map', place: 'beside', menu: true },
	outliner: { title: 'Outliner', place: 'left', menu: true },
	details: { title: 'Details', place: 'side', menu: true },
	browser: { title: 'Content Browser', place: 'bottom', menu: true },
	history: { title: 'History', place: 'side', menu: true },
	overrides: { title: 'Local Changes', place: 'side', menu: true },
	prefab: { title: 'Prefab', place: 'beside', menu: true },
	blueprint: { title: 'Blueprint', place: 'document', menu: true },
	shader: { title: 'Shader', place: 'document', menu: true },
	output: { title: 'Output Log', place: 'bottom', menu: true },
	weapon: { title: 'Weapons', place: 'document', menu: false },
	ammo: { title: 'Ammunition', place: 'document', menu: false },
	vehicle: { title: 'Vehicles', place: 'document', menu: false },
	effect: { title: 'Effect', place: 'document', menu: false },
	imports: { title: 'Blender imports', place: 'document', menu: false },
	inspection: { title: 'Game inspection', place: 'document', menu: false },
	vehiclePrototype: { title: 'Vehicle prototype', place: 'document', menu: false }
} satisfies Record<string, { title: string; place: Place; menu: boolean }>;

export type Panel = keyof typeof panels;
export interface Tab {
	id: string;
	panel: Panel;
	target: string;
	pinned: boolean;
	surface?: string;
	entry?: MaterialEntry;
	prefabName?: string;
	gameplay?: GameplayTarget;
	// The vehicle whose graph a blueprint tab shows.
	vehicle?: GameplayTarget;
	asset?: string;
}

export interface Stack {
	tabs: Tab[];
	active: string;
}
export interface Split {
	vertical: boolean;
	ratio: number;
	first: Layout;
	second: Layout;
}
export type Layout = Stack | Split;
export type Zone = 'center' | 'left' | 'right' | 'top' | 'bottom';
export interface Rect {
	x: number;
	y: number;
	w: number;
	h: number;
}

export function tab(panel: Panel, target = ''): Tab {
	return { id: target ? panel + ':' + target : panel, panel, target, pinned: false };
}

function stack(...tabs: Tab[]): Stack {
	return { tabs, active: tabs[0].id };
}

function split(first: Layout, second: Layout, ratio: number, vertical = false): Split {
	return { first, second, ratio, vertical };
}

export function defaults(): Layout {
	const top = split(
		stack(tab('outliner')),
		split(stack(tab('level')), stack(tab('details'), tab('overrides'), tab('history')), 0.74),
		0.175
	);
	return split(top, stack(tab('browser')), 0.7, true);
}

export function stacks(layout: Layout): Stack[] {
	if ('tabs' in layout) return [layout];
	return stacks(layout.first).concat(stacks(layout.second));
}

export function removeTab(root: Layout, id: string): Layout | null {
	if ('tabs' in root) {
		const index = root.tabs.findIndex((t) => t.id === id);
		if (index === -1) return root;
		root.tabs.splice(index, 1);
		if (!root.tabs.length) return null;
		if (root.active === id) root.active = root.tabs[Math.min(index, root.tabs.length - 1)].id;
		return root;
	}
	const first = removeTab(root.first, id);
	if (!first) return root.second;
	const second = removeTab(root.second, id);
	if (!second) return first;
	root.first = first;
	root.second = second;
	return root;
}

export function insert(root: Layout, where: Layout, item: Tab, zone: Zone, before = '', fraction = 0.5): Layout {
	if (where === root) {
		if (zone === 'center' && 'tabs' in root) {
			const firstLoose = root.tabs.filter((t) => t.pinned).length;
			const pos = root.tabs.findIndex((t) => t.id === before);
			const index = pos < 0 ? root.tabs.length : pos;
			root.tabs.splice(item.pinned ? Math.min(index, firstLoose) : Math.max(index, firstLoose), 0, item);
			root.active = item.id;
			return root;
		}
		const vertical = zone === 'top' || zone === 'bottom';
		if (zone === 'left' || zone === 'top') return split(stack(item), root, fraction, vertical);
		return split(root, stack(item), 1 - fraction, vertical);
	}
	if (!('tabs' in root)) {
		root.first = insert(root.first, where, item, zone, before, fraction);
		root.second = insert(root.second, where, item, zone, before, fraction);
	}
	return root;
}

// Keep panel components under one parent so moving a tab never recreates its editor.
export function arrange(root: Layout, bounds: Rect) {
	const panes: { stack: Stack; rect: Rect }[] = [];
	const bars: { split: Split; bounds: Rect; rect: Rect }[] = [];
	function place(layout: Layout, box: Rect) {
		if ('tabs' in layout) {
			panes.push({ stack: layout, rect: box });
			return;
		}
		const { vertical, ratio } = layout;
		const size = vertical ? box.h : box.w;
		const min = Math.min((size - 4) / 2, vertical ? 115 : 215);
		const first = Math.max(min, Math.min(size - 4 - min, Math.round(size * ratio)));
		const segment = (offset: number, length: number) =>
			vertical ? { ...box, y: box.y + offset, h: length } : { ...box, x: box.x + offset, w: length };
		place(layout.first, segment(0, first));
		bars.push({ split: layout, bounds: box, rect: segment(first, 4) });
		place(layout.second, segment(first + 4, size - first - 4));
	}
	place(root, bounds);
	return { panes, bars };
}

const storage = 'mapeditor.workspace.1';

export function saveLayout(layout: Layout) {
	try {
		window.localStorage.setItem(storage, JSON.stringify(layout));
	} catch {
		// Gameface can disable local storage.
	}
}

export function restoreLayout(): Layout {
	try {
		const raw = window.localStorage.getItem(storage);
		if (raw) {
			const layout = JSON.parse(raw);
			const groups = stacks(layout);
			const tabs = groups.flatMap((group) => group.tabs);
			if (
				tabs.some((t) => t.id === 'level') &&
				tabs.every((t) => t.panel in panels) &&
				groups.every((g) => g.tabs.some((t) => t.id === g.active))
			)
				return layout;
		}
	} catch {
		return defaults();
	}
	return defaults();
}

// The ids of the tabs beside a tab in the stack it left, so it can dock back in place.
export interface Neighbors {
	before?: string;
	after?: string;
}

// A tab shown in a native desktop window, with the window size to reopen it at.
export interface Popped extends Neighbors {
	tab: Tab;
	width: number;
	height: number;
}

const poppedStorage = 'mapeditor.desktop.1';

export function savePopped(popped: Popped[]) {
	try {
		window.localStorage.setItem(poppedStorage, JSON.stringify(popped));
	} catch {
		// Gameface can disable local storage.
	}
}

export function restorePopped(layout: Layout): Popped[] {
	try {
		const raw = window.localStorage.getItem(poppedStorage);
		if (!raw) return [];
		const docked = stacks(layout).flatMap((group) => group.tabs.map((t) => t.id));
		const popped: Popped[] = JSON.parse(raw);
		return popped.filter(
			(p) => p.tab && p.tab.panel in panels && p.tab.id !== 'level' && !docked.includes(p.tab.id)
		);
	} catch {
		return [];
	}
}
