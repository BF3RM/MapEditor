import type { VehicleDocumentState, VehiclePageId } from '@/script/modules/VehicleDocumentState';
import { nameList, plural } from '@/script/modules/Utils';
import { gunName } from '@/script/modules/VehicleGuns';
import { handlingOf } from '@/script/modules/VehicleHandling';
import { kindNames } from '@/script/modules/VehicleModel';
import type { VehicleModel, VehicleSeat } from '@/script/modules/VehicleModel';
import { placesOf } from '@/script/modules/VehiclePlaces';
import { allowedUpgrades, upgradesOf } from '@/script/modules/VehicleUpgrades';
import { ownModel } from './VehicleModels';
import { healthOf, valuesOf } from './VehicleDamage';
import { soundPlaces } from './VehicleSounds';

// The pages of a vehicle document and what the list on the left says about each.

export const pageLabels: Record<Exclude<VehiclePageId, 'vehicle'>, string> = {
	model: 'Model',
	handling: 'Handling',
	seats: 'Seats',
	damage: 'Damage',
	sounds: 'Sounds and effects',
	upgrades: 'Upgrades',
	spawning: 'Spawning'
};

export function pagesOf({ model }: VehicleDocumentState) {
	const pages = Object.keys(pageLabels) as (keyof typeof pageLabels)[];
	return pages.filter((page) => page !== 'handling' || model?.kind !== 'fixed');
}

function topSpeed({ asset }: VehicleDocumentState) {
	return handlingOf(asset.row)?.settings.find(({ id }) => id === 'topSpeed')?.value;
}

export function pageSummary(document: VehicleDocumentState, page: VehiclePageId) {
	const { model, asset } = document;
	if (!model) return '';
	switch (page) {
		case 'model':
			return ownModel(asset.row)?.model?.name || 'original';
		case 'handling': {
			const speed = topSpeed(document);
			return speed ? Math.round(speed) + ' km/h' : '';
		}
		case 'seats':
			return String(model.seats.length);
		case 'damage':
			return healthOf(valuesOf(model.data)) + ' health';
		case 'sounds':
			return plural(soundPlaces(model).length, 'sound');
		case 'upgrades':
			return upgradesOf(asset.row) ? allowedUpgrades(asset.row).length + ' allowed' : '';
		case 'spawning':
			return plural(placesOf(asset.row).length, 'place');
		default:
			return '';
	}
}

// The name of a page, or of the seat with the gun if it has several.
export function placeName(
	model: VehicleModel,
	{ page, seat = -1, gun }: { page: VehiclePageId; seat?: number; gun?: number }
) {
	if (seat < 0) return pageLabels[page as keyof typeof pageLabels];
	const { name, guns } = model.seats[seat];
	return gun !== undefined && guns.length > 1 ? `${name}, ${gunName(model, guns[gun].owner)}` : name;
}

export function seatSummary(model: VehicleModel, seat: VehicleSeat) {
	if (seat.isOpen) return 'own weapon';
	return seat.guns.length ? gunName(model, seat.guns[0].owner) : '';
}

export function describe(document: VehicleDocumentState) {
	const model = document.model!;
	const { kind, seats } = model;
	const speed = topSpeed(document);
	const guns = Array.from(
		new Set(seats.flatMap((seat) => seat.guns.slice(0, 1).map((gun) => gunName(model, gun.owner))))
	).filter((name) => name !== 'Horn');
	const moves = kindNames[kind] + (speed ? ` at up to ${Math.round(speed)} km/h` : '');
	return `${moves}. Has ${plural(seats.length, 'seat')}, ${
		guns.length ? 'shoots with ' + nameList(guns) : 'has no guns'
	}.`;
}
