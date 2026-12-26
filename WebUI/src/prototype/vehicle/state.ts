import Vue from 'vue';
import {
	fields,
	gunFields,
	guns,
	jobNames,
	levelName,
	levelPlaces,
	moveNames,
	otherHandling,
	partCosts,
	partLimit,
	partNames,
	rounds,
	seatFields,
	sources,
	wheelSets
} from './data';
import type {
	Armor,
	Axle,
	BlenderFile,
	BlenderModel,
	Field,
	Job,
	MountedGun,
	Part,
	Place,
	Round,
	Seat,
	SoundUse,
	Source,
	Upgrade,
	Value,
	Values
} from './data';
import { testDrive } from './simulation';
import type { Drive } from './simulation';

export interface Vehicle {
	id: string;
	name: string;
	source: string;
	stock: boolean;
	values: Values;
	seats: Seat[];
	axles: Axle[];
	// Model ids by job. A missing one is the source's.
	models: Partial<Record<Job, string>>;
	hidden: string[];
	upgrades: Upgrade[];
	sounds: Partial<Record<SoundUse, string>>;
	files: BlenderFile[];
	displayName: string;
}

export interface FieldTarget {
	value: Value;
	original?: Value;
	set: (value: Value) => void;
	reset?: () => void;
}

export interface Note {
	text: string;
	// The change that resolves it, when one setting does.
	fix?: { label: string; apply: () => void };
	// The setting that it is about.
	key?: string;
}

export interface Arrival {
	file: string;
	again: boolean;
	placed: string[];
	added: string[];
}

export type Side = 'front' | 'side' | 'back';
export const sides: Side[] = ['front', 'side', 'back'];

interface Step {
	label: string;
	before: string;
	at: number;
}

// Which list Take from shows.
export type Taking = 'handling' | 'wheels' | 'seat' | 'gun' | 'damage' | 'upgrade' | 'sound';

export const prototype = Vue.observable({
	creating: false,
	building: false,
	vehicle: null as Vehicle | null,
	// Every vehicle that was opened or made, by id.
	vehicles: {} as Record<string, Vehicle>,
	places: JSON.parse(JSON.stringify(levelPlaces)) as typeof levelPlaces,
	// The place in the level that the vehicle was opened from.
	place: '',
	part: 'vehicle' as Part,
	seat: '',
	view: 'outside' as 'outside' | 'seat' | 'behind',
	arrival: null as Arrival | null,
	play: '' as '' | 'game' | 'edit',
	spawned: 0,
	// Labels of the changes that put the vehicle back to the start while the author edits during Play.
	putBack: [] as string[],
	keepsDriving: false,
	drive: null as Drive | null,
	// The settings that the last test drive used.
	drivenWith: '',
	hit: { round: 'rpg', side: 'front' as Side },
	undo: [] as Step[],
	redo: [] as Step[]
});

export function vehicle() {
	return prototype.vehicle!;
}

export function sourceOf(own = vehicle()): Source {
	return sources.find((item) => item.id === own.source)!;
}

function copy<T>(value: T): T {
	return JSON.parse(JSON.stringify(value));
}

function snapshot() {
	return JSON.stringify([vehicle(), prototype.places]);
}

function restore(text: string) {
	const [own, places] = JSON.parse(text);
	if (vehicle().id !== own.id) Vue.delete(prototype.vehicles, vehicle().id);
	Vue.set(prototype.vehicles, own.id, own);
	prototype.vehicle = own;
	prototype.places = places;
	if (!own.seats.some((seat: Seat) => seat.id === prototype.seat)) prototype.seat = '';
	prototype.arrival = null;
}

// Every change goes through here. One drag of a slider is one step.
export function edit(label: string, change: () => void) {
	const before = snapshot();
	prototype.arrival = null;
	change();
	if (snapshot() === before) return;
	const now = Date.now();
	const last = prototype.undo[prototype.undo.length - 1];
	if (last && last.label === label && now - last.at < 800) last.at = now;
	else prototype.undo.push({ label, before, at: now });
	prototype.redo = [];
}

function needsSpawn(label: string) {
	if (!prototype.play) return;
	if (!prototype.putBack.includes(label)) prototype.putBack.push(label);
	prototype.keepsDriving = false;
	prototype.spawned++;
}

function travel(from: Step[], to: Step[]) {
	const step = from.pop();
	if (!step) return;
	to.push({ ...step, before: snapshot(), at: 0 });
	restore(step.before);
	needsSpawn(step.label);
}

export function undo() {
	travel(prototype.undo, prototype.redo);
}

export function redo() {
	travel(prototype.redo, prototype.undo);
}

function newVehicle(id: string, name: string, stock: boolean, source: Source): Vehicle {
	return {
		id,
		name,
		stock,
		source: source.id,
		values: {},
		seats: copy(source.seats),
		axles: copy(source.axles),
		models: {},
		hidden: [],
		upgrades: copy(source.upgrades),
		sounds: {},
		files: [],
		displayName: name
	};
}

function show(own: Vehicle) {
	if (!prototype.vehicles[own.id]) Vue.set(prototype.vehicles, own.id, own);
	prototype.vehicle = prototype.vehicles[own.id];
	prototype.creating = false;
	prototype.part = 'vehicle';
	prototype.seat = '';
	prototype.view = 'outside';
	prototype.arrival = null;
	prototype.drive = null;
	prototype.drivenWith = '';
	prototype.undo = [];
	prototype.redo = [];
}

export function openVehicle(id: string, place = '') {
	const source = sources.find((item) => item.id === id);
	show(prototype.vehicles[id] || newVehicle(id, source!.name, true, source!));
	prototype.place = place;
}

// Without the author's changes.
export function stockVehicle(source = sourceOf()) {
	return newVehicle(source.id, source.name, true, source);
}

export function isChanged(own: Vehicle) {
	const stock = stockVehicle(sourceOf(own));
	return JSON.stringify({ ...own, files: [] }) !== JSON.stringify(stock);
}

// A new vehicle starts as a copy of a stock one, or of an open one with its changes.
export function createVehicle(name: string, from: string) {
	const own = prototype.vehicles[from];
	const source = sources.find((item) => item.id === (own ? own.source : from.replace('stock:', '')))!;
	const id = 'project:' + name + ':' + Date.now();
	show({ ...copy(own || newVehicle(id, name, false, source)), id, name, displayName: name, stock: false });
	prototype.place = '';
}

export function closeVehicle() {
	prototype.vehicle = null;
	prototype.place = '';
}

export function places(own = vehicle()) {
	return prototype.places.filter((item) => item.vehicle === own.id);
}

// Keeps the changes to one vehicle of the level or to this level. Both make a copy that takes over the changes, and
// the stock vehicle goes back to what it was.
export function narrow(reach: 'place' | 'level') {
	const stock = vehicle();
	const targets = reach === 'place' ? places().filter((item) => item.id === prototype.place) : places();
	const { place, part, seat, undo: steps } = prototype;
	const before = snapshot();
	const note = reach === 'place' ? targets[0].name : levelName;
	createVehicle(stock.name + ' (' + note + ')', stock.id);
	const ids = targets.map((item) => item.id);
	prototype.places = prototype.places.map((item) =>
		ids.includes(item.id) ? { ...item, vehicle: vehicle().id } : item
	);
	vehicle().displayName = stock.displayName;
	prototype.place = place;
	Vue.delete(prototype.vehicles, stock.id);
	prototype.part = part;
	prototype.seat = seat;
	prototype.undo = steps.concat({ label: 'Change only ' + note, before, at: 0 });
}

export function openPart(part: Part) {
	prototype.part = part;
	prototype.seat = '';
	prototype.arrival = null;
	if (prototype.view === 'seat') prototype.view = 'outside';
}

export function openSeat(id: string) {
	prototype.part = 'seats';
	prototype.seat = id;
	prototype.arrival = null;
}

export function currentSeat() {
	return vehicle().seats.find((item) => item.id === prototype.seat);
}

function targetIn(field: Field, own: Values, base: Values): FieldTarget {
	const { key, label, spawn } = field;
	const changed = own[key] !== undefined;
	const write = (value?: Value) =>
		edit(label, () => {
			if (value === undefined || value === base[key]) Vue.delete(own, key);
			else Vue.set(own, key, value);
			if (spawn) needsSpawn(label);
		});
	return {
		value: changed ? own[key] : base[key],
		original: base[key],
		set: write,
		reset: changed ? () => write() : undefined
	};
}

export interface Row {
	id: string;
	part: Part;
	seat?: string;
	// Where the row is, for the search and the list of changes.
	where: string;
	field: Field;
	target: FieldTarget;
}

function get(key: string) {
	const own = vehicle().values[key];
	return own !== undefined ? own : sourceOf().values[key];
}

export function num(key: string) {
	return Number(get(key)) || 0;
}

export function vehicleRows(part?: Part): Row[] {
	const source = sourceOf();
	return fields
		.filter((field) => (!part || field.part === part) && source.values[field.key] !== undefined)
		.filter((field) => !field.moves || field.moves.includes(source.move))
		.map((field) => ({
			id: field.key,
			part: field.part,
			where: partNames[field.part],
			field,
			target: targetIn(field, vehicle().values, source.values)
		}));
}

export function seatRows(seat: Seat): Row[] {
	const read = (key: string) => (seat.values[key] !== undefined ? seat.values[key] : seat.base[key]);
	return seatFields
		.filter((field) => !field.shown || field.shown(read))
		.map((field) => ({
			id: seat.id + '/' + field.key,
			part: 'seats' as Part,
			seat: seat.id,
			where: seat.name,
			field,
			target: targetIn(field, seat.values, seat.base)
		}));
}

export function gunOf(mounted: MountedGun) {
	return guns.find((item) => item.id === mounted.gun)!;
}

export function gunValue(mounted: MountedGun, key: string) {
	return mounted.values[key] !== undefined ? mounted.values[key] : gunOf(mounted).values[key];
}

export function gunRows(seat: Seat, mounted: MountedGun): Row[] {
	const { name, values } = gunOf(mounted);
	return gunFields
		.filter((field) => values[field.key] !== undefined)
		.map((field) => ({
			id: seat.id + '/' + mounted.id + '/' + field.key,
			part: 'seats' as Part,
			seat: seat.id,
			where: seat.name + ', ' + name,
			field,
			target: targetIn(field, mounted.values, values)
		}));
}

export function allRows(): Row[] {
	return vehicle().seats.reduce(
		(rows, seat) => rows.concat(seatRows(seat), ...seat.guns.map((mounted) => gunRows(seat, mounted))),
		vehicleRows()
	);
}

export function searchRows(text: string) {
	const words = text.toLowerCase().split(/\s+/).filter(Boolean);
	return allRows().filter(({ field, where }) => {
		const haystack = (field.label + ' ' + field.native + ' ' + where).toLowerCase();
		return words.every((word) => haystack.includes(word));
	});
}

export function openRow(row: Row) {
	if (row.seat) openSeat(row.seat);
	else openPart(row.part);
}

export function changedRows() {
	return allRows().filter((row) => row.target.reset);
}

export function setValues(label: string, values: Values) {
	const base = sourceOf().values;
	edit(label, () => {
		for (const [key, value] of Object.entries(values)) {
			if (base[key] === undefined) continue;
			if (value === base[key]) Vue.delete(vehicle().values, key);
			else Vue.set(vehicle().values, key, value);
		}
		needsSpawn(label);
	});
}

// The game allows a fixed number of parts in one vehicle.

// A fixed gun has no handling.
export function shownParts() {
	const parts = Object.keys(partNames) as Part[];
	return parts.filter((part) => part !== 'handling' || sourceOf().move !== 'fixed');
}

export function partCount(own = vehicle()) {
	const added = (count: number, before: number) => Math.max(0, count - before);
	const source = sourceOf(own);
	const seats = own.seats.filter((seat) => !seat.prepared);
	const armed = (seats: Seat[]) => seats.reduce((sum, seat) => sum + seat.guns.length, 0);
	return (
		source.parts +
		added(seats.length, source.seats.length) * partCosts.seat +
		added(armed(seats), armed(source.seats)) * partCosts.gun +
		added(own.axles.length, source.axles.length) * partCosts.wheels
	);
}

// Why one more does not fit, or nothing.
export function noRoom(kind: keyof typeof partCosts, count = 1) {
	const parts = partCount();
	const cost = partCosts[kind] * count;
	if (parts + cost <= partLimit) return '';
	return 'No room. It has ' + parts + ' of ' + partLimit + ' parts and this needs ' + cost + '.';
}

export function noRoomForSeat(seat: Seat) {
	if (seat.prepared) return '';
	return noRoom('seat', 1 + (seat.guns.length * partCosts.gun) / partCosts.seat);
}

// Seats

export function movePlace(label: string, place: Place, change: Partial<Place>) {
	edit(label, () => {
		Object.assign(place, change);
		needsSpawn(label);
	});
}

// The camera and the guns keep their distance from the soldier.
function shift(seat: Seat, change: Partial<Place>) {
	const from = { ...seat.place };
	Object.assign(seat.place, change);
	for (const place of [seat.eye, ...seat.guns.map((item) => item.place)]) {
		for (const axis of ['side', 'up', 'forward'] as const) {
			place[axis] = Math.round((place[axis] + seat.place[axis] - from[axis]) * 1000) / 1000;
		}
	}
	Vue.delete(seat, 'unchecked');
}

export function moveSeat(seat: Seat, change: Partial<Place>) {
	edit('Move ' + seat.name, () => {
		shift(seat, change);
		needsSpawn('Seats');
	});
}

export function setPose(seat: Seat, pose: string) {
	edit('Pose of ' + seat.name, () => {
		seat.pose = pose;
		needsSpawn('Seats');
	});
}

export function renameSeat(seat: Seat, name: string) {
	if (name.trim()) edit('Name of the seat', () => (seat.name = name.trim()));
}

// Goes on to the next seat that needs a look.
export function confirmSeat(seat: Seat) {
	edit(seat.name + ' fits', () => Vue.delete(seat, 'unchecked'));
	const next = vehicle().seats.find((item) => item.unchecked);
	if (next) openSeat(next.id);
}

function freeId(wanted: string, taken: string[]) {
	let id = wanted;
	for (let i = 2; taken.includes(id); i++) id = wanted + i;
	return id;
}

// Behind the seat that it is a copy of, or else behind the last one, where the author sees it and can drag it.
export function addSeat(from: Seat) {
	const own = vehicle();
	const seat = copy(from);
	const isCopy = own.seats.some((item) => item.id === from.id);
	if (isCopy) Vue.delete(seat, 'prepared');
	const near = isCopy ? from.place : own.seats[own.seats.length - 1]?.place || from.place;
	seat.id = freeId(
		from.id,
		own.seats.map((item) => item.id)
	);
	const name = from.name.replace(/ \d+$/, '');
	const isTaken = (wanted: string) => own.seats.some((item) => item.name === wanted);
	seat.name = name;
	for (let i = 2; isTaken(seat.name); i++) seat.name = name + ' ' + i;
	const place = { ...near, forward: near.forward - 0.9 };
	edit('Add ' + seat.name, () => {
		own.seats.push(seat);
		if (!seat.prepared) shift(seat, place);
		needsSpawn('Seats');
	});
	openSeat(seat.id);
}

export function emptySeat(): Seat {
	return {
		id: 'passenger',
		name: 'Passenger',
		pose: 'humveePassenger',
		place: { side: 0, up: 1, forward: 0 },
		eye: { side: 0, up: 1.75, forward: 0.1 },
		guns: [],
		values: {},
		base: {
			left: 120,
			right: 120,
			up: 60,
			down: 30,
			view: 55,
			sight: 'simple',
			behind: false,
			distance: 9,
			protected: false,
			ownWeapon: true,
			reach: 3
		}
	};
}

export function removeSeat(seat: Seat) {
	const own = vehicle();
	prototype.seat = '';
	edit('Remove ' + seat.name, () => {
		own.seats = own.seats.filter((item) => item.id !== seat.id);
		needsSpawn('Seats');
	});
}

export function shiftSeat(seat: Seat, by: number) {
	const { seats } = vehicle();
	const from = seats.indexOf(seat);
	edit('Order of the seats', () => {
		seats.splice(from, 1);
		seats.splice(from + by, 0, seat);
		needsSpawn('Seats');
	});
}

export function addGun(seat: Seat, gun: string) {
	const place = { side: seat.eye.side, up: seat.eye.up - 0.25, forward: seat.eye.forward + 0.7 };
	const id = freeId(
		gun,
		seat.guns.map((item) => item.id)
	);
	edit('Add ' + guns.find((item) => item.id === gun)!.name, () => {
		seat.guns.push({ id, gun, place, values: {} });
		if (seat.pose === 'humveePassenger') seat.pose = 'growlerGunner';
		needsSpawn('Guns');
	});
}

export function replaceGun(mounted: MountedGun, gun: string) {
	edit('Gun', () => {
		mounted.gun = gun;
		mounted.values = {};
		needsSpawn('Guns');
	});
}

// The visible gun belongs to the body, so another gun fires but is not seen yet.
export function gunNote(seat: Seat, mounted: MountedGun) {
	if (vehicle().models.body) return 'Your model shows this gun with its turret and barrel.';
	const before = sourceOf().seats.find((item) => item.id === seat.id);
	if (before?.guns.some((item) => item.id === mounted.id && item.gun === mounted.gun)) return '';
	return before?.guns.length
		? 'It fires, but the vehicle keeps the look of the old gun. Showing the new one comes later.'
		: 'It fires, but the game does not show this gun on the vehicle yet. That comes later.';
}

export function removeGun(seat: Seat, mounted: MountedGun) {
	edit('Remove ' + gunOf(mounted).name, () => {
		seat.guns = seat.guns.filter((item) => item.id !== mounted.id);
		needsSpawn('Guns');
	});
}

// Wheels

export function addAxle() {
	const { axles } = vehicle();
	const last = axles[axles.length - 1];
	const id = freeId(
		'extra',
		axles.map((item) => item.id)
	);
	edit('Add a pair of wheels', () => {
		axles.push({ ...last, id, name: 'Extra', forward: last.forward - 0.95 });
		needsSpawn('Wheels');
	});
}

export function removeAxle(axle: Axle) {
	const own = vehicle();
	edit('Remove a pair of wheels', () => {
		own.axles = own.axles.filter((item) => item.id !== axle.id);
		needsSpawn('Wheels');
	});
}

export function setAxle(axle: Axle, change: Partial<Axle>) {
	edit(axle.name + ' wheels', () => {
		Object.assign(axle, change);
		needsSpawn('Wheels');
	});
}

// The pairs of the set take the length of this vehicle.
function takeWheels(set: (typeof wheelSets)[0]) {
	const own = vehicle();
	const places = (axles: Axle[]) => axles.map((axle) => axle.forward);
	const [front, rear] = [Math.max(...places(own.axles)), Math.min(...places(own.axles))];
	const [first, last] = [Math.max(...places(set.axles)), Math.min(...places(set.axles))];
	const { width } = own.axles[0];
	edit('Wheels of the ' + set.from, () => {
		own.axles = set.axles.map((axle) => ({
			...axle,
			width,
			forward: Math.round((rear + ((axle.forward - last) / (first - last)) * (front - rear)) * 100) / 100
		}));
		Vue.set(own.models, 'wheels', set.id);
		needsSpawn('Wheels');
	});
}

// Models

export function blenderModels(own = vehicle()): BlenderModel[] {
	return own.files.flatMap((file) => file.models.map((item) => ({ ...item, file: file.name })));
}

export function allModels(own = vehicle()): BlenderModel[] {
	return blenderModels(own).concat(wheelSets.map((item) => ({ ...item, job: 'wheels' as Job })));
}

export function modelOf(job: Job, own = vehicle()) {
	return allModels(own).find((item) => item.id === own.models[job]);
}

export function setModel(job: Job, id: string) {
	const own = vehicle();
	edit('Model', () => {
		if (id) Vue.set(own.models, job, id);
		else Vue.delete(own.models, job);
		if (job === 'body') own.seats.forEach((seat) => Vue.set(seat, 'unchecked', true));
		needsSpawn('Model');
	});
}

export function unusedModels() {
	const used = Object.values(vehicle().models);
	return blenderModels().filter((item) => !used.includes(item.id));
}

export function toggleDetail(name: string) {
	const own = vehicle();
	edit(name, () => {
		own.hidden = own.hidden.includes(name) ? own.hidden.filter((item) => item !== name) : own.hidden.concat(name);
		needsSpawn('Model');
	});
}

// Places what has a known use. A resend updates its items and never replaces a choice.
export function receive(file: BlenderFile) {
	const own = vehicle();
	const known = blenderModels().map((item) => item.id);
	const added = file.models.filter((item) => !known.includes(item.id));
	const placed: string[] = [];

	edit('Receive ' + file.name, () => {
		const again = own.files.some((item) => item.name === file.name);
		own.files = own.files.filter((item) => item.name !== file.name).concat(copy(file));
		const { jobs } = sourceOf();
		for (const model of added) {
			const sameName = model.name.toLowerCase() === own.name.toLowerCase() ? 'body' : undefined;
			const job = model.job || sameName;
			if (!job || !jobs.includes(job) || own.models[job]) continue;
			Vue.set(own.models, job, model.id);
			placed.push(model.name);
		}
		if (placed.length && !again) {
			if (file.axles && own.axles.length) {
				own.axles = copy(file.axles);
				placed.push(file.axles.length + ' pairs of wheels');
			}
			for (const seat of own.seats) {
				const place = file.seats?.[seat.id];
				if (place) shift(seat, place);
				else if (own.models.body) Vue.set(seat, 'unchecked', true);
			}
		}
		needsSpawn('Model');
		prototype.arrival = { file: file.name, again, placed, added: added.map((item) => item.id) };
	});
}

// Damage

function currentArmor() {
	return get('armor') as Armor;
}

// Only heavy vehicles take more from the side and the back.
export function hasSides() {
	return sourceOf().values.side !== undefined;
}

export function sideFactor(side: Side) {
	return side === 'front' || !hasSides() ? 1 : num(side);
}

function hitDamage(round: Round, side: Side) {
	const [hit, blast] = round.damage[currentArmor()];
	return hit * sideFactor(side) + blast;
}

export function hits(round: Round, side: Side, until: 'burns' | 'wreck' = 'burns') {
	const damage = hitDamage(round, side);
	if (!damage) return Infinity;
	const lost = num('health') - (until === 'burns' ? Math.min(num('health'), num('burnsAt')) : 0);
	return Math.max(1, Math.ceil(lost / damage - 0.0001));
}

const round10 = (value: number) => Math.max(10, Math.round(value / 10) * 10);

// More hits in front mean more health. From the side and the back only that side changes, but an explosion does not
// know a side.
export function setHits(round: Round, side: Side, wanted: number) {
	if (wanted < 1) return;
	const health = num('health');
	const lost = health - num('burnsAt');
	const [hit, blast] = round.damage[currentArmor()];
	if (side === 'front' || !hit) {
		const next = round10(((wanted - 0.5) * hitDamage(round, 'front') * health) / Math.max(1, lost));
		setValues('Health', { health: next, burnsAt: round10((next * (health - lost)) / health) });
		return;
	}
	const factor = (lost / (wanted - 0.5) - blast) / hit;
	setValues('Damage from the ' + side, { [side]: Math.max(0.05, Math.round(factor * 20) / 20) });
}

export function isHitChanged(round: Round, side: Side) {
	return hits(round, side) !== stockHits(round, side);
}

function stockHits(round: Round, side: Side) {
	const { health, burnsAt, armor, ...rest } = sourceOf().values;
	const [hit, blast] = round.damage[armor as Armor];
	const damage = hit * (side === 'front' ? 1 : Number(rest[side] ?? 1)) + blast;
	return damage ? Math.max(1, Math.ceil((Number(health) - Number(burnsAt)) / damage - 0.0001)) : Infinity;
}

export interface HitStep {
	left: number;
	state: 'fine' | 'burns' | 'wreck';
}

// The health after each hit of the chosen weapon, until the vehicle is a wreck.
export function hitSteps(): HitStep[] {
	const round = rounds.find((item) => item.id === prototype.hit.round)!;
	const damage = hitDamage(round, prototype.hit.side);
	const steps: HitStep[] = [{ left: num('health'), state: 'fine' }];
	while (damage && steps.length < 60 && steps[steps.length - 1].left > 0) {
		const left = Math.max(0, Math.round(steps[steps.length - 1].left - damage));
		steps.push({ left, state: !left ? 'wreck' : left <= num('burnsAt') ? 'burns' : 'fine' });
	}
	return steps;
}

// Handling

function driveSettings() {
	const values: Record<string, number> = {};
	for (const { key, part } of fields) if (part === 'handling') values[key] = num(key);
	return values;
}

export function runTestDrive() {
	const settings = driveSettings();
	prototype.drive = testDrive(sourceOf().move, settings, vehicle().axles, sourceOf().measured.braking);
	prototype.drivenWith = JSON.stringify([settings, vehicle().axles]);
}

export function originalDrive() {
	const source = sourceOf();
	return testDrive(source.move, source.values as Record<string, number>, source.axles, source.measured.braking);
}

export function isMeasured() {
	return !!prototype.drive && prototype.drivenWith === JSON.stringify([driveSettings(), vehicle().axles]);
}

// What stands beside a wish: nothing while it is true, the measured number where it differs. Brakes have no wish in
// metres, so they always show what was measured.
export function measuredText(row: Row) {
	const key = row.field.measured;
	if (!key) return '';
	const changed = structureChanges().some((item) => item.part === 'handling') || !!vehicle().models.body;
	if (!isMeasured()) {
		if (row.target.reset) return 'Not measured yet';
		return key === 'braking' && !changed ? 'Stops from 50 km/h within ' + sourceOf().measured.braking + ' m' : '';
	}
	const real = prototype.drive!.measured[key];
	if (key === 'braking') return 'Stops from 50 km/h within ' + real + ' m';
	const wish = Number(row.target.value);
	return Math.abs(real - wish) > Math.max(0.15, wish * 0.03) ? 'Measured ' + real + ' ' + row.field.unit : '';
}

function round1(value: number) {
	return Math.round(value * 10) / 10;
}

function handlingNotes(): Note[] {
	const notes: Note[] = [];
	const { axles } = vehicle();
	if (sourceOf().move === 'wheels') {
		if (!axles.some((axle) => axle.drives))
			notes.push({ text: 'No wheel drives, so it cannot move. Turn on Drives for a pair of wheels.' });
		if (!axles.some((axle) => axle.steers))
			notes.push({ text: 'No wheel steers, so it only goes straight. Turn on Steers for a pair of wheels.' });
	}
	const { axles: before, move } = sourceOf();
	if (move === 'wheels' && axles.length > before.length && modelOf('wheels')?.file === undefined) {
		notes.push({
			text: 'The game cannot show the extra wheels yet. Send your own wheels from Blender to see them.'
		});
	}
	if (!isMeasured()) return notes;
	const { limit, measured } = prototype.drive!;
	if (limit === 'grip') {
		const grip = Math.min(300, Math.ceil(prototype.drive!.gripNeeded / 5) * 5);
		notes.push({
			key: 'grip',
			text: 'The wheels slip, so it needs ' + measured.toFifty + ' s to 50 km/h.',
			fix: { label: 'Set the grip to ' + grip + ' %', apply: () => setValues('Grip', { grip }) }
		});
	}
	if (limit === 'engine') {
		const toFifty = Math.max(0.5, round1(num('toFifty') * 0.6));
		notes.push({
			key: 'toFifty',
			text: 'The engine is too weak for ' + num('topSpeed') + ' km/h. It reached ' + measured.topSpeed + ' km/h.',
			fix: {
				label: 'Set the time to 50 km/h to ' + toFifty + ' s',
				apply: () => setValues('Engine', { toFifty })
			}
		});
	}
	return notes;
}

function modelNotes(): Note[] {
	const { models } = vehicle();
	const notes: Note[] = [];
	if (!models.body) return notes;
	if (sourceOf().move === 'helicopter' && !models.rotor) {
		const apply = () =>
			edit('No rotors', () => {
				Vue.set(models, 'rotor', 'none');
				Vue.set(models, 'tailRotor', 'none');
			});
		notes.push({
			text: 'The rotors are still those of the ' + sourceOf().name + '.',
			fix: { label: 'No rotors', apply }
		});
	}
	if (models.moving) {
		notes.push({ text: modelOf('moving')!.name + ' does not move yet. Opening it with a key comes later.' });
	}
	if (!models.wreck) {
		notes.push({ text: 'The wreck is this body, burnt. Send one from Blender when it should look broken.' });
	}
	return notes;
}

export function notesFor(part: Part): Note[] {
	const own = vehicle();
	if (part === 'handling') return handlingNotes();
	if (part === 'model') return modelNotes();
	if (part === 'damage' && num('burnsAt') >= num('health')) {
		const { health, burnsAt } = sourceOf().values;
		const lower = Math.round((num('health') * Number(burnsAt)) / Number(health));
		return [
			{
				key: 'burnsAt',
				text: 'It burns from the start, because it burns below ' + num('burnsAt') + ' health.',
				fix: { label: 'Let it burn below ' + lower, apply: () => setValues('Burns below', { burnsAt: lower }) }
			}
		];
	}
	if (part === 'seats') {
		if (!own.seats.length) return [{ text: 'Nobody can sit in this vehicle. Add a seat.' }];
		if (own.seats.some((seat) => seat.unchecked)) {
			return [{ text: 'The body is new. Look at each marked seat: does the soldier still fit?' }];
		}
	}
	if (part === 'spawning' && !own.stock && !places().length) {
		return [{ text: 'Nobody gets this vehicle yet. Pick a place where it stands.' }];
	}
	return [];
}

export const fitQuestion =
	'The body is new. Does the soldier still fit? Click Fits, or drag the number in the picture into place.';

// What to do in this part, in one line. The other notes about the model only inform.
export function attention(part: Part) {
	if (part !== 'model') return notesFor(part)[0]?.text || '';
	const names = unusedModels().map((item) => item.name);
	return names.length ? 'Choose a use for ' + names.join(', ') + '.' : '';
}

// Opens the place where the author can settle it.
export function openAttention(part: Part) {
	const seat = part === 'seats' && vehicle().seats.find((item) => item.unchecked);
	if (seat) openSeat(seat.id);
	else openPart(part);
}

// Upgrades, sounds and places in the level

export function toggleUpgrade(item: Upgrade) {
	edit(item.name, () => (item.allowed = !item.allowed));
}

export function takeUpgrade(item: Upgrade) {
	const { upgrades } = vehicle();
	if (upgrades.some((other) => other.name === item.name)) return;
	edit('Add ' + item.name, () => upgrades.push(copy(item)));
}

export function setSound(use: SoundUse, from: string) {
	edit('Sound', () => {
		if (from === sourceOf().sounds[use]) Vue.delete(vehicle().sounds, use);
		else Vue.set(vehicle().sounds, use, from);
	});
}

// Some places belong to several maps. A change reaches all of them until the place is only for this one.
export function setOnlyHere(id: string, onlyHere: boolean) {
	edit('Only on this map', () => Vue.set(prototype.places.find((item) => item.id === id)!, 'onlyHere', onlyHere));
}

export function useAt(id: string, vehicleId: string) {
	edit('Place in the level', () => (prototype.places.find((item) => item.id === id)!.vehicle = vehicleId));
}

export function addPlace() {
	const count = prototype.places.filter((item) => item.id.startsWith('own')).length + 1;
	edit('Add a place', () =>
		prototype.places.push({
			id: 'own' + count,
			name: 'At the camera' + (count > 1 ? ' ' + count : ''),
			team: 'Any',
			vehicle: vehicle().id,
			stock: ''
		})
	);
}

export function setDisplayName(name: string) {
	if (name.trim()) edit('Name on the map', () => (vehicle().displayName = name.trim()));
}

// Take from: the same list for a gun, a seat, wheels, handling, damage, an upgrade or a sound of another vehicle.

export interface Offer {
	id: string;
	name: string;
	from: string;
	summary: string;
	// Why it cannot be taken.
	blocked?: string;
	take: () => void;
}

function handlingOf(source: Pick<Source, 'values'>): Values {
	const values: Values = {};
	for (const { part, key } of fields) {
		if (part === 'handling' && source.values[key] !== undefined) values[key] = source.values[key];
	}
	return values;
}

export function offers(kind: Taking, use?: MountedGun): Offer[] {
	const own = vehicle();
	const { move } = sourceOf();
	switch (kind) {
		case 'handling':
			return [...sources, ...otherHandling]
				.filter((item) => item.move === move)
				.map((item) => ({
					id: item.id,
					name: item.name,
					from: item.template,
					summary: item.values.topSpeed + ' km/h, ' + item.values.weight + ' kg',
					take: () => setValues('Handling of the ' + item.name, handlingOf(item))
				}));
		case 'damage':
			return sources.map((item) => ({
				id: item.id,
				name: item.name,
				from: item.template,
				summary: item.values.health + ' health, burns below ' + item.values.burnsAt,
				take: () => {
					const {
						health,
						burnsAt,
						armor,
						side = 1,
						back = 1,
						burnRate,
						repairAfter,
						repairRate
					} = item.values;
					const values = { health, burnsAt, armor, side, back, burnRate, repairAfter, repairRate };
					setValues('Damage of the ' + item.name, values);
				}
			}));
		case 'gun':
			return guns.map((item) => ({
				id: item.id,
				name: item.name,
				from: item.from,
				summary: item.summary,
				blocked: use ? '' : noRoom('gun'),
				take: () => (use ? replaceGun(use, item.id) : addGun(currentSeat()!, item.id))
			}));
		case 'seat': {
			const empty = emptySeat();
			const seats = sources.flatMap((item) =>
				item.seats.map((seat) => ({
					id: item.id + '/' + seat.id,
					name: seat.name,
					from: item.name,
					summary: seat.guns.map((mounted) => gunOf(mounted).name).join(', ') || 'No gun',
					blocked: noRoomForSeat(seat),
					take: () => addSeat(seat)
				}))
			);
			const plain = {
				id: 'empty',
				name: 'Passenger',
				from: '',
				summary: 'No gun. The soldier shoots the carried weapon.'
			};
			const prepared = (sourceOf().preparedSeats || [])
				.filter((seat) => !own.seats.some((item) => item.id === seat.id))
				.map((seat) => ({
					id: 'prepared/' + seat.id,
					name: seat.name,
					from: sourceOf().name,
					summary: 'Prepared in the game and not used. Already in its place.',
					take: () => addSeat(seat)
				}));
			return [...prepared, { ...plain, blocked: noRoomForSeat(empty), take: () => addSeat(empty) }, ...seats];
		}
		case 'upgrade':
			return sources.flatMap((item) =>
				item.upgrades
					.filter((upgrade) => !own.upgrades.some((other) => other.name === upgrade.name))
					.map((upgrade) => ({
						id: item.id + '/' + upgrade.id,
						name: upgrade.name,
						from: item.name,
						summary: upgrade.summary,
						take: () => takeUpgrade(upgrade)
					}))
			);
		case 'sound':
			return sources.map((item) => ({
				id: item.id,
				name: 'Sounds like the ' + item.name,
				from: item.template,
				summary: 'Engine and explosion',
				take: () =>
					edit('Sounds of the ' + item.name, () => {
						Vue.set(own.sounds, 'engine', item.name);
						Vue.set(own.sounds, 'explosion', item.name);
					})
			}));
		case 'wheels':
			return wheelSets.map((item) => ({
				id: item.id,
				name: item.axles.length * 2 + ' wheels',
				from: item.from,
				summary: item.summary,
				blocked: noRoom('wheels', item.axles.length - own.axles.length),
				take: () => takeWheels(item)
			}));
	}
}

// What the parts list and the first page say

export function plural(count: number, word: string) {
	return count + ' ' + word + (count === 1 ? '' : 's');
}

export function describe() {
	const own = vehicle();
	const { move } = sourceOf();
	const how =
		move === 'wheels' && own.axles.length !== 2 ? 'Drives on ' + own.axles.length * 2 + ' wheels' : moveNames[move];
	const armed = own.seats.filter((seat) => seat.guns.some((item) => item.gun !== 'horn'));
	const names = armed.map((seat) => gunOf(seat.guns.find((item) => item.gun !== 'horn')!).name);
	const shoots = names.length ? ', shoots with ' + names.join(' and ') : ', has no guns';
	const count = hits(rounds[0], 'front');
	const speed = move === 'fixed' ? '' : ' at up to ' + num('topSpeed') + ' km/h';
	const ends = num('burnsAt') > 0 ? 'Burns' : 'Is a wreck';
	const seats = plural(own.seats.length, 'seat');
	const where = hasSides() ? ' of an RPG in front.' : ' of an RPG.';
	return how + speed + '. Has ' + seats + shoots + '. ' + ends + ' after ' + plural(count, 'hit') + where;
}

export function rowSummary(part: Part): string {
	const own = vehicle();
	switch (part) {
		case 'model':
			return modelOf('body')?.name || sourceOf().name;
		case 'handling':
			return num('topSpeed') + ' km/h';
		case 'seats':
			return String(own.seats.length);
		case 'damage':
			return num('health') + ' health';
		case 'upgrades':
			return own.upgrades.length ? own.upgrades.filter((item) => item.allowed).length + ' allowed' : 'None';
		case 'sounds':
			return Object.keys(own.sounds).length ? own.sounds.engine || 'Changed' : 'From source';
		case 'spawning': {
			const count = places().length;
			return count ? plural(count, 'place') : 'Nowhere yet';
		}
		default:
			return '';
	}
}

export function seatSummary(seat: Seat) {
	const guns = seat.guns.map((item) => gunOf(item).name).join(', ');
	return guns || (seat.values.ownWeapon ?? seat.base.ownWeapon ? 'Own weapon' : 'No gun');
}

// The changes that are not one value, for the marks and the list of changes.
export function structureChanges(): { part: Part; text: string }[] {
	const own = vehicle();
	const source = sourceOf();
	const changes: { part: Part; text: string }[] = [];
	const add = (part: Part, text: string) => changes.push({ part, text });
	for (const [job, id] of Object.entries(own.models)) {
		add('model', jobNames[job as Job] + ': ' + (allModels().find((item) => item.id === id)?.name || 'None'));
	}
	for (const name of own.hidden) add('model', name + ' hidden');
	if (own.axles.length !== source.axles.length) add('handling', own.axles.length * 2 + ' wheels');
	else if (JSON.stringify(own.axles) !== JSON.stringify(source.axles)) add('handling', 'Wheels moved');
	for (const seat of own.seats) {
		const before = source.seats.find((item) => item.id === seat.id);
		if (!before) add('seats', seat.name + ' added');
		else if (
			JSON.stringify([before.place, before.pose, before.guns.map((item) => item.gun)]) !==
			JSON.stringify([seat.place, seat.pose, seat.guns.map((item) => item.gun)])
		)
			add('seats', seat.name + ' changed');
	}
	for (const seat of source.seats) {
		if (!own.seats.some((item) => item.id === seat.id)) add('seats', seat.name + ' removed');
	}
	const allowed = (items: Upgrade[]) => JSON.stringify(items.map((item) => [item.name, item.allowed]));
	if (allowed(own.upgrades) !== allowed(source.upgrades)) add('upgrades', 'Upgrades');
	if (Object.keys(own.sounds).length) add('sounds', 'Sounds');
	return changes;
}

export function partChanged(part: Part) {
	return changedRows().some((row) => row.part === part) || structureChanges().some((item) => item.part === part);
}

export function startPlay() {
	prototype.putBack = [];
	prototype.spawned++;
	prototype.keepsDriving = false;
	prototype.play = 'game';
}

export function resumePlay() {
	prototype.putBack = [];
	prototype.play = 'game';
}
