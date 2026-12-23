import { desktopWindows } from '@/script/modules/DesktopWindows';

/** The part of the screen that shows the level, from -1 to 1 with y up. The panels cover the rest. */
export const levelView = { left: -1, right: 1, bottom: -1, top: 1 };

/** Reads the place of the Level panel's body. The game draws boxes and handles only there. */
export function readLevelView(body: HTMLElement) {
	const rect = body.getBoundingClientRect();
	if (rect.width === 0) return;

	const { width, height } = desktopWindows;
	levelView.left = (rect.left / width) * 2 - 1;
	levelView.right = (rect.right / width) * 2 - 1;
	levelView.top = 1 - (rect.top / height) * 2;
	levelView.bottom = 1 - (rect.bottom / height) * 2;
	window.vext.SendEvent('SetLevelView', { ...levelView, aspect: width / height });
}
