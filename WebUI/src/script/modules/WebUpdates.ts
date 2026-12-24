/**
 * Imports nothing, so WebUI/tests can run it offline.
 */
export interface WebUpdate {
	path: string;
	payload: any;
}

const isSpawn = (update: WebUpdate) =>
	update.path === 'HandleResponse' &&
	Array.isArray(update.payload) &&
	update.payload.length > 0 &&
	update.payload.every((result: any) => result.type === 'SpawnedGameObject');

/**
 * Joins spawns that follow each other into one response. The scene tree is rebuilt at the end of a
 * response, over all its rows: once per object made a large project slower with every object.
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
