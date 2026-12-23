import Vue from 'vue';
import { attachmentModels, fields, mount, newAmmo, sources, stockAmmo } from './data';
import type {
	Ammo,
	AmmoKind,
	Attachment,
	BlenderFile,
	Clip,
	Field,
	ModelAsset,
	ModelUse,
	Motion,
	Part,
	Perspective,
	Place,
	Slot,
	Source,
	Value,
	Values
} from './data';

export interface OwnMotion extends Motion {
	contact?: number;
}

export interface Weapon {
	name: string;
	source: Source;
	values: Values;
	// The base ammunition, and this weapon's own changes to each round it can load.
	ammo: string;
	ammoValues: Record<string, Values>;
	// Model ids. The projectile model belongs to the round it is set for.
	models: Partial<Record<ModelUse, string>>;
	projectiles: Record<string, string>;
	// Clip ids by action.
	motions: Record<Perspective, Record<string, string>>;
	attachments: Attachment[];
	allowed: string[];
}

// The latest send from Blender, and what Undo goes back to.
export interface Arrival {
	file: string;
	again: boolean;
	placed: string[];
	// Ids of the items this send added.
	added: string[];
	before: string;
}

export const prototype = Vue.observable({
	creating: false,
	weapon: null as Weapon | null,
	part: 'weapon' as Part,
	view: 'orbit' as 'orbit' | 'first' | 'aim' | 'third',
	// The attachment open in Details, and the one being created.
	attachment: '',
	newAttachment: null as { name: string; slot: Slot; model: string } | null,
	// Attachment ids equipped for preview only.
	loadout: [] as string[],
	projectAmmo: [] as Ammo[],
	motion: 'Fire',
	loaded: 5,
	received: [] as BlenderFile[],
	arrival: null as Arrival | null,
	play: '' as '' | 'game' | 'edit',
	equipRevision: 0,
	// Labels of the changes that wait for the next equip.
	waiting: [] as string[]
});

export function weapon() {
	return prototype.weapon!;
}

export function createWeapon(name: string, source: Source) {
	prototype.weapon = {
		name,
		source,
		values: {},
		ammo: source.ammo,
		ammoValues: {},
		models: {},
		projectiles: {},
		motions: { first: {}, third: {} },
		attachments: JSON.parse(JSON.stringify(source.attachments)),
		allowed: source.attachments.map((item) => item.id)
	};
	prototype.creating = false;
	prototype.part = 'weapon';
	prototype.view = 'orbit';
	prototype.loadout = [];
	prototype.attachment = '';
	prototype.newAttachment = null;
	prototype.projectAmmo = [];
	prototype.received = [];
	prototype.arrival = null;
	prototype.loaded = source.values.capacity as number;
	prototype.waiting = [];
	prototype.equipRevision++;
}

export function allAmmo() {
	return prototype.projectAmmo.concat(stockAmmo);
}

export function ammoById(id: string) {
	return allAmmo().find((item) => item.id === id)!;
}

export function equipped(): Attachment[] {
	return weapon().attachments.filter((item) => prototype.loadout.includes(item.id));
}

// The attachment that decides a field in the previewed loadout.
export function modifierOf(field: Field): Attachment | undefined {
	return field.ammo ? undefined : equipped().find((item) => item.values && item.values[field.key] !== undefined);
}

export function ammoModifier() {
	return equipped().find((item) => item.ammo);
}

export function currentAmmo() {
	return ammoById(ammoModifier()?.ammo || weapon().ammo);
}

export function fieldOf(key: string) {
	return fields.find((field) => field.key === key)!;
}

export function inherited(field: Field): Value {
	return field.ammo ? currentAmmo().values[field.key] : weapon().source.values[field.key];
}

function ownValues(field: Field) {
	return field.ammo ? weapon().ammoValues[currentAmmo().id] || {} : weapon().values;
}

export function isOwn(field: Field) {
	return ownValues(field)[field.key] !== undefined;
}

export function baseValue(field: Field): Value {
	const own = ownValues(field)[field.key];
	return own !== undefined ? own : inherited(field);
}

export function get(key: string): Value {
	const field = fieldOf(key);
	const modifier = modifierOf(field);
	return modifier ? modifier.values![key] : baseValue(field);
}

export function num(key: string) {
	return Number(get(key)) || 0;
}

function changed(field: Field) {
	if (prototype.play && field.equip && !prototype.waiting.includes(field.label)) prototype.waiting.push(field.label);
	if (field.key === 'capacity') prototype.loaded = Math.min(prototype.loaded, num('capacity'));
}

export function set(field: Field, value: Value) {
	if (field.ammo) {
		const id = currentAmmo().id;
		if (!weapon().ammoValues[id]) Vue.set(weapon().ammoValues, id, {});
	}
	const own = ownValues(field);
	if (value === inherited(field)) Vue.delete(own, field.key);
	else Vue.set(own, field.key, value);
	changed(field);
}

export function reset(field: Field) {
	Vue.delete(ownValues(field), field.key);
	changed(field);
}

export function visibleFields(part: Part) {
	return fields.filter((field) => field.part === part && (!field.shown || field.shown(get)));
}

export function tunedFields() {
	return fields.filter((field) => field.tune && (!field.shown || field.shown(get)));
}

export function searchFields(text: string) {
	const words = text.toLowerCase().split(/\s+/).filter(Boolean);
	return fields.filter((field) => {
		const haystack = (field.label + ' ' + field.native + ' ' + field.part).toLowerCase();
		return words.every((word) => haystack.includes(word)) && (!field.shown || field.shown(get));
	});
}

export function assignAmmo(id: string) {
	weapon().ammo = id;
	const modifier = ammoModifier();
	if (modifier) toggleLoadout(modifier);
}

export function createAmmo(name: string, kind: AmmoKind) {
	const id = 'project:' + name;
	prototype.projectAmmo = prototype.projectAmmo
		.filter((item) => item.id !== id)
		.concat({ id, name, kind, usedBy: [weapon().name], values: { ...newAmmo[kind] } });
	assignAmmo(id);
}

export function toggleLoadout(item: Attachment) {
	if (prototype.loadout.includes(item.id)) {
		prototype.loadout = prototype.loadout.filter((id) => id !== item.id);
	} else {
		const sameSlot = weapon()
			.attachments.filter((other) => other.slot === item.slot)
			.map((other) => other.id);
		prototype.loadout = prototype.loadout.filter((id) => !sameSlot.includes(id)).concat(item.id);
	}
	if (prototype.play && !prototype.waiting.includes('Attachments')) prototype.waiting.push('Attachments');
	prototype.loaded = Math.min(prototype.loaded, num('capacity'));
}

// The held model a position is for: '' is the source's.
function heldId() {
	return modelIdFor('held');
}

export function placeOf(item: Attachment): Place {
	return item.places[heldId()] || item.places[''] || Object.values(item.places)[0];
}

// A new held model leaves the attachments that sit on it off until each has a position on that model.
export function needsPlacing(item: Attachment) {
	return !!item.model && !item.places[heldId()];
}

export function isAllowed(item: Attachment) {
	return weapon().allowed.includes(item.id) && !needsPlacing(item);
}

export function setPlace(item: Attachment, change: Partial<Place>) {
	Vue.set(item.places, heldId(), { ...placeOf(item), ...change });
}

export function toggleAllowed(item: Attachment) {
	const own = weapon();
	const allow = !isAllowed(item);
	if (needsPlacing(item)) setPlace(item, {});
	own.allowed = own.allowed.filter((id) => id !== item.id).concat(allow ? item.id : []);
}

export function attachmentModel(item: Attachment) {
	return attachmentAssets().find((asset) => asset.id === item.model);
}

export function attachmentAssets(): ModelAsset[] {
	return blenderModels().concat(attachmentModels);
}

// The previewed attachments that have a model, for the views that draw the weapon.
export function shownAttachments() {
	return equipped()
		.filter(attachmentModel)
		.map((item) => ({ id: item.id, kind: attachmentModel(item)!.kind, place: placeOf(item) }));
}

export function openAttachment(id: string) {
	const item = weapon().attachments.find((other) => other.id === id)!;
	prototype.part = 'attachments';
	prototype.attachment = id;
	prototype.newAttachment = null;
	if (!prototype.loadout.includes(id)) toggleLoadout(item);
}

export function openPart(part: Part) {
	prototype.part = part;
	prototype.attachment = '';
	prototype.newAttachment = null;
}

export function startAttachment(name = '', model = '') {
	openPart('attachments');
	prototype.newAttachment = { name, model, slot: 'Sight' };
}

// What a new attachment changes to begin with. The author edits it from there.
function firstChanges(slot: Slot): Pick<Attachment, 'values' | 'ammo'> {
	const own = (key: string) => Number(baseValue(fieldOf(key))) || 0;
	switch (slot) {
		case 'Sight':
			return { values: { worldZoom: 30 } };
		case 'Barrel':
			return { values: { spread: round(own('spread') * 0.8) } };
		case 'Grip':
			return { values: { recoilUp: round(own('recoilUp') * 0.8) } };
		case 'Magazine':
			return { values: { capacity: Math.ceil(own('capacity') * 1.5) } };
		default:
			return { ammo: allAmmo().find((item) => item.id !== weapon().ammo)!.id };
	}
}

export function createAttachment() {
	const { name, slot, model } = prototype.newAttachment!;
	const own = weapon();
	const id = 'project:' + name + ':' + own.attachments.length;
	const item: Attachment = { id, name, slot, places: {}, ...firstChanges(slot) };
	if (model) item.model = model;
	item.places[heldId()] = mount(slot, own.source.model);
	own.attachments.push(item);
	own.allowed.push(id);
	openAttachment(id);
}

export function removeAttachment(item: Attachment) {
	const own = weapon();
	if (prototype.loadout.includes(item.id)) toggleLoadout(item);
	own.attachments = own.attachments.filter((other) => other !== item);
	own.allowed = own.allowed.filter((id) => id !== item.id);
	openPart('attachments');
}

export function setChange(item: Attachment, key: string, value: Value | undefined) {
	if (!item.values) Vue.set(item, 'values', {});
	if (value === undefined) Vue.delete(item.values!, key);
	else Vue.set(item.values!, key, value);
	prototype.loaded = Math.min(prototype.loaded, num('capacity'));
}

export function describeAttachment(item: Attachment) {
	const changes = Object.keys(item.values || {}).map((key) => {
		const field = fieldOf(key);
		return field.label + ' ' + item.values![key] + (field.unit || '');
	});
	if (item.ammo) changes.unshift('Fires ' + ammoById(item.ammo).name);
	return changes.join(', ') || 'Changes nothing yet';
}

function attachmentsChanged() {
	const own = weapon();
	const original = own.source.attachments;
	return (
		own.attachments.some((item) => !isAllowed(item)) || JSON.stringify(own.attachments) !== JSON.stringify(original)
	);
}

// The aimed pose comes from the source weapon, so a sight has to sit where that weapon's sights do.
const sightCentre = 2.4;

export function aimHeight() {
	const sight = shownAttachments().some((item) => equipped().find(({ id }) => id === item.id)!.slot === 'Sight');
	return mount('Sight', weapon().source.model).up + (sight ? sightCentre : 1.5);
}

export function sightNotes(item: Attachment): Note[] {
	if (item.slot !== 'Sight' || !item.model || !baseValue(fieldOf('aim'))) return [];
	const { up, side } = placeOf(item);
	const wanted = mount('Sight', weapon().source.model).up;
	const parts: string[] = [];
	if (Math.abs(up - wanted) > 0.1)
		parts.push(round(Math.abs(up - wanted)) + ' cm too ' + (up > wanted ? 'high' : 'low'));
	if (Math.abs(side) > 0.1) parts.push(round(Math.abs(side)) + ' cm to the ' + (side > 0 ? 'right' : 'left'));
	if (!parts.length) return [];
	return [
		{
			text: item.name + ' sits ' + parts.join(' and ') + ' for the aimed pose.',
			fix: { label: 'Line it up', apply: () => setPlace(item, { up: wanted, side: 0 }) }
		}
	];
}

// Parts with something to fix, marked in the parts list.
export function needsAttention(part: Part) {
	if (part === 'attachments') return weapon().attachments.some((item) => isAllowed(item) && sightNotes(item).length);
	return timingNotes(part).length > 0;
}

export function modelAssets(): ModelAsset[] {
	const game = sources.map((source) => ({ id: 'game/' + source.id, name: source.name, kind: source.model }));
	return blenderModels().concat(game);
}

export function blenderModels(): ModelAsset[] {
	return prototype.received.flatMap((file) => file.models.map((item) => ({ ...item, file: file.name })));
}

export function blenderClips(): Clip[] {
	return prototype.received.flatMap((file) => file.clips.map((item) => ({ ...item, file: file.name })));
}

export function modelIdFor(use: ModelUse) {
	return (use === 'projectile' ? weapon().projectiles[currentAmmo().id] : weapon().models[use]) || '';
}

// Aiming and other players use the held model until they get their own.
export function modelFor(use: ModelUse): ModelAsset | undefined {
	const id = modelIdFor(use);
	if (id) return modelAssets().find((item) => item.id === id);
	if (use === 'projectile') return undefined;
	return use === 'held' ? { id: '', name: weapon().source.name, kind: weapon().source.model } : modelFor('held');
}

export function setModel(use: ModelUse, id: string) {
	const table = use === 'projectile' ? weapon().projectiles : weapon().models;
	const key = use === 'projectile' ? currentAmmo().id : use;
	if (id) Vue.set(table, key, id);
	else Vue.delete(table, key);
	if (use === 'held')
		prototype.loadout = equipped()
			.filter((item) => !needsPlacing(item))
			.map((item) => item.id);
}

function ownMotion(perspective: Perspective, action: string): OwnMotion | undefined {
	const clip = blenderClips().find((item) => item.id === weapon().motions[perspective][action]);
	return clip && { action, clip: clip.name, seconds: clip.seconds, contact: clip.contact };
}

export function motionOf(perspective: Perspective, action: string): OwnMotion {
	return ownMotion(perspective, action) || weapon().source.motions.find((item) => item.action === action)!;
}

export function setMotion(perspective: Perspective, action: string, id: string) {
	const motions = weapon().motions[perspective];
	if (id) Vue.set(motions, action, id);
	else Vue.delete(motions, action);
}

// Actions with a new motion in either perspective.
function replacedMotions() {
	const { first, third } = weapon().motions;
	return weapon()
		.source.motions.map((item) => item.action)
		.filter((action) => first[action] || third[action]);
}

export function unusedModels() {
	const used = Object.values(weapon().models)
		.concat(Object.values(weapon().projectiles))
		.concat(weapon().attachments.map((item) => item.model || ''));
	return blenderModels().filter((item) => !used.includes(item.id));
}

export function unusedClips() {
	const { first, third } = weapon().motions;
	const used = Object.values(first).concat(Object.values(third));
	return blenderClips().filter((item) => !used.includes(item.id));
}

function sameName(a: string, b: string) {
	return a.trim().toLowerCase() === b.trim().toLowerCase();
}

// Places the new items whose use is known. It never replaces a choice, and a resend only updates its items.
export function receive(file: BlenderFile) {
	const own = weapon();
	const before = JSON.stringify([prototype.received, own.models, own.projectiles, own.motions]);
	const known = blenderModels()
		.map((item) => item.id)
		.concat(blenderClips().map((item) => item.id));
	const again = prototype.received.some((item) => item.name === file.name);
	prototype.received = prototype.received.filter((item) => item.name !== file.name).concat(file);

	const placed: string[] = [];
	for (const model of file.models.filter((item) => !known.includes(item.id))) {
		const uses: ModelUse[] = [];
		if (sameName(model.name, own.name)) uses.push('held');
		if (sameName(model.name, currentAmmo().name)) uses.push('projectile');
		const use = uses.find((item) => !modelIdFor(item));
		if (!use) continue;
		setModel(use, model.id);
		placed.push(model.name);
	}
	for (const clip of file.clips.filter((item) => !known.includes(item.id))) {
		const motion = own.source.motions.find((item) =>
			sameName(item.action, clip.purpose || clip.name.replace(/[ _.-]*[13]p$/i, ''))
		);
		if (!motion || own.motions[clip.perspective][motion.action]) continue;
		setMotion(clip.perspective, motion.action, clip.id);
		placed.push(clip.name);
	}

	const added = [...file.models, ...file.clips].map((item) => item.id).filter((id) => !known.includes(id));
	prototype.arrival = { file: file.name, again, placed, added, before };
}

// "Fire (rifle.blend)" for a Blender item, the plain name for the game's.
export function assetLabel(item: { name: string; file?: string }) {
	return item.file ? item.name + ' (' + item.file + ')' : item.name;
}

export function undoReceive() {
	const own = weapon();
	[prototype.received, own.models, own.projectiles, own.motions] = JSON.parse(prototype.arrival!.before);
	prototype.arrival = null;
	for (const item of own.attachments) if (item.model && !attachmentModel(item)) Vue.delete(item, 'model');
}

// Seconds from the start of the action to its gameplay moment.
export function gameplayMoment(action: string) {
	if (action === 'Fire') return num('preDelay') + num('release');
	if (action === 'Reload') return num('reloadTime') * num('transfer');
	return null;
}

export function secondsPerShot() {
	return 60 / Math.max(1, num('rate')) + (get('mode') === 'pump' ? num('pump') : 0);
}

export function plural(count: number, word: string) {
	return count + ' ' + word + (count === 1 ? '' : 's');
}

// One sentence on what a trigger press does.
export function describePress() {
	const mode = get('mode');
	const ammo = currentAmmo();
	const shot = num('pellets') === 1 ? 'one ' + ammo.name : num('pellets') + ' projectiles of ' + ammo.name;
	const start = mode === 'hold' ? 'Hold, then let go to launch ' : 'One press launches ';
	const delay = num('release') ? ' after ' + num('release') + ' s' : '';
	const cost = mode === 'burst' ? ' per round, ' + num('burst') + ' rounds in a burst.' : ' and spends one round.';
	const end =
		mode === 'auto' ? ' Keeps firing while held.' : mode === 'pump' ? ' Then pumps for ' + num('pump') + ' s.' : '';
	return start + shot + delay + cost + end;
}

export function rowSummary(part: Part): string {
	const own = weapon();
	switch (part) {
		case 'model':
			return modelFor('held')!.name;
		case 'firing':
			return String(
				{ single: 'Single', pump: 'Pump', auto: 'Automatic', burst: 'Burst', hold: 'Hold' }[
					get('mode') as string
				]
			);
		case 'ammo':
			return (num('pellets') > 1 ? num('pellets') + ' × ' : '') + currentAmmo().name;
		case 'reload':
			return num('capacity') + (get('reloadKind') === 'rounds' ? ', one by one' : ', magazine');
		case 'aiming':
			return get('aim') ? num('worldZoom') + '°' : 'Off';
		case 'handling':
			return num('recoilUp') + '° recoil';
		case 'attachments':
			return own.attachments.length ? own.attachments.filter(isAllowed).length + ' allowed' : 'None';
		case 'motions': {
			const count = replacedMotions().length;
			return count ? count + ' replaced' : 'From source';
		}
		case 'sounds':
			return 'From source';
		default:
			return '';
	}
}

export function partChanged(part: Part) {
	const own = weapon();
	if (part === 'model') return Object.keys(own.models).length > 0;
	if (part === 'motions') return replacedMotions().length > 0;
	if (part === 'attachments') return attachmentsChanged();
	if (part === 'ammo' && (own.ammo !== own.source.ammo || own.projectiles[currentAmmo().id])) return true;
	return fields.some((field) => field.part === part && isOwn(field));
}

// Where a FieldRow reads and writes when it is not the weapon itself.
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
}

function round(value: number) {
	return Math.round(value * 100) / 100;
}

function setValue(key: string, value: number) {
	set(fieldOf(key), value);
}

// The first-person motion sets the game's timing, so a third-person one has to change in Blender to fit.
function reloadNotes(perspective: Perspective): Note[] {
	const motion = ownMotion(perspective, 'Reload');
	if (!motion) return [];
	const first = perspective === 'first';
	const total = num('reloadTime');
	const { contact, seconds } = motion;
	const start = 'The ' + perspective + '-person Reload motion ';
	if (Math.abs(seconds - total) > 0.02) {
		const text = start + 'takes ' + seconds + ' s, but the reload takes ' + total + ' s.';
		if (!first) return [{ text: text + ' Change its length in Blender.' }];
		const label = 'Set the reload time to ' + seconds + ' s';
		return [{ text, fix: { label, apply: () => setValue('reloadTime', seconds) } }];
	}
	const moment = gameplayMoment('Reload')!;
	if (contact === undefined || Math.abs(contact - moment) <= 0.02) return [];
	const text =
		start + 'has its contact marker at ' + contact + ' s, but the ammunition counts from ' + round(moment) + ' s.';
	if (!first) return [{ text: text + ' Move the marker in Blender.' }];
	const label = 'Count it from ' + contact + ' s';
	return [{ text, fix: { label, apply: () => setValue('transfer', round(contact / total)) } }];
}

function fireNotes(perspective: Perspective): Note[] {
	const motion = ownMotion(perspective, 'Fire');
	if (!motion) return [];
	const notes: Note[] = [];
	const { contact, seconds } = motion;
	const start = 'The ' + perspective + '-person Fire motion ';
	const moment = gameplayMoment('Fire')!;
	if (contact !== undefined && Math.abs(contact - moment) > 0.02) {
		const text =
			start + 'has its contact marker at ' + contact + ' s, but the shot leaves at ' + round(moment) + ' s.';
		const release = round(contact - num('preDelay'));
		if (perspective === 'third' || release < 0) {
			notes.push({ text: text + ' Move the marker in Blender.' });
		} else {
			const label = 'Let the shot leave at ' + contact + ' s';
			notes.push({ text, fix: { label, apply: () => setValue('release', release) } });
		}
	}
	const next = moment + secondsPerShot();
	if (get('mode') !== 'auto' && next < seconds - 0.02) {
		const rest = seconds - moment - (get('mode') === 'pump' ? num('pump') : 0);
		const rate = Math.floor(60 / rest);
		notes.push({
			text:
				start +
				'takes ' +
				seconds +
				' s, but the weapon can fire again after ' +
				round(next) +
				' s. A quick second press cuts it short.',
			fix: { label: 'Slow the rate of fire to ' + rate, apply: () => setValue('rate', rate) }
		});
	}
	return notes;
}

// Settling the first-person timing often settles third person too, so that comes first.
function firstThenThird(notesOf: (perspective: Perspective) => Note[]) {
	const first = notesOf('first');
	return first.length ? first : notesOf('third');
}

// Where a motion and the game's timing disagree, shown with either of them.
export function timingNotes(part: Part): Note[] {
	const notes: Note[] = [];
	if (part === 'motions' || part === 'firing') notes.push(...firstThenThird(fireNotes));
	if (part === 'motions' || part === 'reload') notes.push(...firstThenThird(reloadNotes));
	return notes;
}

// What the game cannot do for the current setup, shown where the author made that choice.
export function notesFor(part: Part): Note[] {
	const notes = timingNotes(part);
	const { first, third } = weapon().motions;
	const missing = replacedMotions().filter((action) => first[action] && !third[action]);
	if (part === 'motions' && missing.length) {
		notes.push({
			text: 'Other players still see the ' + weapon().source.name + "'s motion for: " + missing.join(', ') + '.'
		});
	}
	if (part === 'model' && modelFor('others')!.showsRounds) {
		notes.push({
			text: 'Other players always see it fully loaded. The game tells only the owner how many rounds are left.'
		});
	}
	if (part === 'ammo' && currentAmmo().kind === 'missile') {
		notes.push({ text: 'Hits are tested along the centre. A target that only touches the edge is missed.' });
	}
	if (part === 'reload' && get('reloadKind') === 'rounds') {
		notes.push({ text: 'A partial reload keeps the rounds that are left and adds to them.' });
	}
	return notes;
}

export interface FlightPoint {
	distance: number;
	height: number;
	time: number;
}

export function flight(speed: number, up: number, gravity: number, life: number): FlightPoint[] {
	const eye = 1.6;
	const points: FlightPoint[] = [];
	const step = 1 / 30;
	for (let time = 0; time <= life; time += step) {
		const height = eye + up * time + (gravity * time * time) / 2;
		points.push({ distance: speed * time, height, time });
		if (height <= 0) break;
	}
	return points;
}

export function startPlay() {
	prototype.waiting = [];
	prototype.equipRevision++;
	prototype.play = 'game';
}

export function resumePlay() {
	if (prototype.waiting.length) {
		prototype.waiting = [];
		prototype.equipRevision++;
	}
	prototype.play = 'game';
}
