import type { DirectiveOptions } from 'vue';
import { desktopWindows } from '@/script/modules/DesktopWindows';
import { afterLayout } from '@/script/modules/Utils';

/** The part of the screen that shows the level, from -1 to 1 with y up. The panels cover the rest. */
export const levelView = { left: -1, right: 1, bottom: -1, top: 1 };

// The place of an element on the screen, as levelView.
function placeOf(element: HTMLElement) {
	const rect = element.getBoundingClientRect();
	const { width, height } = desktopWindows;
	return {
		left: (rect.left / width) * 2 - 1,
		right: (rect.right / width) * 2 - 1,
		top: 1 - (rect.top / height) * 2,
		bottom: 1 - (rect.bottom / height) * 2
	};
}

const covers = new Set<HTMLElement>();

function sendCovers() {
	afterLayout(() => window.vext.SendEvent('SetLevelCovers', Array.from(covers, placeOf)));
}

/** v-over-level, for a menu or popup that can be over the level. The game draws its lines over the page, but not there. */
export const overLevel: DirectiveOptions = {
	inserted(element) {
		covers.add(element);
		sendCovers();
	},
	componentUpdated: sendCovers,
	unbind(element) {
		covers.delete(element);
		sendCovers();
	}
};

/** Reads the place of the Level panel's body. The game draws boxes and handles only there. */
export function readLevelView(body: HTMLElement) {
	if (body.getBoundingClientRect().width === 0) return;

	const { width, height } = desktopWindows;
	Object.assign(levelView, placeOf(body));
	window.vext.SendEvent('SetLevelView', { ...levelView, aspect: width / height });
}
