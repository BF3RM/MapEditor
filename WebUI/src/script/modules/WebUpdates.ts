/** Imports nothing, so WebUI/tests can run it offline. */
export interface WebUpdate {
	path: string;
	payload: any;
}

const isSpawn = ({ path, payload }: WebUpdate) =>
	path === 'HandleResponse' &&
	Array.isArray(payload) &&
	payload.length > 0 &&
	payload.every(({ type }) => type === 'SpawnedGameObject');

/**
 * Joins spawns that follow each other into one response. The Outliner adds its rows at the end of a response and
 * sorts all rows of the folder then, so one response per object makes a large project slower with every object.
 */
export function mergeSpawns(updates: WebUpdate[]): WebUpdate[] {
	const merged: WebUpdate[] = [];
	let spawns: WebUpdate | null = null;

	for (const update of updates) {
		if (!isSpawn(update)) {
			spawns = null;
			merged.push(update);
		} else if (spawns) {
			spawns.payload.push(...update.payload);
		} else {
			spawns = { path: update.path, payload: [...update.payload] };
			merged.push(spawns);
		}
	}
	return merged;
}
