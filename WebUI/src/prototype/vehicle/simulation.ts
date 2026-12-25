import type { Axle, Measured, Move } from './data';

// Stands in for the game's test drive: full throttle on a straight road, a full stop and a tight circle.

export interface Drive {
	measured: Measured;
	// Speed in km/h by metre.
	points: [number, number][];
	// What kept it from the wish.
	limit: '' | 'grip' | 'engine';
	gripNeeded: number;
}

export function roadLength(move: Move) {
	return move === 'helicopter' || move === 'jet' ? 4000 : 600;
}

function round(value: number, step: number) {
	return Number((Math.round(value / step) * step).toFixed(1));
}

// The wished time to 50 km/h gives the push of the engine, the grip limits what reaches the ground.
export function push(move: Move, values: Record<string, number>, axles: Axle[]) {
	const wished = 50 / 3.6 / (values.toFifty || 4);
	if (move !== 'wheels' && move !== 'tracks') return { wished, real: wished };
	const driven = move === 'tracks' ? 1 : axles.filter((axle) => axle.drives).length / Math.max(1, axles.length);
	const slips = (values.grip / 100) * 14 * driven;
	return { wished, real: Math.min(wished, slips) };
}

// stopsWithin is the measured way of the stock vehicle from 50 km/h to a stop.
export function testDrive(move: Move, values: Record<string, number>, axles: Axle[], stopsWithin: number): Drive {
	const { wished, real } = push(move, values, axles);
	const top = values.topSpeed / 3.6;
	const points: [number, number][] = [[0, 0]];
	const step = 0.05;
	let speed = 0;
	let way = 0;
	let toFifty = 0;
	let time = 0;
	while (way < roadLength(move) && time < 90 && real > 0) {
		time += step;
		// Nearly constant at first and weak close to the top speed.
		speed = Math.min(top, speed + real * step * Math.max(0.02, 1 - Math.pow(speed / top, 6)));
		way += speed * step;
		if (!toFifty && speed * 3.6 >= Math.min(50, values.topSpeed * 0.98)) toFifty = time;
		if (time >= points.length * 0.25) points.push([way, speed * 3.6]);
	}
	const reached = speed * 3.6;
	const grip = move === 'wheels' || move === 'tracks' ? (values.grip / 100) * 14 : Infinity;
	const braking = Math.max((stopsWithin * 100) / (values.brakes || 100), (50 / 3.6) ** 2 / (2 * grip));
	const measured = {
		topSpeed: reached > values.topSpeed * 0.97 ? values.topSpeed : Math.round(reached),
		toFifty: round(toFifty, 0.1),
		braking: Math.round(braking),
		turning: round(Math.max(values.turning || 8, (2 * (20 / 3.6) ** 2) / grip), 0.1)
	};
	let limit: Drive['limit'] = '';
	if (real < wished * 0.97) limit = 'grip';
	else if (values.toFifty && measured.topSpeed < values.topSpeed) limit = 'engine';
	const gripNeeded = real ? (values.grip * wished) / real : 100;
	return { measured, points, limit, gripNeeded };
}
