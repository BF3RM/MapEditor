import { namedParts, ownModel } from '@/script/components/EditorComponents/Vehicle/VehicleModels';
import { request, vehicleArgs } from './Gameplay';
import type { RecordRef } from './Gameplay';
import { guidOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { refreshVehicle } from './VehicleDocumentState';
import type { VehicleDocumentState } from './VehicleDocumentState';
import type { VehicleSetting } from './VehicleFields';
import { changeParts, recordAt } from './VehicleSeatEdits';
import { asList } from './VEXT';

// The part of a vehicle that jumps back with each shot of a gun, such as its barrel (ext/Server/VehicleKick.lua).

export interface Kick {
	// What can jump back.
	parts: RecordRef[];
	// The one of the parts that is the barrel of the gun.
	barrel?: RecordRef;
	// The rest is missing when nothing jumps back.
	part?: RecordRef;
	// In metres.
	distance?: number;
	seconds?: number;
	// Another gun moves the part too.
	isShared?: boolean;
}

const usual = { distance: 0.3, seconds: 0.4 };

export async function readKick({ asset }: VehicleDocumentState, gun: Owner): Promise<Kick> {
	const kick = await request<Kick>('kick', { ...vehicleArgs(asset.row), gun: recordAt(gun) });
	return { ...kick, parts: asList(kick.parts) };
}

// The object of the own model that is this part.
function objectOf(document: VehicleDocumentState, { instance }: RecordRef) {
	const key = instance.toLowerCase();
	return ownModel(document.asset.row)?.model?.items.find(({ parts }) => parts.includes(key));
}

function partName(document: VehicleDocumentState, { barrel }: Kick, part: RecordRef) {
	const name = objectOf(document, part)?.name;
	if (name) return name;
	if (part.instance === barrel?.instance) return 'Its barrel';
	const own = ownModel(document.asset.row);
	const key = part.instance.toLowerCase();
	return (own && namedParts(own, document.model!).find((item) => item.key === key)?.label) || 'Part';
}

async function setKick(document: VehicleDocumentState, gun: Owner, kick: Omit<Kick, 'parts' | 'barrel' | 'isShared'>) {
	const args = { gun: recordAt(gun), ...kick };
	if (await changeParts(document.asset.row, 'Jumps back with each shot', 'setKick', args)) {
		await refreshVehicle(document);
	}
}

export function kickSettings(document: VehicleDocumentState, gun: Owner, kick: Kick): VehicleSetting[] {
	const { part, distance = usual.distance, seconds = usual.seconds } = kick;
	const isOwn = !!ownModel(document.asset.row)?.model;
	const isNow = ({ instance }: RecordRef) => instance === part?.instance;
	const { records } = document.model!;
	const recordOf = (key: string) => records.find(({ owner }) => guidOf(owner) === key.toLowerCase());
	const seat = recordOf(guidOf(gun))?.seat;
	// The turret can carry the gun of another seat.
	const isIts = (item: RecordRef) => {
		const record = recordOf(item.instance);
		return record?.type !== 'ChildComponentData' || record.seat === seat;
	};
	const parts = kick.parts.filter((item) => isNow(item) || (isOwn ? !!objectOf(document, item) : isIts(item)));
	if (!parts.length) return [];
	const now = parts.findIndex(isNow);
	const none = { targets: [], edits: () => [] };
	const what: VehicleSetting = {
		...none,
		label: 'Jumps back with each shot',
		options: [
			{ value: -1, label: 'Nothing' },
			...parts.map((item, i) => ({ value: i, label: partName(document, kick, item) }))
		],
		value: now,
		stock: now,
		note: part && isOwn && !objectOf(document, part) ? 'Your model has no object for this part.' : '',
		commit: (next: number) => setKick(document, gun, next < 0 ? {} : { part: parts[next], distance, seconds })
	};
	if (!part) return [what];
	const centimetres = Math.round(distance * 100);
	const hint = kick.isShared ? 'The same for all guns that move this part.' : undefined;
	return [
		what,
		{
			...none,
			...{ label: 'Jumps back by', unit: 'cm', step: 5, min: 1, max: 200, slider: true, hint },
			value: centimetres,
			stock: centimetres,
			commit: (next: number) => setKick(document, gun, { part, distance: next / 100, seconds })
		},
		{
			...none,
			...{ label: 'Is in place again after', unit: 's', step: 0.05, min: 0.05, max: 5, hint },
			value: seconds,
			stock: seconds,
			commit: (next: number) => setKick(document, gun, { part, distance, seconds: next })
		}
	];
}
