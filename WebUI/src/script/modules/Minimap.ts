import Vue from 'vue';
import type { UploadedFile } from '@/script/components/EditorComponents/Weapon/AuthorFiles';
import { clearError, onGameplayPush, request, runOp, showError } from './Gameplay';

export interface MinimapState {
	// The author's file, when it is no photo of the level.
	picture?: string;
	// Names the picture of the project's own minimap.
	preview?: string;
	// The picture as a PNG in base 64.
	png?: string;
	// How strong the photo is, from 0 to 1.
	photo: number;
	// Whether the houses and the roads are shown.
	shapes: boolean;
}

// The errors of the Map window.
const path = 'map';

// It goes on while the page is closed.
export const making = Vue.observable({ id: '', done: 0 });

// Takes up to half a minute. The minimap is one step of the History.
export async function makeMinimap(picture?: string | UploadedFile) {
	const id = 'minimap' + Date.now();
	clearError(path);
	making.id = id;
	making.done = 0;
	try {
		await request('makeMinimap', { build: id, picture });
	} catch (error) {
		making.id = '';
		showError(error, path);
	}
}

export function cancelMinimap() {
	request('cancelMinimap', { build: making.id }).catch((error) => showError(error, path));
}

onGameplayPush('minimapProgress', ({ done }: { done: number }) => (making.done = done));

onGameplayPush('minimapMade', ({ id, error, isCancelled }: { id: string; error?: string; isCancelled?: boolean }) => {
	making.id = '';
	if (isCancelled) return;
	if (error) showError(error, path);
	else runOp('Make a minimap', 'useMinimap', { build: id, path }).catch(() => undefined);
});
