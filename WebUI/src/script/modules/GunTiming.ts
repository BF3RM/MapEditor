// What a trigger press and a reload do over time in the game.
// Times are seconds from the press or from the start of the reload.

export const fireModes = { single: 0, bolt: 1, automatic: 2, burst: 3, hold: 4, detonated: 5 };
export const reloadTypes = { rounds: 0, magazine: 1, magazineOrShorter: 2 };

export interface FiringSettings {
	mode: number;
	// Rounds per minute. Burst fire uses burstRate instead.
	rate: number;
	burstRate: number;
	preDelay: number;
	releaseDelay: number;
	shotsPerPress: number;
	burst: number;
	boltDelay: number;
	boltTime: number;
	minHold: number;
	loaded: number;
}

export interface FiringSequence {
	// When firing starts, after the delay before firing and the shortest hold.
	start: number;
	shots: number[];
	// The pump or bolt movement.
	bolt: { from: number; to: number } | null;
	// When the next press can fire, or while automatic fire is held, the next round.
	ready: number;
	interval: number;
}

// How many rounds of held automatic fire the sequence shows.
const heldRounds = 4;

function shotInterval(settings: FiringSettings) {
	const rate = settings.mode === fireModes.burst ? settings.burstRate : settings.rate;
	return rate ? 60 / rate : 1;
}

export function firingSequence(settings: FiringSettings): FiringSequence {
	const { mode, preDelay, releaseDelay, loaded } = settings;
	const interval = shotInterval(settings);
	const limit = loaded < 0 ? Infinity : Math.max(1, loaded);
	// Automatic fire has no release delay.
	if (mode === fireModes.automatic) {
		const count = Math.min(limit, heldRounds);
		const shots = Array.from({ length: count }, (_, i) => preDelay + i * interval);
		return { start: preDelay, shots, bolt: null, ready: preDelay + count * interval, interval };
	}

	const start = preDelay + (mode === fireModes.hold ? settings.minHold : 0);
	const first = start + releaseDelay;
	// The engine takes the release delay off the wait between rounds of one press.
	const gap = Math.max(0, interval - releaseDelay);
	if (mode === fireModes.bolt) {
		const from = first + gap + settings.boltDelay;
		const to = from + settings.boltTime;
		return { start, shots: [first], bolt: { from, to }, ready: to, interval };
	}

	let count = 1;
	if (mode === fireModes.burst) count = settings.burst;
	else if (mode === fireModes.single) count = settings.shotsPerPress;
	const shots = Array.from({ length: Math.min(limit, Math.max(1, count)) }, (_, i) => first + i * gap);
	return { start, shots, bolt: null, ready: shots[shots.length - 1] + interval, interval };
}

export interface ReloadSettings {
	type: number;
	time: number;
	// Below 0 the normal time counts.
	timeWithRounds: number;
	// The part of a cycle after which the ammunition counts.
	threshold: number;
	emptyDelay: number;
	capacity: number;
	reserve: number;
	wholeMagazines: boolean;
	loaded: number;
}

export interface ReloadCycle {
	from: number;
	transfer: number;
	to: number;
	// The cycle uses the time with rounds left.
	short: boolean;
	loaded: number;
	reserve: number;
}

export function reloadCycles(settings: ReloadSettings): ReloadCycle[] {
	const { type, capacity, threshold } = settings;
	const cycles: ReloadCycle[] = [];
	let { loaded } = settings;
	// Below 0 the reserve is unlimited.
	let reserve = settings.reserve < 0 ? Infinity : settings.reserve;
	let from = loaded === 0 ? settings.emptyDelay : 0;

	while (loaded < capacity && reserve > 0) {
		const short = loaded > 0 && type !== reloadTypes.magazine && settings.timeWithRounds >= 0;
		const time = short ? settings.timeWithRounds : settings.time;
		let wanted = capacity - loaded;
		if (type === reloadTypes.rounds) wanted = 1;
		// The first round of an empty weapon goes into the chamber, so the magazine is one short.
		else if (type === reloadTypes.magazineOrShorter && loaded === 0) wanted = capacity - 1;
		const added = Math.min(wanted, reserve);
		loaded += added;
		reserve = Math.max(0, reserve - (settings.wholeMagazines ? Math.max(added, capacity) : added));
		cycles.push({ from, transfer: from + time * threshold, to: from + time, short, loaded, reserve });
		if (type !== reloadTypes.rounds) break;
		from += time;
	}
	return cycles;
}
