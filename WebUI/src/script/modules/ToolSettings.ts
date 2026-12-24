import Vue from 'vue';

const STORAGE_KEY = 'mapeditor.toolSettings';

// How the tools of the level view work: the menu Tools in the header of the level. Gameface keeps localStorage for the
// current client run only.
export const toolSettings = Vue.observable({
	// Ctrl while the gizmo moves an object: metres per step.
	moveStep: 0.5,
	// Ctrl while the gizmo turns an object: degrees per step.
	angleStep: 5,
	// [ and ]: degrees per press.
	turnStep: 90,
	// Clicks hit what a bullet hits. Otherwise they hit all that stops a soldier, also an invisible wall.
	throughInvisible: false
});

export function saveToolSettings() {
	try {
		window.localStorage.setItem(STORAGE_KEY, JSON.stringify(toolSettings));
	} catch (e) {
		// The settings work without it, until the page loads again.
	}
}

try {
	Object.assign(toolSettings, JSON.parse(window.localStorage.getItem(STORAGE_KEY) || '{}'));
} catch (e) {
	// The defaults stay.
}
