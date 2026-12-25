import type { GameplayRow } from './Gameplay';
import { matcher } from './Utils';
import type { VehiclePageId } from './VehicleDocumentState';
import {
	airSettings,
	entrySetting,
	eyeSettings,
	gameSettings,
	handlingSettings,
	placeSettings,
	seatSettings
} from './VehicleFields';
import type { VehicleSetting } from './VehicleFields';
import { everyGunSetting } from './VehicleGuns';
import type { VehicleModel } from './VehicleModel';
import { mountSettings, seatPlaceSettings, turretSettings, whoSettings, zoomSwitches } from './VehicleSeatSettings';

// Where each named setting of the vehicle document is.

export interface PlacedSetting {
	page: VehiclePageId;
	// The index of the seat it is about.
	seat?: number;
	// The index of the gun of the seat.
	gun?: number;
	setting: VehicleSetting;
	// Listed under More settings.
	more?: boolean;
}

// Every setting of the vehicle that is not drawn by a page of its own.
export function placedSettings(model: VehicleModel, row: GameplayRow): PlacedSetting[] {
	return [
		...[...placeSettings(row), ...airSettings(model, row), ...gameSettings(model, row)].map(
			(setting): PlacedSetting => ({ page: 'spawning', setting })
		),
		...handlingSettings(model).map((setting): PlacedSetting => ({ page: 'handling', setting, more: true })),
		...model.seats.flatMap((seat) => {
			const place = { page: 'seats' as VehiclePageId, seat: seat.index };
			return [
				{ ...place, setting: entrySetting(seat) },
				...[
					...whoSettings(row, seat),
					...seatSettings(model, seat),
					...zoomSwitches(model, row, seat),
					...turretSettings(model, row, seat)
				].map((setting): PlacedSetting => ({ ...place, setting })),
				...[...seatPlaceSettings(model, row, seat), ...eyeSettings(model, seat)].map(
					(setting): PlacedSetting => ({ ...place, setting, more: true })
				),
				...seat.guns.flatMap((record, gun) =>
					[...everyGunSetting(model, record.owner), ...mountSettings(model, row, record)].map(
						(setting): PlacedSetting => ({ ...place, gun, setting })
					)
				)
			];
		})
	];
}

export function searchSettings(settings: PlacedSetting[], text: string) {
	const matches = matcher(text);
	return settings.filter(({ setting }) =>
		matches([setting.label, setting.hint, ...setting.targets.map(({ field }) => field)].join(' '))
	);
}
