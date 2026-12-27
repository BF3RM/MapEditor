import type { RecordRef } from './Gameplay';
import type { OutlinePoint } from './OutlineEditor';

export interface BorderArea {
	id: string;
	shape: RecordRef;
	points: OutlinePoint[];
	// What shows its outside on the minimap. Some levels of the game have none.
	pictures: RecordRef[];
	// Without a team it is for all players.
	team?: 1 | 2;
	// Rush only, from 1.
	stage?: number;
	// For some vehicles only, in place of the border of their team.
	isAircraft?: boolean;
	// The game uses it now.
	isActive?: boolean;
}

export interface BorderPlace extends OutlinePoint {
	kind: 'flag' | 'spawn' | 'vehicle';
	y: number;
	team?: 1 | 2;
}

export interface MapBorders {
	areas: BorderArea[];
	places: BorderPlace[];
	// Seconds outside before a player dies.
	returnTime?: number;
	flightHeight: number;
	isRush: boolean;
}

export function isInside({ x, z }: OutlinePoint, points: OutlinePoint[]) {
	let inside = false;
	points.forEach((to, i) => {
		const from = points[(i + points.length - 1) % points.length];
		if (to.z > z !== from.z > z && x < ((from.x - to.x) * (z - to.z)) / (from.z - to.z) + to.x) inside = !inside;
	});
	return inside;
}

export function isSameOutline(first: OutlinePoint[], second: OutlinePoint[]) {
	// A corner loses its last digits on the way to the server.
	const isSame = (one: number, other: number) => Math.abs(one - other) < 0.01;
	return (
		first.length === second.length && first.every(({ x, z }, i) => isSame(x, second[i].x) && isSame(z, second[i].z))
	);
}

/** The places that no border of their team contains. In Rush one border of the team is enough, whatever its stage. */
export function placesOutside({ areas, places }: MapBorders) {
	return places.filter(({ kind, team, x, z }) => {
		const own = areas.filter(
			(area) => (!team || !area.team || area.team === team) && (!area.isAircraft || kind === 'vehicle')
		);
		return own.length > 0 && !own.some((area) => isInside({ x, z }, area.points));
	});
}
