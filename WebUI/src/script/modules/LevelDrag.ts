import { MoveObjectMessage, PreviewDestroyMessage, PreviewSpawnMessage } from '@/script/messages/MessagesIndex';
import { trackDrag } from '@/script/modules/Drag';
import { keyName } from '@/script/modules/Graph';
import { CtrRef } from '@/script/types/CtrRef';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { Vec3 } from '@/script/types/primitives/Vec3';

// The pointer moves this far before a press is a drag.
const DRAG_PIXELS = 5;

/** What a drag puts into the level. */
export interface Placeable {
	/** What the preview shows. Without it, only the label follows the pointer. */
	blueprint?: CtrRef;
	variation: number;
	/** The text beside the pointer over a place of the level. Without it, the name of the source. */
	labelAt?(transform: LinearTransform): string;
	/** Shift at the drop goes on placing: each click puts another one, until Shift is up. */
	repeats?: boolean;
	place(transform: LinearTransform): void;
}

export interface DragSource {
	name: string;
	/** Why it cannot be placed. */
	refusal?: string;
	/** Null when the level cannot get it. The source shows the reason itself. */
	load(): Promise<Placeable | null>;
	/** The button was released there while the object still loads. */
	dropLoading?(transform: LinearTransform): void;
}

/** The text beside the pointer. */
export interface DragLabel {
	x: number;
	y: number;
	text: string;
}

function isOverLevel(e: MouseEvent) {
	const panel = document.querySelector('.fx-viewport .panel-body');
	if (!panel) return false;

	// The panel has no size while another tab is in front.
	const { left, right, top, bottom } = panel.getBoundingClientRect();
	return e.clientX >= left && e.clientX < right && e.clientY >= top && e.clientY < bottom;
}

/** The place of the level under the pointer. Null when none of the views is there. */
async function placeUnder(e: MouseEvent): Promise<LinearTransform | null> {
	const { x, y, z } = window.editor.threeManager.getMouse3D(e);
	const { position } = await window.vext.request('LevelPoint', { direction: { x, y, z } });
	if (!position) return null;

	const transform = new LinearTransform();
	transform.trans = Vec3.setFromTable(position);
	return transform;
}

/**
 * Lets the author drag an object from a press on it into the level. A preview that only the author sees follows the
 * pointer. The object is placed where the button is released, also when it is still loading then. Escape or a
 * press of another button ends the drag.
 */
export function dragIntoLevel(press: MouseEvent, source: DragSource, showLabel: (label: DragLabel | null) => void) {
	const guid = window.editor.config.PreviewGameObjectGuid;
	let pointer = press;
	let levelText = source.name;
	let isDragging = false;
	let isPreviewed = false;
	let isOver = false;
	let placeable: Placeable | null = null;
	let loading: Promise<Placeable | null> | null = null;

	const hidePreview = () => {
		if (isPreviewed) window.vext.SendMessage(new PreviewDestroyMessage(new GameObjectTransferData({ guid })));
		isPreviewed = false;
	};

	const movePreview = async () => {
		const target = pointer;
		const transform = await placeUnder(target);
		if (isOver || !placeable || !transform || target !== pointer || !isOverLevel(target)) return;

		if (placeable.labelAt) {
			levelText = placeable.labelAt(transform);
			showLabel({ x: target.clientX, y: target.clientY, text: levelText });
		}
		if (!placeable.blueprint) return;

		if (isPreviewed) {
			window.vext.SendMessage(new MoveObjectMessage(new GameObjectTransferData({ guid, transform })));
		} else {
			const { blueprint: blueprintCtrRef, variation } = placeable;
			const preview = new GameObjectTransferData({ guid, blueprintCtrRef, transform, variation });
			window.vext.SendMessage(new PreviewSpawnMessage(preview));
			isPreviewed = true;
		}
	};

	const update = () => {
		const isInLevel = isOverLevel(pointer);
		let text = source.name;
		if (isInLevel && source.refusal) text = source.refusal;
		else if (isInLevel) text = placeable ? levelText : 'Loading ' + text;
		showLabel({ x: pointer.clientX, y: pointer.clientY, text });

		if (!isInLevel) hidePreview();
		else if (placeable) movePreview();
	};

	const start = async () => {
		isDragging = true;
		if (source.refusal) return;

		loading = source.load();
		placeable = await loading;
		if (isOver) return;
		if (placeable) update();
		else stop();
	};

	const drop = async () => {
		const transform = await placeUnder(pointer);
		if (!transform) return;
		if (!placeable) source.dropLoading?.(transform);

		const loaded = await loading;
		loaded?.place(transform);
		if (loaded?.repeats && pointer.shiftKey) repeat();
	};

	const repeat = () => {
		const onMove = (e: MouseEvent) => {
			pointer = e;
			update();
		};
		const onPress = (e: MouseEvent) => {
			end();
			if (e.button !== 0 || !isOverLevel(e)) return;
			e.stopImmediatePropagation();
			pointer = e;
			drop();
		};
		const onEscape = (e: KeyboardEvent) => {
			if (keyName(e) !== 'escape') return;
			e.stopPropagation();
			end();
		};
		const end = () => {
			isOver = true;
			window.removeEventListener('mousemove', onMove, true);
			window.removeEventListener('mousedown', onPress, true);
			window.removeEventListener('keydown', onEscape, true);
			window.removeEventListener('blur', end);
			showLabel(null);
			hidePreview();
		};

		isOver = false;
		window.addEventListener('mousemove', onMove, true);
		window.addEventListener('mousedown', onPress, true);
		window.addEventListener('keydown', onEscape, true);
		window.addEventListener('blur', end);
		update();
	};

	const onKey = (e: KeyboardEvent) => {
		if (keyName(e) !== 'escape') return;
		e.stopPropagation();
		stop();
	};

	// trackDrag keeps the focus where it is, and a text field would then get the keys that are for the level.
	(document.activeElement as HTMLElement | null)?.blur();
	const stop = trackDrag(
		press,
		(dx, dy, e) => {
			pointer = e;
			if (!isDragging && Math.hypot(dx, dy) >= DRAG_PIXELS) start();
			if (isDragging) update();
		},
		(_released, end) => {
			isOver = true;
			window.removeEventListener('keydown', onKey, true);
			window.removeEventListener('mousedown', stop, true);
			showLabel(null);
			hidePreview();

			// Not where the button was released outside the window, or when the window lost the focus.
			if (!isDragging || source.refusal || end?.type !== 'mouseup' || !isOverLevel(end as MouseEvent)) return;
			pointer = end as MouseEvent;
			drop();
		}
	);
	window.addEventListener('keydown', onKey, true);
	// The right button starts the flying camera, and the game then releases all buttons in the page.
	window.addEventListener('mousedown', stop, true);
}
